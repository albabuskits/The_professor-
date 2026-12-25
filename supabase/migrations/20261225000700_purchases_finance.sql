-- The Professor — 0007: purchases, payments, cash/bank accounts, expenses, transfers, cash controls

-- ---------------------------------------------------------------------------
-- Purchase invoices
-- ---------------------------------------------------------------------------
create table public.purchase_invoices (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  branch_id uuid references public.branches (id) on delete set null,
  warehouse_id uuid references public.warehouses (id) on delete set null,
  invoice_no text not null,
  supplier_id uuid not null references public.suppliers (id) on delete restrict,
  supplier_invoice_no text,
  invoice_date date not null default current_date,
  due_date date,
  status text not null default 'draft' check (status in ('draft', 'confirmed', 'partially_paid', 'paid', 'void')),
  subtotal numeric(19, 4) not null default 0 check (subtotal >= 0),
  discount_total numeric(19, 4) not null default 0 check (discount_total >= 0),
  tax_total numeric(19, 4) not null default 0 check (tax_total >= 0),
  total numeric(19, 4) not null default 0 check (total >= 0),
  paid_amount numeric(19, 4) not null default 0 check (paid_amount >= 0),
  balance_due numeric(19, 4) not null default 0 check (balance_due >= 0),
  notes text,
  currency text,
  exchange_rate numeric(19, 6) not null default 1 check (exchange_rate > 0),
  journal_entry_id uuid references public.journal_entries (id) on delete restrict,
  idempotency_key text,
  created_by uuid references auth.users (id) on delete set null default auth.uid(),
  confirmed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, invoice_no),
  constraint purchase_invoices_paid_not_over_total check (paid_amount <= total),
  constraint purchase_invoices_balance_consistent check (balance_due = total - paid_amount)
);

create unique index purchase_invoices_idempotency_unique
  on public.purchase_invoices (tenant_id, idempotency_key) where idempotency_key is not null;
create index purchase_invoices_tenant_date_idx on public.purchase_invoices (tenant_id, invoice_date desc);
create index purchase_invoices_tenant_status_idx on public.purchase_invoices (tenant_id, status);
create index purchase_invoices_supplier_idx on public.purchase_invoices (tenant_id, supplier_id);

create trigger purchase_invoices_set_updated_at
  before update on public.purchase_invoices
  for each row execute function app.set_updated_at();

create table public.purchase_invoice_items (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  invoice_id uuid not null references public.purchase_invoices (id) on delete cascade,
  line_no integer not null check (line_no > 0),
  product_id uuid references public.products (id) on delete restrict,
  description text not null check (length(btrim(description)) > 0),
  quantity numeric(19, 4) not null check (quantity > 0),
  unit_price numeric(19, 4) not null default 0 check (unit_price >= 0),
  discount_amount numeric(19, 4) not null default 0 check (discount_amount >= 0),
  tax_rate numeric(7, 4) not null default 0 check (tax_rate >= 0 and tax_rate <= 100),
  tax_amount numeric(19, 4) not null default 0 check (tax_amount >= 0),
  line_total numeric(19, 4) not null default 0 check (line_total >= 0),
  created_at timestamptz not null default now(),
  unique (invoice_id, line_no),
  constraint purchase_invoice_items_discount_within_subtotal check (discount_amount <= quantity * unit_price)
);

create index purchase_invoice_items_invoice_idx on public.purchase_invoice_items (invoice_id);
create index purchase_invoice_items_product_idx on public.purchase_invoice_items (tenant_id, product_id);

create or replace function app.purchase_invoice_before_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.invoice_no is null or btrim(new.invoice_no) = '' then
    new.invoice_no := app.next_document_number(new.tenant_id, 'purchase_invoice', 'PUR-', 5);
  end if;
  if not exists (
    select 1 from public.suppliers s where s.id = new.supplier_id and s.tenant_id = new.tenant_id
  ) then
    raise exception 'supplier does not belong to this business' using errcode = '23514';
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

create trigger purchase_invoices_before_insert
  before insert on public.purchase_invoices
  for each row execute function app.purchase_invoice_before_insert();

create trigger purchase_invoices_guard
  before update or delete on public.purchase_invoices
  for each row execute function app.document_guard();

create or replace function app.purchase_invoice_item_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_invoice public.purchase_invoices;
begin
  select * into v_invoice from public.purchase_invoices where id = new.invoice_id;
  if not found or v_invoice.tenant_id <> new.tenant_id then
    raise exception 'purchase invoice does not belong to this business' using errcode = '23514';
  end if;
  if v_invoice.status <> 'draft'
     and coalesce(current_setting('app.document_posting', true), '') <> 'on' then
    raise exception 'items of a confirmed purchase invoice are immutable' using errcode = '55000';
  end if;
  if new.product_id is not null and not exists (
    select 1 from public.products p where p.id = new.product_id and p.tenant_id = new.tenant_id
  ) then
    raise exception 'product does not belong to this business' using errcode = '23514';
  end if;
  new.tax_amount := round((new.quantity * new.unit_price - new.discount_amount) * new.tax_rate / 100, 4);
  new.line_total := new.quantity * new.unit_price - new.discount_amount + new.tax_amount;
  return new;
end;
$$;

create trigger purchase_invoice_items_guard
  before insert or update on public.purchase_invoice_items
  for each row execute function app.purchase_invoice_item_guard();

create or replace function app.purchase_invoice_item_delete_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_status text;
begin
  select status into v_status from public.purchase_invoices where id = old.invoice_id;
  if found and v_status <> 'draft'
     and coalesce(current_setting('app.document_posting', true), '') <> 'on' then
    raise exception 'items of a confirmed purchase invoice are immutable' using errcode = '55000';
  end if;
  return old;
end;
$$;

create trigger purchase_invoice_items_delete_guard
  before delete on public.purchase_invoice_items
  for each row execute function app.purchase_invoice_item_delete_guard();

-- ---------------------------------------------------------------------------
-- Cash accounts and bank accounts (each is linked to a GL asset account)
-- ---------------------------------------------------------------------------
create table public.cash_accounts (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  branch_id uuid references public.branches (id) on delete set null,
  name text not null,
  account_id uuid not null references public.chart_of_accounts (id) on delete restrict,
  opening_balance numeric(19, 4) not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, name)
);

create index cash_accounts_tenant_idx on public.cash_accounts (tenant_id);
create trigger cash_accounts_set_updated_at
  before update on public.cash_accounts
  for each row execute function app.set_updated_at();

create table public.bank_accounts (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  branch_id uuid references public.branches (id) on delete set null,
  bank_name text not null,
  account_name text not null,
  account_number text,
  iban text,
  account_id uuid not null references public.chart_of_accounts (id) on delete restrict,
  currency text not null default 'YER',
  opening_balance numeric(19, 4) not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index bank_accounts_tenant_idx on public.bank_accounts (tenant_id);
create trigger bank_accounts_set_updated_at
  before update on public.bank_accounts
  for each row execute function app.set_updated_at();

create or replace function app.finance_account_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account public.chart_of_accounts;
begin
  select * into v_account from public.chart_of_accounts where id = new.account_id;
  if not found or v_account.tenant_id <> new.tenant_id then
    raise exception 'ledger account does not belong to this business' using errcode = '23514';
  end if;
  if v_account.is_group or v_account.account_type <> 'asset' then
    raise exception 'cash/bank accounts must link to a postable asset ledger account' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger cash_accounts_guard before insert or update on public.cash_accounts
  for each row execute function app.finance_account_guard();
create trigger bank_accounts_guard before insert or update on public.bank_accounts
  for each row execute function app.finance_account_guard();

-- ---------------------------------------------------------------------------
-- Payments (customer receipts and supplier payments)
-- ---------------------------------------------------------------------------
create table public.payments (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  branch_id uuid references public.branches (id) on delete set null,
  payment_no text not null,
  payment_type text not null check (payment_type in ('receipt', 'payment')),
  party_type text not null check (party_type in ('customer', 'supplier')),
  party_id uuid not null,
  sales_invoice_id uuid references public.sales_invoices (id) on delete restrict,
  purchase_invoice_id uuid references public.purchase_invoices (id) on delete restrict,
  account_id uuid not null references public.chart_of_accounts (id) on delete restrict,
  amount numeric(19, 4) not null check (amount > 0),
  payment_date date not null default current_date,
  method text not null default 'cash' check (method in ('cash', 'bank_transfer', 'card', 'cheque', 'wallet', 'other')),
  reference text,
  notes text,
  status text not null default 'posted' check (status in ('posted')),
  journal_entry_id uuid references public.journal_entries (id) on delete restrict,
  idempotency_key text,
  created_by uuid references auth.users (id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  unique (tenant_id, payment_no),
  constraint payments_party_type_matches check (
    (payment_type = 'receipt' and party_type = 'customer') or
    (payment_type = 'payment' and party_type = 'supplier')
  ),
  constraint payments_invoice_type_matches check (
    (payment_type = 'receipt' and purchase_invoice_id is null) or
    (payment_type = 'payment' and sales_invoice_id is null)
  )
);

create unique index payments_idempotency_unique
  on public.payments (tenant_id, idempotency_key) where idempotency_key is not null;
create index payments_tenant_date_idx on public.payments (tenant_id, payment_date desc);
create index payments_party_idx on public.payments (tenant_id, party_type, party_id);
create index payments_sales_invoice_idx on public.payments (sales_invoice_id);
create index payments_purchase_invoice_idx on public.payments (purchase_invoice_id);

create or replace function app.payment_before_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.payment_no is null or btrim(new.payment_no) = '' then
    if new.payment_type = 'receipt' then
      new.payment_no := app.next_document_number(new.tenant_id, 'customer_receipt', 'RCT-', 6);
    else
      new.payment_no := app.next_document_number(new.tenant_id, 'supplier_payment', 'PAY-', 6);
    end if;
  end if;
  if new.created_by is null then
    new.created_by := auth.uid();
  end if;
  return new;
end;
$$;

create trigger payments_before_insert
  before insert on public.payments
  for each row execute function app.payment_before_insert();

create trigger payments_guard
  before update or delete on public.payments
  for each row execute function app.document_guard();

-- ---------------------------------------------------------------------------
-- Expenses, account transfers, cash closings, bank reconciliations
-- ---------------------------------------------------------------------------
create table public.expenses (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  branch_id uuid references public.branches (id) on delete set null,
  expense_no text not null,
  expense_date date not null default current_date,
  expense_account_id uuid not null references public.chart_of_accounts (id) on delete restrict,
  payment_account_id uuid not null references public.chart_of_accounts (id) on delete restrict,
  amount numeric(19, 4) not null check (amount > 0),
  tax_amount numeric(19, 4) not null default 0 check (tax_amount >= 0),
  total numeric(19, 4) not null default 0 check (total >= 0),
  description text not null,
  payee text,
  reference text,
  status text not null default 'draft' check (status in ('draft', 'confirmed', 'void')),
  journal_entry_id uuid references public.journal_entries (id) on delete restrict,
  idempotency_key text,
  created_by uuid references auth.users (id) on delete set null default auth.uid(),
  confirmed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, expense_no),
  constraint expenses_total_consistent check (total = amount + tax_amount)
);

create unique index expenses_idempotency_unique
  on public.expenses (tenant_id, idempotency_key) where idempotency_key is not null;
create index expenses_tenant_date_idx on public.expenses (tenant_id, expense_date desc);
create trigger expenses_set_updated_at
  before update on public.expenses
  for each row execute function app.set_updated_at();

create or replace function app.expense_before_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_exp public.chart_of_accounts;
  v_pay public.chart_of_accounts;
begin
  if new.expense_no is null or btrim(new.expense_no) = '' then
    new.expense_no := app.next_document_number(new.tenant_id, 'expense', 'EXP-', 5);
  end if;
  new.total := new.amount + new.tax_amount;
  select * into v_exp from public.chart_of_accounts where id = new.expense_account_id;
  select * into v_pay from public.chart_of_accounts where id = new.payment_account_id;
  if v_exp.id is null or v_exp.tenant_id <> new.tenant_id or v_exp.is_group then
    raise exception 'invalid expense account' using errcode = '23514';
  end if;
  if v_exp.account_type not in ('expense', 'revenue') then
    raise exception 'expense account must be an expense (or contra-revenue) account' using errcode = '23514';
  end if;
  if v_pay.id is null or v_pay.tenant_id <> new.tenant_id or v_pay.is_group or v_pay.account_type <> 'asset' then
    raise exception 'payment account must be a postable asset account' using errcode = '23514';
  end if;
  if new.created_by is null then
    new.created_by := auth.uid();
  end if;
  return new;
end;
$$;

create trigger expenses_before_insert
  before insert on public.expenses
  for each row execute function app.expense_before_insert();

create trigger expenses_guard
  before update or delete on public.expenses
  for each row execute function app.document_guard();

create table public.account_transfers (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  transfer_no text not null,
  from_account_id uuid not null references public.chart_of_accounts (id) on delete restrict,
  to_account_id uuid not null references public.chart_of_accounts (id) on delete restrict,
  amount numeric(19, 4) not null check (amount > 0),
  transfer_date date not null default current_date,
  description text,
  reference text,
  status text not null default 'draft' check (status in ('draft', 'confirmed', 'void')),
  journal_entry_id uuid references public.journal_entries (id) on delete restrict,
  idempotency_key text,
  created_by uuid references auth.users (id) on delete set null default auth.uid(),
  confirmed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, transfer_no),
  constraint account_transfers_distinct_accounts check (from_account_id <> to_account_id)
);

create unique index account_transfers_idempotency_unique
  on public.account_transfers (tenant_id, idempotency_key) where idempotency_key is not null;
create trigger account_transfers_set_updated_at
  before update on public.account_transfers
  for each row execute function app.set_updated_at();

create or replace function app.account_transfer_before_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.transfer_no is null or btrim(new.transfer_no) = '' then
    new.transfer_no := app.next_document_number(new.tenant_id, 'account_transfer', 'AT-', 5);
  end if;
  if not exists (select 1 from public.chart_of_accounts where id = new.from_account_id and tenant_id = new.tenant_id and not is_group and account_type = 'asset')
     or not exists (select 1 from public.chart_of_accounts where id = new.to_account_id and tenant_id = new.tenant_id and not is_group and account_type = 'asset') then
    raise exception 'account transfers require two postable asset accounts of this business' using errcode = '23514';
  end if;
  if new.created_by is null then
    new.created_by := auth.uid();
  end if;
  return new;
end;
$$;

create trigger account_transfers_before_insert
  before insert on public.account_transfers
  for each row execute function app.account_transfer_before_insert();

create trigger account_transfers_guard
  before update or delete on public.account_transfers
  for each row execute function app.document_guard();

create table public.cash_closings (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  cash_account_id uuid not null references public.cash_accounts (id) on delete restrict,
  closing_date date not null,
  expected_balance numeric(19, 4) not null,
  counted_balance numeric(19, 4) not null,
  difference numeric(19, 4) not null,
  notes text,
  journal_entry_id uuid references public.journal_entries (id) on delete restrict,
  closed_by uuid references auth.users (id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  unique (tenant_id, cash_account_id, closing_date)
);

create index cash_closings_tenant_idx on public.cash_closings (tenant_id, closing_date desc);

create trigger cash_closings_append_only
  before update or delete on public.cash_closings
  for each row execute function app.prevent_mutation();

create table public.bank_reconciliations (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  bank_account_id uuid not null references public.bank_accounts (id) on delete restrict,
  statement_date date not null,
  statement_balance numeric(19, 4) not null,
  book_balance numeric(19, 4) not null,
  difference numeric(19, 4) not null,
  status text not null default 'in_progress' check (status in ('in_progress', 'completed')),
  notes text,
  created_by uuid references auth.users (id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  completed_at timestamptz,
  unique (tenant_id, bank_account_id, statement_date)
);

create index bank_reconciliations_tenant_idx on public.bank_reconciliations (tenant_id, statement_date desc);
