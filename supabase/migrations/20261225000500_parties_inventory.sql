-- The Professor — 0005: customers, suppliers, products, warehouses, inventory

-- ---------------------------------------------------------------------------
-- Customers and suppliers
-- ---------------------------------------------------------------------------
create table public.customers (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  code text not null,
  name text not null check (length(btrim(name)) between 1 and 200),
  phone text,
  email text,
  address text,
  city text,
  country text,
  tax_number text,
  opening_balance numeric(19, 4) not null default 0,
  credit_limit numeric(19, 4) not null default 0 check (credit_limit >= 0),
  notes text,
  is_active boolean not null default true,
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, code)
);

create index customers_tenant_name_idx on public.customers (tenant_id, name);

create trigger customers_set_updated_at
  before update on public.customers
  for each row execute function app.set_updated_at();

create table public.suppliers (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  code text not null,
  name text not null check (length(btrim(name)) between 1 and 200),
  phone text,
  email text,
  address text,
  city text,
  country text,
  tax_number text,
  opening_balance numeric(19, 4) not null default 0,
  notes text,
  is_active boolean not null default true,
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, code)
);

create index suppliers_tenant_name_idx on public.suppliers (tenant_id, name);

create trigger suppliers_set_updated_at
  before update on public.suppliers
  for each row execute function app.set_updated_at();

create or replace function app.assign_party_code()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.code is null or btrim(new.code) = '' then
    if tg_table_name = 'customers' then
      new.code := app.next_document_number(new.tenant_id, 'customer', 'CUS-', 5);
    else
      new.code := app.next_document_number(new.tenant_id, 'supplier', 'SUP-', 5);
    end if;
  end if;
  return new;
end;
$$;

create trigger customers_assign_code before insert on public.customers
  for each row execute function app.assign_party_code();
create trigger suppliers_assign_code before insert on public.suppliers
  for each row execute function app.assign_party_code();

-- ---------------------------------------------------------------------------
-- Warehouses
-- ---------------------------------------------------------------------------
create table public.warehouses (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  branch_id uuid references public.branches (id) on delete set null,
  code text not null,
  name text not null,
  address text,
  is_default boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, code)
);

create unique index warehouses_one_default_per_tenant
  on public.warehouses (tenant_id) where is_default;

create trigger warehouses_set_updated_at
  before update on public.warehouses
  for each row execute function app.set_updated_at();

-- ---------------------------------------------------------------------------
-- Product categories, units, products
-- ---------------------------------------------------------------------------
create table public.product_categories (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  name text not null,
  name_ar text not null default '',
  parent_id uuid references public.product_categories (id) on delete set null,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, name)
);

create trigger product_categories_set_updated_at
  before update on public.product_categories
  for each row execute function app.set_updated_at();

create table public.product_units (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  name text not null,
  name_ar text not null default '',
  short_name text not null,
  conversion_factor numeric(19, 6) not null default 1 check (conversion_factor > 0),
  is_base boolean not null default true,
  created_at timestamptz not null default now(),
  unique (tenant_id, short_name)
);

create table public.products (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  sku text not null,
  barcode text,
  name text not null check (length(btrim(name)) between 1 and 250),
  name_ar text not null default '',
  description text,
  category_id uuid references public.product_categories (id) on delete set null,
  unit_id uuid references public.product_units (id) on delete set null,
  purchase_price numeric(19, 4) not null default 0 check (purchase_price >= 0),
  selling_price numeric(19, 4) not null default 0 check (selling_price >= 0),
  average_cost numeric(19, 4) not null default 0 check (average_cost >= 0),
  tax_rate numeric(7, 4) not null default 0 check (tax_rate >= 0 and tax_rate <= 100),
  track_inventory boolean not null default true,
  reorder_level numeric(19, 4) not null default 0 check (reorder_level >= 0),
  expiry_date date,
  image_path text,
  is_active boolean not null default true,
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, sku)
);

create unique index products_barcode_unique
  on public.products (tenant_id, barcode) where barcode is not null;
create index products_tenant_name_idx on public.products (tenant_id, name);
create index products_tenant_category_idx on public.products (tenant_id, category_id);

create trigger products_set_updated_at
  before update on public.products
  for each row execute function app.set_updated_at();

create or replace function app.product_before_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.sku is null or btrim(new.sku) = '' then
    new.sku := app.next_document_number(new.tenant_id, 'product', 'SKU-', 5);
  end if;
  if new.average_cost = 0 and new.purchase_price > 0 then
    new.average_cost := new.purchase_price;
  end if;
  if new.category_id is not null and not exists (
    select 1 from public.product_categories c where c.id = new.category_id and c.tenant_id = new.tenant_id
  ) then
    raise exception 'category does not belong to this business' using errcode = '23514';
  end if;
  if new.unit_id is not null and not exists (
    select 1 from public.product_units u where u.id = new.unit_id and u.tenant_id = new.tenant_id
  ) then
    raise exception 'unit does not belong to this business' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger products_before_insert before insert on public.products
  for each row execute function app.product_before_insert();

-- ---------------------------------------------------------------------------
-- Inventory movements (append-only stock ledger)
-- ---------------------------------------------------------------------------
create table public.inventory_movements (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  warehouse_id uuid not null references public.warehouses (id) on delete restrict,
  product_id uuid not null references public.products (id) on delete restrict,
  movement_type text not null check (movement_type in (
    'opening', 'purchase', 'sale', 'sale_return', 'purchase_return',
    'transfer_in', 'transfer_out', 'adjustment', 'count', 'damage', 'expiry'
  )),
  quantity numeric(19, 4) not null check (quantity <> 0),
  unit_cost numeric(19, 4) not null default 0 check (unit_cost >= 0),
  movement_date date not null default current_date,
  reference_type text,
  reference_id uuid,
  notes text,
  idempotency_key text,
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now()
);

create unique index inventory_movements_idempotency_unique
  on public.inventory_movements (tenant_id, idempotency_key) where idempotency_key is not null;
create index inventory_movements_stock_idx on public.inventory_movements (tenant_id, product_id, warehouse_id);
create index inventory_movements_date_idx on public.inventory_movements (tenant_id, movement_date desc);
create index inventory_movements_ref_idx on public.inventory_movements (tenant_id, reference_type, reference_id);

create or replace function app.allow_negative_stock(p_tenant_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((app.config_value('inventory.allow_negative_stock') #>> '{}')::boolean, false)
      or coalesce((
        select (t.settings -> 'inventory' ->> 'allow_negative_stock')::boolean
        from public.tenants t where t.id = p_tenant_id
      ), false);
$$;

create or replace function app.inventory_movement_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_product public.products;
  v_warehouse public.warehouses;
  v_stock numeric(19, 4);
  v_allow boolean;
begin
  select * into v_product from public.products where id = new.product_id;
  if not found or v_product.tenant_id <> new.tenant_id then
    raise exception 'product does not belong to this business' using errcode = '23514';
  end if;
  select * into v_warehouse from public.warehouses where id = new.warehouse_id;
  if not found or v_warehouse.tenant_id <> new.tenant_id then
    raise exception 'warehouse does not belong to this business' using errcode = '23514';
  end if;

  if v_product.track_inventory and new.quantity < 0 then
    -- Serialise stock checks per product to prevent overselling under concurrency.
    perform 1 from public.products where id = new.product_id for update;

    select coalesce(sum(m.quantity), 0) into v_stock
    from public.inventory_movements m
    where m.tenant_id = new.tenant_id
      and m.product_id = new.product_id
      and m.warehouse_id = new.warehouse_id;

    if v_stock + new.quantity < 0 then
      v_allow := app.allow_negative_stock(new.tenant_id);
      if not v_allow then
        raise exception 'insufficient stock for product % in warehouse %: available %, requested %',
          coalesce(nullif(v_product.name_ar, ''), v_product.name), v_warehouse.name, v_stock, abs(new.quantity)
          using errcode = '23514';
      end if;
    end if;
  end if;

  if new.created_by is null then
    new.created_by := auth.uid();
  end if;
  return new;
end;
$$;

create trigger inventory_movements_guard
  before insert on public.inventory_movements
  for each row execute function app.inventory_movement_guard();

create trigger inventory_movements_append_only
  before update or delete on public.inventory_movements
  for each row execute function app.prevent_mutation();

-- ---------------------------------------------------------------------------
-- Stock transfers
-- ---------------------------------------------------------------------------
create table public.stock_transfers (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  transfer_no text not null,
  from_warehouse_id uuid not null references public.warehouses (id) on delete restrict,
  to_warehouse_id uuid not null references public.warehouses (id) on delete restrict,
  transfer_date date not null default current_date,
  status text not null default 'draft' check (status in ('draft', 'completed', 'cancelled')),
  notes text,
  idempotency_key text,
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  completed_at timestamptz,
  unique (tenant_id, transfer_no),
  constraint stock_transfers_distinct_warehouses check (from_warehouse_id <> to_warehouse_id)
);

create unique index stock_transfers_idempotency_unique
  on public.stock_transfers (tenant_id, idempotency_key) where idempotency_key is not null;

create table public.stock_transfer_items (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  transfer_id uuid not null references public.stock_transfers (id) on delete cascade,
  product_id uuid not null references public.products (id) on delete restrict,
  quantity numeric(19, 4) not null check (quantity > 0),
  unit_cost numeric(19, 4) not null default 0 check (unit_cost >= 0),
  unique (transfer_id, product_id)
);

create or replace function app.assign_stock_transfer_no()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.transfer_no is null or btrim(new.transfer_no) = '' then
    new.transfer_no := app.next_document_number(new.tenant_id, 'stock_transfer', 'TRF-', 5);
  end if;
  return new;
end;
$$;

create trigger stock_transfers_assign_no before insert on public.stock_transfers
  for each row execute function app.assign_stock_transfer_no();

-- ---------------------------------------------------------------------------
-- Inventory counting
-- ---------------------------------------------------------------------------
create table public.inventory_counts (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  warehouse_id uuid not null references public.warehouses (id) on delete restrict,
  count_no text not null,
  count_date date not null default current_date,
  status text not null default 'draft' check (status in ('draft', 'completed', 'cancelled')),
  notes text,
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  completed_at timestamptz,
  unique (tenant_id, count_no)
);

create table public.inventory_count_items (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  count_id uuid not null references public.inventory_counts (id) on delete cascade,
  product_id uuid not null references public.products (id) on delete restrict,
  counted_quantity numeric(19, 4) not null check (counted_quantity >= 0),
  unique (count_id, product_id)
);

create or replace function app.assign_count_no()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.count_no is null or btrim(new.count_no) = '' then
    new.count_no := app.next_document_number(new.tenant_id, 'inventory_count', 'CNT-', 5);
  end if;
  return new;
end;
$$;

create trigger inventory_counts_assign_no before insert on public.inventory_counts
  for each row execute function app.assign_count_no();

-- ---------------------------------------------------------------------------
-- Stock helpers and RPCs
-- ---------------------------------------------------------------------------
create or replace function public.get_stock(p_tenant_id uuid)
returns table (product_id uuid, warehouse_id uuid, quantity numeric(19, 4))
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform app.require_read(p_tenant_id);
  return query
    select m.product_id, m.warehouse_id, sum(m.quantity)::numeric(19, 4) as quantity
    from public.inventory_movements m
    where m.tenant_id = p_tenant_id
    group by m.product_id, m.warehouse_id;
end;
$$;

-- Create a stock adjustment movement. Positive quantity increases stock.
create or replace function public.adjust_stock(
  p_tenant_id uuid,
  p_warehouse_id uuid,
  p_product_id uuid,
  p_quantity numeric,
  p_reason text,
  p_idempotency_key text default null,
  p_movement_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_existing public.inventory_movements;
  v_cost numeric(19, 4) := 0;
begin
  perform app.require_permission(p_tenant_id, 'inventory.adjust');
  if p_quantity is null or p_quantity = 0 then
    raise exception 'adjustment quantity must not be zero' using errcode = '22023';
  end if;
  if p_quantity <> round(p_quantity, 4) then
    raise exception 'adjustment quantity may have at most 4 decimal places' using errcode = '22023';
  end if;
  if p_reason is null or length(btrim(p_reason)) = 0 then
    raise exception 'an adjustment reason is required' using errcode = '22023';
  end if;

  if p_idempotency_key is not null then
    select * into v_existing from public.inventory_movements
    where tenant_id = p_tenant_id and idempotency_key = p_idempotency_key;
    if found then
      if v_existing.product_id <> p_product_id or v_existing.warehouse_id <> p_warehouse_id
         or v_existing.quantity <> p_quantity then
        raise exception 'idempotency key % was already used for a different movement', p_idempotency_key
          using errcode = '23505';
      end if;
      return v_existing.id;
    end if;
  end if;

  select coalesce(average_cost, purchase_price, 0) into v_cost from public.products
    where id = p_product_id and tenant_id = p_tenant_id;
  if not found then
    raise exception 'product not found in this business' using errcode = 'P0002';
  end if;

  v_id := coalesce(p_movement_id, gen_random_uuid());
  insert into public.inventory_movements (
    id, tenant_id, warehouse_id, product_id, movement_type, quantity, unit_cost,
    movement_date, reference_type, notes, idempotency_key, created_by
  ) values (
    v_id, p_tenant_id, p_warehouse_id, p_product_id, 'adjustment', p_quantity, v_cost,
    current_date, 'adjustment', btrim(p_reason), p_idempotency_key, auth.uid()
  );

  perform app.record_tenant_audit(
    p_tenant_id, 'inventory.adjusted', 'inventory_movement', v_id::text, null,
    jsonb_build_object('product_id', p_product_id, 'warehouse_id', p_warehouse_id, 'quantity', p_quantity),
    jsonb_build_object('reason', p_reason)
  );
  return v_id;
end;
$$;

create or replace function public.complete_stock_transfer(p_transfer_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_transfer public.stock_transfers;
  v_item record;
begin
  select * into v_transfer from public.stock_transfers where id = p_transfer_id for update;
  if not found then
    raise exception 'stock transfer not found' using errcode = 'P0002';
  end if;
  perform app.require_permission(v_transfer.tenant_id, 'inventory.transfer');
  if v_transfer.status = 'completed' then
    return p_transfer_id;
  end if;
  if v_transfer.status <> 'draft' then
    raise exception 'only draft transfers can be completed' using errcode = '55000';
  end if;

  for v_item in
    select i.* from public.stock_transfer_items i
    where i.transfer_id = p_transfer_id order by i.product_id
  loop
    insert into public.inventory_movements (
      tenant_id, warehouse_id, product_id, movement_type, quantity, unit_cost,
      movement_date, reference_type, reference_id, idempotency_key, created_by
    ) values (
      v_transfer.tenant_id, v_transfer.from_warehouse_id, v_item.product_id, 'transfer_out',
      -v_item.quantity, v_item.unit_cost, v_transfer.transfer_date, 'stock_transfer', p_transfer_id,
      'transfer:' || p_transfer_id::text || ':out:' || v_item.product_id::text, auth.uid()
    );
    insert into public.inventory_movements (
      tenant_id, warehouse_id, product_id, movement_type, quantity, unit_cost,
      movement_date, reference_type, reference_id, idempotency_key, created_by
    ) values (
      v_transfer.tenant_id, v_transfer.to_warehouse_id, v_item.product_id, 'transfer_in',
      v_item.quantity, v_item.unit_cost, v_transfer.transfer_date, 'stock_transfer', p_transfer_id,
      'transfer:' || p_transfer_id::text || ':in:' || v_item.product_id::text, auth.uid()
    );
  end loop;

  update public.stock_transfers set status = 'completed', completed_at = now() where id = p_transfer_id;
  perform app.record_tenant_audit(
    v_transfer.tenant_id, 'inventory.transfer.completed', 'stock_transfer', p_transfer_id::text,
    jsonb_build_object('status', 'draft'), jsonb_build_object('status', 'completed')
  );
  return p_transfer_id;
end;
$$;

create or replace function public.complete_inventory_count(p_count_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count public.inventory_counts;
  v_item record;
  v_stock numeric(19, 4);
  v_diff numeric(19, 4);
  v_cost numeric(19, 4);
begin
  select * into v_count from public.inventory_counts where id = p_count_id for update;
  if not found then
    raise exception 'inventory count not found' using errcode = 'P0002';
  end if;
  perform app.require_permission(v_count.tenant_id, 'inventory.adjust');
  if v_count.status = 'completed' then
    return p_count_id;
  end if;
  if v_count.status <> 'draft' then
    raise exception 'only draft inventory counts can be completed' using errcode = '55000';
  end if;

  for v_item in
    select i.* from public.inventory_count_items i
    where i.count_id = p_count_id order by i.product_id
  loop
    select coalesce(sum(m.quantity), 0) into v_stock
    from public.inventory_movements m
    where m.tenant_id = v_count.tenant_id
      and m.warehouse_id = v_count.warehouse_id
      and m.product_id = v_item.product_id;

    v_diff := v_item.counted_quantity - v_stock;
    if v_diff <> 0 then
      select coalesce(average_cost, purchase_price, 0) into v_cost
      from public.products where id = v_item.product_id;
      insert into public.inventory_movements (
        tenant_id, warehouse_id, product_id, movement_type, quantity, unit_cost,
        movement_date, reference_type, reference_id, notes, idempotency_key, created_by
      ) values (
        v_count.tenant_id, v_count.warehouse_id, v_item.product_id, 'count', v_diff, v_cost,
        v_count.count_date, 'inventory_count', p_count_id, 'Inventory count ' || v_count.count_no,
        'count:' || p_count_id::text || ':' || v_item.product_id::text, auth.uid()
      );
    end if;
  end loop;

  update public.inventory_counts set status = 'completed', completed_at = now() where id = p_count_id;
  perform app.record_tenant_audit(
    v_count.tenant_id, 'inventory.count.completed', 'inventory_count', p_count_id::text,
    jsonb_build_object('status', 'draft'), jsonb_build_object('status', 'completed')
  );
  return p_count_id;
end;
$$;
