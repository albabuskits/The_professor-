-- The Professor — 0006: sales invoices, items, sales returns

-- ---------------------------------------------------------------------------
-- Document guard: confirmed/paid documents are immutable except through the
-- security-definer posting functions (flagged with app.document_posting = on).
-- ---------------------------------------------------------------------------
create or replace function app.document_guard()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if coalesce(current_setting('app.document_posting', true), '') = 'on' then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end if;
  if tg_op = 'DELETE' then
    if old.status <> 'draft' then
      raise exception '% is confirmed and cannot be deleted', tg_table_name using errcode = '55000';
    end if;
    return old;
  end if;
  if old.status <> 'draft' then
    raise exception '% is confirmed and immutable; use reversal/correction documents', tg_table_name
      using errcode = '55000';
  end if;
  return new;
end;
$$;

-- ---------------------------------------------------------------------------
-- Sales invoices
-- ---------------------------------------------------------------------------
create table public.sales_invoices (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  branch_id uuid references public.branches (id) on delete set null,
  warehouse_id uuid references public.warehouses (id) on delete set null,
  invoice_no text not null,
  invoice_type text not null default 'invoice' check (invoice_type in ('invoice', 'pos')),
  customer_id uuid references public.customers (id) on delete restrict,
  customer_name text,
  invoice_date date not null default current_date,
  due_date date,
  status text not null default 'draft' check (status in ('draft', 'confirmed', 'partially_paid', 'paid', 'void')),
  subtotal numeric(19, 4) not null default 0 check (subtotal >= 0),
  discount_total numeric(19, 4) not null default 0 check (discount_total >= 0),
  tax_total numeric(19, 4) not null default 0 check (tax_total >= 0),
  total numeric(19, 4) not null default 0 check (total >= 0),
  paid_amount numeric(19, 4) not null default 0 check (paid_amount >= 0),
  balance_due numeric(19, 4) not null default 0 check (balance_due >= 0),
  cost_total numeric(19, 4) not null default 0 check (cost_total >= 0),
  notes text,
  currency text,
  exchange_rate numeric(19, 6) not null default 1 check (exchange_rate > 0),
  journal_entry_id uuid references public.journal_entries (id) on delete restrict,
  cogs_entry_id uuid references public.journal_entries (id) on delete restrict,
  idempotency_key text,
  created_by uuid references auth.users (id) on delete set null default auth.uid(),
  confirmed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, invoice_no),
  constraint sales_invoices_paid_not_over_total check (paid_amount <= total),
  constraint sales_invoices_balance_consistent check (balance_due = total - paid_amount)
);

create unique index sales_invoices_idempotency_unique
  on public.sales_invoices (tenant_id, idempotency_key) where idempotency_key is not null;
create index sales_invoices_tenant_date_idx on public.sales_invoices (tenant_id, invoice_date desc);
create index sales_invoices_tenant_status_idx on public.sales_invoices (tenant_id, status);
create index sales_invoices_customer_idx on public.sales_invoices (tenant_id, customer_id);

create trigger sales_invoices_set_updated_at
  before update on public.sales_invoices
  for each row execute function app.set_updated_at();

create table public.sales_invoice_items (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  invoice_id uuid not null references public.sales_invoices (id) on delete cascade,
  line_no integer not null check (line_no > 0),
  product_id uuid references public.products (id) on delete restrict,
  description text not null check (length(btrim(description)) > 0),
  quantity numeric(19, 4) not null check (quantity > 0),
  unit_price numeric(19, 4) not null default 0 check (unit_price >= 0),
  discount_amount numeric(19, 4) not null default 0 check (discount_amount >= 0),
  tax_rate numeric(7, 4) not null default 0 check (tax_rate >= 0 and tax_rate <= 100),
  tax_amount numeric(19, 4) not null default 0 check (tax_amount >= 0),
  line_total numeric(19, 4) not null default 0 check (line_total >= 0),
  unit_cost numeric(19, 4) not null default 0 check (unit_cost >= 0),
  warehouse_id uuid references public.warehouses (id) on delete set null,
  created_at timestamptz not null default now(),
  unique (invoice_id, line_no),
  constraint sales_invoice_items_discount_within_subtotal check (discount_amount <= quantity * unit_price)
);

create index sales_invoice_items_invoice_idx on public.sales_invoice_items (invoice_id);
create index sales_invoice_items_product_idx on public.sales_invoice_items (tenant_id, product_id);

create or replace function app.sales_invoice_before_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.invoice_no is null or btrim(new.invoice_no) = '' then
    if new.invoice_type = 'pos' then
      new.invoice_no := app.next_document_number(new.tenant_id, 'pos_invoice', 'POS-', 6);
    else
      new.invoice_no := app.next_document_number(new.tenant_id, 'sales_invoice', 'INV-', 5);
    end if;
  end if;
  if new.customer_id is not null and not exists (
    select 1 from public.customers c where c.id = new.customer_id and c.tenant_id = new.tenant_id
  ) then
    raise exception 'customer does not belong to this business' using errcode = '23514';
  end if;
  if new.warehouse_id is not null and not exists (
    select 1 from public.warehouses w where w.id = new.warehouse_id and w.tenant_id = new.tenant_id
  ) then
    raise exception 'warehouse does not belong to this business' using errcode = '23514';
  end if;
  if new.branch_id is not null and not exists (
    select 1 from public.branches b where b.id = new.branch_id and b.tenant_id = new.tenant_id
  ) then
    raise exception 'branch does not belong to this business' using errcode = '23514';
  end if;
  if new.created_by is null then
    new.created_by := auth.uid();
  end if;
  return new;
end;
$$;

create trigger sales_invoices_before_insert
  before insert on public.sales_invoices
  for each row execute function app.sales_invoice_before_insert();

create trigger sales_invoices_guard
  before update or delete on public.sales_invoices
  for each row execute function app.document_guard();

create or replace function app.sales_invoice_item_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_invoice public.sales_invoices;
begin
  select * into v_invoice from public.sales_invoices where id = new.invoice_id;
  if not found or v_invoice.tenant_id <> new.tenant_id then
    raise exception 'invoice does not belong to this business' using errcode = '23514';
  end if;
  if v_invoice.status <> 'draft'
     and coalesce(current_setting('app.document_posting', true), '') <> 'on' then
    raise exception 'items of a confirmed invoice are immutable' using errcode = '55000';
  end if;
  if new.product_id is not null and not exists (
    select 1 from public.products p where p.id = new.product_id and p.tenant_id = new.tenant_id
  ) then
    raise exception 'product does not belong to this business' using errcode = '23514';
  end if;
  if new.tax_amount <> round((new.quantity * new.unit_price - new.discount_amount) * new.tax_rate / 100, 4) then
    new.tax_amount := round((new.quantity * new.unit_price - new.discount_amount) * new.tax_rate / 100, 4);
  end if;
  if new.line_total <> (new.quantity * new.unit_price - new.discount_amount + new.tax_amount) then
    new.line_total := new.quantity * new.unit_price - new.discount_amount + new.tax_amount;
  end if;
  return new;
end;
$$;

create trigger sales_invoice_items_guard
  before insert or update on public.sales_invoice_items
  for each row execute function app.sales_invoice_item_guard();

create or replace function app.sales_invoice_item_delete_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_status text;
begin
  select status into v_status from public.sales_invoices where id = old.invoice_id;
  if found and v_status <> 'draft'
     and coalesce(current_setting('app.document_posting', true), '') <> 'on' then
    raise exception 'items of a confirmed invoice are immutable' using errcode = '55000';
  end if;
  return old;
end;
$$;

create trigger sales_invoice_items_delete_guard
  before delete on public.sales_invoice_items
  for each row execute function app.sales_invoice_item_delete_guard();

-- ---------------------------------------------------------------------------
-- Sales returns (credit notes)
-- ---------------------------------------------------------------------------
create table public.sales_returns (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  return_no text not null,
  invoice_id uuid not null references public.sales_invoices (id) on delete restrict,
  customer_id uuid references public.customers (id) on delete restrict,
  warehouse_id uuid references public.warehouses (id) on delete set null,
  return_date date not null default current_date,
  reason text,
  status text not null default 'draft' check (status in ('draft', 'confirmed', 'void')),
  subtotal numeric(19, 4) not null default 0 check (subtotal >= 0),
  tax_total numeric(19, 4) not null default 0 check (tax_total >= 0),
  total numeric(19, 4) not null default 0 check (total >= 0),
  cost_total numeric(19, 4) not null default 0 check (cost_total >= 0),
  journal_entry_id uuid references public.journal_entries (id) on delete restrict,
  cogs_entry_id uuid references public.journal_entries (id) on delete restrict,
  idempotency_key text,
  created_by uuid references auth.users (id) on delete set null default auth.uid(),
  confirmed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, return_no)
);

create unique index sales_returns_idempotency_unique
  on public.sales_returns (tenant_id, idempotency_key) where idempotency_key is not null;
create index sales_returns_invoice_idx on public.sales_returns (tenant_id, invoice_id);

create trigger sales_returns_set_updated_at
  before update on public.sales_returns
  for each row execute function app.set_updated_at();

create trigger sales_returns_guard
  before update or delete on public.sales_returns
  for each row execute function app.document_guard();

create table public.sales_return_items (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  return_id uuid not null references public.sales_returns (id) on delete cascade,
  line_no integer not null check (line_no > 0),
  invoice_item_id uuid references public.sales_invoice_items (id) on delete restrict,
  product_id uuid references public.products (id) on delete restrict,
  description text not null,
  quantity numeric(19, 4) not null check (quantity > 0),
  unit_price numeric(19, 4) not null default 0 check (unit_price >= 0),
  tax_rate numeric(7, 4) not null default 0 check (tax_rate >= 0 and tax_rate <= 100),
  tax_amount numeric(19, 4) not null default 0 check (tax_amount >= 0),
  line_total numeric(19, 4) not null default 0 check (line_total >= 0),
  unit_cost numeric(19, 4) not null default 0 check (unit_cost >= 0),
  unique (return_id, line_no)
);

create or replace function app.sales_return_before_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.return_no is null or btrim(new.return_no) = '' then
    new.return_no := app.next_document_number(new.tenant_id, 'sales_return', 'SR-', 5);
  end if;
  if not exists (
    select 1 from public.sales_invoices i
    where i.id = new.invoice_id and i.tenant_id = new.tenant_id and i.status <> 'draft'
  ) then
    raise exception 'sales return must reference a confirmed invoice of the same business' using errcode = '23514';
  end if;
  if new.created_by is null then
    new.created_by := auth.uid();
  end if;
  return new;
end;
$$;

create trigger sales_returns_before_insert
  before insert on public.sales_returns
  for each row execute function app.sales_return_before_insert();

create or replace function app.sales_return_item_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_status text;
begin
  select status into v_status from public.sales_returns where id = new.return_id and tenant_id = new.tenant_id;
  if not found then
    raise exception 'sales return does not belong to this business' using errcode = '23514';
  end if;
  if v_status <> 'draft' then
    raise exception 'items of a confirmed sales return are immutable' using errcode = '55000';
  end if;
  if new.product_id is not null and not exists (
    select 1 from public.products p where p.id = new.product_id and p.tenant_id = new.tenant_id
  ) then
    raise exception 'product does not belong to this business' using errcode = '23514';
  end if;
  new.tax_amount := round((new.quantity * new.unit_price) * new.tax_rate / 100, 4);
  new.line_total := new.quantity * new.unit_price + new.tax_amount;
  return new;
end;
$$;

create trigger sales_return_items_guard
  before insert or update on public.sales_return_items
  for each row execute function app.sales_return_item_guard();
