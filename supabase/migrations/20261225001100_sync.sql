-- The Professor — 0011: offline sync (outbox push / incremental pull)

create table public.sync_operations (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  idempotency_key text not null,
  operation_type text not null,
  entity_id uuid,
  payload_hash text not null,
  status text not null check (status in ('applied', 'conflict', 'rejected')),
  result jsonb,
  error_code text,
  error_message text,
  processed_by uuid references auth.users (id) on delete set null,
  processed_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  unique (tenant_id, idempotency_key)
);

create index sync_operations_tenant_idx on public.sync_operations (tenant_id, processed_at desc);

create table public.sync_metadata (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  device_id uuid not null,
  user_id uuid references auth.users (id) on delete set null,
  last_pushed_at timestamptz,
  last_pulled_at timestamptz,
  last_cursor timestamptz,
  last_result jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, device_id)
);

create trigger sync_metadata_set_updated_at
  before update on public.sync_metadata
  for each row execute function app.set_updated_at();

-- ---------------------------------------------------------------------------
-- Upsert helpers with explicit optimistic-concurrency checks
-- ---------------------------------------------------------------------------
create or replace function app.sync_upsert_party(
  p_table text,
  p_tenant_id uuid,
  p_payload jsonb,
  p_user uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_existing jsonb;
  v_expected text := nullif(p_payload ->> 'expected_updated_at', '');
  v_name text := nullif(btrim(coalesce(p_payload ->> 'name', '')), '');
  v_result jsonb;
begin
  if p_table not in ('customers', 'suppliers') then
    raise exception 'unsupported party table' using errcode = '22023';
  end if;
  begin
    v_id := (p_payload ->> 'id')::uuid;
  exception when others then
    raise exception 'a valid id is required' using errcode = '22023';
  end;
  if v_id is null then
    raise exception 'id is required' using errcode = '22023';
  end if;

  if p_table = 'customers' then
    select to_jsonb(c) into v_existing from public.customers c where c.id = v_id;
    if v_existing is not null and (v_existing ->> 'tenant_id')::uuid <> p_tenant_id then
      return jsonb_build_object('ok', false, 'conflict', true, 'error_code', 'ID_COLLISION',
        'error_message', 'record id belongs to another business');
    end if;
  else
    select to_jsonb(s) into v_existing from public.suppliers s where s.id = v_id;
    if v_existing is not null and (v_existing ->> 'tenant_id')::uuid <> p_tenant_id then
      return jsonb_build_object('ok', false, 'conflict', true, 'error_code', 'ID_COLLISION',
        'error_message', 'record id belongs to another business');
    end if;
  end if;

  if v_existing is not null then
    if v_expected is null then
      return jsonb_build_object('ok', false, 'conflict', true, 'error_code', 'MISSING_BASE_VERSION',
        'error_message', 'an update must include expected_updated_at', 'server_state', v_existing);
    end if;
    if (v_existing ->> 'updated_at')::timestamptz <> v_expected::timestamptz then
      return jsonb_build_object('ok', false, 'conflict', true, 'error_code', 'STALE_WRITE',
        'error_message', 'the record was modified on the server after this device last synced it',
        'server_state', v_existing);
    end if;
    if v_name is null then
      raise exception 'name is required' using errcode = '22023';
    end if;
    if p_table = 'customers' then
      update public.customers c set
        name = v_name,
        phone = coalesce(p_payload ->> 'phone', c.phone),
        email = coalesce(p_payload ->> 'email', c.email),
        address = coalesce(p_payload ->> 'address', c.address),
        city = coalesce(p_payload ->> 'city', c.city),
        country = coalesce(p_payload ->> 'country', c.country),
        tax_number = coalesce(p_payload ->> 'tax_number', c.tax_number),
        notes = coalesce(p_payload ->> 'notes', c.notes),
        credit_limit = coalesce((p_payload ->> 'credit_limit')::numeric, c.credit_limit),
        is_active = coalesce((p_payload ->> 'is_active')::boolean, c.is_active)
      where c.id = v_id
      returning to_jsonb(c) into v_result;
    else
      update public.suppliers s set
        name = v_name,
        phone = coalesce(p_payload ->> 'phone', s.phone),
        email = coalesce(p_payload ->> 'email', s.email),
        address = coalesce(p_payload ->> 'address', s.address),
        city = coalesce(p_payload ->> 'city', s.city),
        country = coalesce(p_payload ->> 'country', s.country),
        tax_number = coalesce(p_payload ->> 'tax_number', s.tax_number),
        notes = coalesce(p_payload ->> 'notes', s.notes),
        is_active = coalesce((p_payload ->> 'is_active')::boolean, s.is_active)
      where s.id = v_id
      returning to_jsonb(s) into v_result;
    end if;
    return jsonb_build_object('ok', true, 'duplicate', true, 'result', v_result);
  end if;

  if v_expected is not null then
    return jsonb_build_object('ok', false, 'conflict', true, 'error_code', 'NOT_FOUND',
      'error_message', 'the record no longer exists on the server', 'server_state', null);
  end if;

  if v_name is null then
    raise exception 'name is required' using errcode = '22023';
  end if;

  if p_table = 'customers' then
    insert into public.customers (
      id, tenant_id, code, name, phone, email, address, city, country, tax_number,
      credit_limit, notes, is_active, created_by
    ) values (
      v_id, p_tenant_id, coalesce(p_payload ->> 'code', ''), v_name, p_payload ->> 'phone',
      p_payload ->> 'email', p_payload ->> 'address', p_payload ->> 'city', p_payload ->> 'country',
      p_payload ->> 'tax_number', coalesce((p_payload ->> 'credit_limit')::numeric, 0),
      p_payload ->> 'notes', coalesce((p_payload ->> 'is_active')::boolean, true), p_user
    ) returning to_jsonb(customers) into v_result;
  else
    insert into public.suppliers (
      id, tenant_id, code, name, phone, email, address, city, country, tax_number,
      notes, is_active, created_by
    ) values (
      v_id, p_tenant_id, coalesce(p_payload ->> 'code', ''), v_name, p_payload ->> 'phone',
      p_payload ->> 'email', p_payload ->> 'address', p_payload ->> 'city', p_payload ->> 'country',
      p_payload ->> 'tax_number', p_payload ->> 'notes',
      coalesce((p_payload ->> 'is_active')::boolean, true), p_user
    ) returning to_jsonb(suppliers) into v_result;
  end if;

  return jsonb_build_object('ok', true, 'duplicate', false, 'result', v_result);
end;
$$;

create or replace function app.sync_upsert_product(
  p_tenant_id uuid,
  p_payload jsonb,
  p_user uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_existing jsonb;
  v_expected text := nullif(p_payload ->> 'expected_updated_at', '');
  v_name text := nullif(btrim(coalesce(p_payload ->> 'name', '')), '');
  v_category_id uuid;
  v_unit_id uuid;
  v_result jsonb;
begin
  begin
    v_id := (p_payload ->> 'id')::uuid;
  exception when others then
    raise exception 'a valid id is required' using errcode = '22023';
  end;
  if v_id is null then
    raise exception 'id is required' using errcode = '22023';
  end if;

  select to_jsonb(p) into v_existing from public.products p where p.id = v_id;
  if v_existing is not null and (v_existing ->> 'tenant_id')::uuid <> p_tenant_id then
    return jsonb_build_object('ok', false, 'conflict', true, 'error_code', 'ID_COLLISION',
      'error_message', 'record id belongs to another business');
  end if;

  v_category_id := nullif(p_payload ->> 'category_id', '')::uuid;
  v_unit_id := nullif(p_payload ->> 'unit_id', '')::uuid;
  if v_category_id is not null and not exists (
    select 1 from public.product_categories c where c.id = v_category_id and c.tenant_id = p_tenant_id
  ) then
    raise exception 'category not found in this business' using errcode = 'P0002';
  end if;
  if v_unit_id is not null and not exists (
    select 1 from public.product_units u where u.id = v_unit_id and u.tenant_id = p_tenant_id
  ) then
    raise exception 'unit not found in this business' using errcode = 'P0002';
  end if;

  if v_existing is not null then
    if v_expected is null then
      return jsonb_build_object('ok', false, 'conflict', true, 'error_code', 'MISSING_BASE_VERSION',
        'error_message', 'an update must include expected_updated_at', 'server_state', v_existing);
    end if;
    if (v_existing ->> 'updated_at')::timestamptz <> v_expected::timestamptz then
      return jsonb_build_object('ok', false, 'conflict', true, 'error_code', 'STALE_WRITE',
        'error_message', 'the product was modified on the server after this device last synced it',
        'server_state', v_existing);
    end if;
    if v_name is null then
      raise exception 'name is required' using errcode = '22023';
    end if;
    update public.products p set
      name = v_name,
      name_ar = coalesce(p_payload ->> 'name_ar', p.name_ar),
      sku = coalesce(nullif(p_payload ->> 'sku', ''), p.sku),
      barcode = case when p_payload ? 'barcode' then nullif(p_payload ->> 'barcode', '') else p.barcode end,
      description = coalesce(p_payload ->> 'description', p.description),
      category_id = case when p_payload ? 'category_id' then v_category_id else p.category_id end,
      unit_id = case when p_payload ? 'unit_id' then v_unit_id else p.unit_id end,
      purchase_price = coalesce((p_payload ->> 'purchase_price')::numeric, p.purchase_price),
      selling_price = coalesce((p_payload ->> 'selling_price')::numeric, p.selling_price),
      tax_rate = coalesce((p_payload ->> 'tax_rate')::numeric, p.tax_rate),
      track_inventory = coalesce((p_payload ->> 'track_inventory')::boolean, p.track_inventory),
      reorder_level = coalesce((p_payload ->> 'reorder_level')::numeric, p.reorder_level),
      is_active = coalesce((p_payload ->> 'is_active')::boolean, p.is_active)
    where p.id = v_id
    returning to_jsonb(p) into v_result;
    return jsonb_build_object('ok', true, 'duplicate', true, 'result', v_result);
  end if;

  if v_expected is not null then
    return jsonb_build_object('ok', false, 'conflict', true, 'error_code', 'NOT_FOUND',
      'error_message', 'the product no longer exists on the server', 'server_state', null);
  end if;
  if v_name is null then
    raise exception 'name is required' using errcode = '22023';
  end if;

  insert into public.products (
    id, tenant_id, sku, barcode, name, name_ar, description, category_id, unit_id,
    purchase_price, selling_price, average_cost, tax_rate, track_inventory, reorder_level,
    is_active, created_by
  ) values (
    v_id, p_tenant_id, coalesce(p_payload ->> 'sku', ''), nullif(p_payload ->> 'barcode', ''), v_name,
    coalesce(p_payload ->> 'name_ar', ''), p_payload ->> 'description', v_category_id, v_unit_id,
    coalesce((p_payload ->> 'purchase_price')::numeric, 0),
    coalesce((p_payload ->> 'selling_price')::numeric, 0),
    coalesce((p_payload ->> 'purchase_price')::numeric, 0),
    coalesce((p_payload ->> 'tax_rate')::numeric, 0),
    coalesce((p_payload ->> 'track_inventory')::boolean, true),
    coalesce((p_payload ->> 'reorder_level')::numeric, 0),
    coalesce((p_payload ->> 'is_active')::boolean, true), p_user
  ) returning to_jsonb(products) into v_result;

  return jsonb_build_object('ok', true, 'duplicate', false, 'result', v_result);
end;
$$;

create or replace function app.get_walkin_customer(p_tenant_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  select id into v_id from public.customers where tenant_id = p_tenant_id and code = 'WALKIN' limit 1;
  if v_id is not null then
    return v_id;
  end if;
  insert into public.customers (tenant_id, code, name, notes)
  values (p_tenant_id, 'WALKIN', 'Walk-in Customer', 'Default counter customer created automatically')
  on conflict (tenant_id, code) do update set name = excluded.name
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function app.sales_invoice_summary(p_invoice_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'invoice_id', i.id, 'invoice_no', i.invoice_no, 'invoice_type', i.invoice_type,
    'customer_id', i.customer_id, 'invoice_date', i.invoice_date, 'due_date', i.due_date,
    'status', i.status, 'subtotal', i.subtotal, 'discount_total', i.discount_total,
    'tax_total', i.tax_total, 'total', i.total, 'paid_amount', i.paid_amount,
    'balance_due', i.balance_due, 'cost_total', i.cost_total,
    'journal_entry_id', i.journal_entry_id, 'cogs_entry_id', i.cogs_entry_id,
    'payments', coalesce((
      select jsonb_agg(jsonb_build_object('id', p.id, 'payment_no', p.payment_no, 'amount', p.amount, 'account_id', p.account_id, 'method', p.method))
      from public.payments p where p.sales_invoice_id = i.id
    ), '[]'::jsonb),
    'updated_at', i.updated_at
  )
  from public.sales_invoices i where i.id = p_invoice_id;
$$;

create or replace function app.purchase_invoice_summary(p_invoice_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'invoice_id', i.id, 'invoice_no', i.invoice_no, 'supplier_id', i.supplier_id,
    'invoice_date', i.invoice_date, 'due_date', i.due_date, 'status', i.status,
    'subtotal', i.subtotal, 'discount_total', i.discount_total, 'tax_total', i.tax_total,
    'total', i.total, 'paid_amount', i.paid_amount, 'balance_due', i.balance_due,
    'journal_entry_id', i.journal_entry_id,
    'payments', coalesce((
      select jsonb_agg(jsonb_build_object('id', p.id, 'payment_no', p.payment_no, 'amount', p.amount, 'account_id', p.account_id, 'method', p.method))
      from public.payments p where p.purchase_invoice_id = i.id
    ), '[]'::jsonb),
    'updated_at', i.updated_at
  )
  from public.purchase_invoices i where i.id = p_invoice_id;
$$;

-- ---------------------------------------------------------------------------
-- Operation handlers
-- ---------------------------------------------------------------------------
create or replace function app.sync_confirm_sales_invoice(
  p_tenant_id uuid,
  p_payload jsonb,
  p_user uuid,
  p_idem_key text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_inv_id uuid;
  v_existing public.sales_invoices;
  v_item jsonb;
  v_idx integer := 0;
  v_customer_id uuid;
  v_pay jsonb;
  v_pay_idx integer := 0;
  v_payment_id uuid;
  v_payment_ids jsonb := '[]'::jsonb;
  v_pay_ids uuid[] := array[]::uuid[];
  v_item_count integer := 0;
begin
  begin
    v_inv_id := coalesce((p_payload ->> 'id')::uuid, gen_random_uuid());
  exception when others then
    raise exception 'a valid invoice id is required' using errcode = '22023';
  end;

  select * into v_existing from public.sales_invoices where id = v_inv_id;
  if found then
    if v_existing.tenant_id <> p_tenant_id then
      return jsonb_build_object('ok', false, 'conflict', true, 'error_code', 'ID_COLLISION',
        'error_message', 'invoice id belongs to another business');
    end if;
    if v_existing.status <> 'draft' then
      return jsonb_build_object('ok', true, 'duplicate', true, 'result', app.sales_invoice_summary(v_inv_id));
    end if;
  end if;

  v_customer_id := nullif(p_payload ->> 'customer_id', '')::uuid;

  if v_existing.id is null then
    insert into public.sales_invoices (
      id, tenant_id, branch_id, warehouse_id, invoice_no, invoice_type, customer_id, customer_name,
      invoice_date, due_date, notes, created_by
    ) values (
      v_inv_id, p_tenant_id, nullif(p_payload ->> 'branch_id', '')::uuid,
      nullif(p_payload ->> 'warehouse_id', '')::uuid,
      coalesce(nullif(p_payload ->> 'invoice_no', ''), ''),
      coalesce(p_payload ->> 'invoice_type', 'invoice'),
      v_customer_id, p_payload ->> 'customer_name',
      coalesce((p_payload ->> 'invoice_date')::date, current_date),
      (p_payload ->> 'due_date')::date,
      p_payload ->> 'notes', p_user
    );
  else
    update public.sales_invoices
      set customer_id = coalesce(v_customer_id, customer_id),
          customer_name = coalesce(p_payload ->> 'customer_name', customer_name),
          due_date = coalesce((p_payload ->> 'due_date')::date, due_date),
          notes = coalesce(p_payload ->> 'notes', notes)
      where id = v_inv_id;
  end if;

  if p_payload ? 'items' and jsonb_typeof(p_payload -> 'items') = 'array' then
    for v_item in select value from jsonb_array_elements(p_payload -> 'items') loop
      v_idx := v_idx + 1;
      insert into public.sales_invoice_items (
        id, tenant_id, invoice_id, line_no, product_id, description, quantity, unit_price,
        discount_amount, tax_rate, warehouse_id
      ) values (
        coalesce(nullif(v_item ->> 'id', '')::uuid, gen_random_uuid()), p_tenant_id, v_inv_id,
        coalesce((v_item ->> 'line_no')::integer, v_idx),
        nullif(v_item ->> 'product_id', '')::uuid,
        coalesce(
          nullif(v_item ->> 'description', ''),
          (select p.name from public.products p where p.id = nullif(v_item ->> 'product_id', '')::uuid and p.tenant_id = p_tenant_id),
          'Item ' || v_idx::text
        ),
        (v_item ->> 'quantity')::numeric,
        coalesce((v_item ->> 'unit_price')::numeric, 0),
        coalesce((v_item ->> 'discount_amount')::numeric, 0),
        coalesce((v_item ->> 'tax_rate')::numeric, 0),
        nullif(v_item ->> 'warehouse_id', '')::uuid
      );
      v_item_count := v_item_count + 1;
    end loop;
  end if;

  if v_item_count = 0 and not exists (select 1 from public.sales_invoice_items i where i.invoice_id = v_inv_id) then
    raise exception 'an invoice must contain at least one item' using errcode = '22023';
  end if;

  -- Walk-in POS sales with immediate payment are booked to a default counter customer.
  if v_customer_id is null and p_payload ? 'payments' and jsonb_array_length(coalesce(p_payload -> 'payments', '[]'::jsonb)) > 0 then
    v_customer_id := app.get_walkin_customer(p_tenant_id);
    perform set_config('app.document_posting', 'on', true);
    update public.sales_invoices set customer_id = v_customer_id, customer_name = coalesce(customer_name, 'Walk-in Customer') where id = v_inv_id;
    perform set_config('app.document_posting', '', true);
  end if;

  perform app.confirm_sales_invoice_internal(v_inv_id, p_user);

  if p_payload ? 'payments' and jsonb_typeof(p_payload -> 'payments') = 'array' then
    for v_pay in select value from jsonb_array_elements(p_payload -> 'payments') loop
      v_pay_idx := v_pay_idx + 1;
      v_payment_id := coalesce(nullif(v_pay ->> 'id', '')::uuid, gen_random_uuid());
      perform app.record_customer_payment_internal(
        p_tenant_id, coalesce(nullif(v_pay ->> 'customer_id', '')::uuid, v_customer_id),
        (v_pay ->> 'amount')::numeric, (v_pay ->> 'account_id')::uuid,
        coalesce((v_pay ->> 'payment_date')::date, (p_payload ->> 'invoice_date')::date, current_date),
        v_inv_id, coalesce(v_pay ->> 'method', 'cash'), v_pay ->> 'reference', v_pay ->> 'notes',
        'sync-pay:' || v_inv_id::text || ':' || v_pay_idx::text, v_payment_id, p_user
      );
      v_payment_ids := v_payment_ids || jsonb_build_array(v_payment_id);
    end loop;
  end if;

  return jsonb_build_object('ok', true, 'duplicate', false, 'result', app.sales_invoice_summary(v_inv_id));
end;
$$;

create or replace function app.sync_confirm_purchase_invoice(
  p_tenant_id uuid,
  p_payload jsonb,
  p_user uuid,
  p_idem_key text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_inv_id uuid;
  v_existing public.purchase_invoices;
  v_item jsonb;
  v_idx integer := 0;
  v_pay jsonb;
  v_pay_idx integer := 0;
  v_item_count integer := 0;
  v_supplier_id uuid;
begin
  begin
    v_inv_id := coalesce((p_payload ->> 'id')::uuid, gen_random_uuid());
  exception when others then
    raise exception 'a valid invoice id is required' using errcode = '22023';
  end;

  select * into v_existing from public.purchase_invoices where id = v_inv_id;
  if found then
    if v_existing.tenant_id <> p_tenant_id then
      return jsonb_build_object('ok', false, 'conflict', true, 'error_code', 'ID_COLLISION',
        'error_message', 'invoice id belongs to another business');
    end if;
    if v_existing.status <> 'draft' then
      return jsonb_build_object('ok', true, 'duplicate', true, 'result', app.purchase_invoice_summary(v_inv_id));
    end if;
  end if;

  v_supplier_id := nullif(p_payload ->> 'supplier_id', '')::uuid;

  if v_existing.id is null then
    insert into public.purchase_invoices (
      id, tenant_id, branch_id, warehouse_id, invoice_no, supplier_id, supplier_invoice_no,
      invoice_date, due_date, notes, created_by
    ) values (
      v_inv_id, p_tenant_id, nullif(p_payload ->> 'branch_id', '')::uuid,
      nullif(p_payload ->> 'warehouse_id', '')::uuid,
      coalesce(nullif(p_payload ->> 'invoice_no', ''), ''),
      v_supplier_id, p_payload ->> 'supplier_invoice_no',
      coalesce((p_payload ->> 'invoice_date')::date, current_date),
      (p_payload ->> 'due_date')::date,
      p_payload ->> 'notes', p_user
    );
  end if;

  if p_payload ? 'items' and jsonb_typeof(p_payload -> 'items') = 'array' then
    for v_item in select value from jsonb_array_elements(p_payload -> 'items') loop
      v_idx := v_idx + 1;
      insert into public.purchase_invoice_items (
        id, tenant_id, invoice_id, line_no, product_id, description, quantity, unit_price,
        discount_amount, tax_rate
      ) values (
        coalesce(nullif(v_item ->> 'id', '')::uuid, gen_random_uuid()), p_tenant_id, v_inv_id,
        coalesce((v_item ->> 'line_no')::integer, v_idx),
        nullif(v_item ->> 'product_id', '')::uuid,
        coalesce(
          nullif(v_item ->> 'description', ''),
          (select p.name from public.products p where p.id = nullif(v_item ->> 'product_id', '')::uuid and p.tenant_id = p_tenant_id),
          'Item ' || v_idx::text
        ),
        (v_item ->> 'quantity')::numeric,
        coalesce((v_item ->> 'unit_price')::numeric, 0),
        coalesce((v_item ->> 'discount_amount')::numeric, 0),
        coalesce((v_item ->> 'tax_rate')::numeric, 0)
      );
      v_item_count := v_item_count + 1;
    end loop;
  end if;

  if v_item_count = 0 and not exists (select 1 from public.purchase_invoice_items i where i.invoice_id = v_inv_id) then
    raise exception 'a purchase invoice must contain at least one item' using errcode = '22023';
  end if;

  perform app.confirm_purchase_invoice_internal(v_inv_id, p_user);

  if p_payload ? 'payments' and jsonb_typeof(p_payload -> 'payments') = 'array' then
    for v_pay in select value from jsonb_array_elements(p_payload -> 'payments') loop
      v_pay_idx := v_pay_idx + 1;
      perform app.record_supplier_payment_internal(
        p_tenant_id, v_supplier_id, (v_pay ->> 'amount')::numeric, (v_pay ->> 'account_id')::uuid,
        coalesce((v_pay ->> 'payment_date')::date, (p_payload ->> 'invoice_date')::date, current_date),
        v_inv_id, coalesce(v_pay ->> 'method', 'cash'), v_pay ->> 'reference', v_pay ->> 'notes',
        'sync-pay:' || v_inv_id::text || ':' || v_pay_idx::text,
        coalesce(nullif(v_pay ->> 'id', '')::uuid, gen_random_uuid()), p_user
      );
    end loop;
  end if;

  return jsonb_build_object('ok', true, 'duplicate', false, 'result', app.purchase_invoice_summary(v_inv_id));
end;
$$;

-- ---------------------------------------------------------------------------
-- Dispatcher
-- ---------------------------------------------------------------------------
create or replace function app.sync_apply_operation(
  p_tenant_id uuid,
  p_op jsonb,
  p_user uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_key text;
  v_type text;
  v_payload jsonb;
  v_hash text;
  v_existing public.sync_operations;
  v_permission text;
  v_handler jsonb;
  v_status text;
  v_result jsonb;
  v_error_code text;
  v_error_message text;
  v_entity_id uuid;
  v_entry_id uuid;
  v_entitlements jsonb;
  v_reason text;
begin
  if p_op is null or jsonb_typeof(p_op) <> 'object' then
    return jsonb_build_object('idempotency_key', null, 'status', 'rejected', 'error_code', 'INVALID_OPERATION',
      'error_message', 'each operation must be a JSON object');
  end if;
  v_key := nullif(btrim(coalesce(p_op ->> 'idempotency_key', '')), '');
  v_type := nullif(btrim(coalesce(p_op ->> 'operation_type', '')), '');
  v_payload := coalesce(p_op -> 'payload', '{}'::jsonb);
  if v_key is null or v_type is null then
    return jsonb_build_object('idempotency_key', v_key, 'status', 'rejected', 'error_code', 'INVALID_OPERATION',
      'error_message', 'idempotency_key and operation_type are required');
  end if;
  if jsonb_typeof(v_payload) <> 'object' then
    return jsonb_build_object('idempotency_key', v_key, 'status', 'rejected', 'error_code', 'INVALID_OPERATION',
      'error_message', 'payload must be a JSON object');
  end if;

  v_hash := md5(v_type || '|' || v_payload::text);

  select * into v_existing from public.sync_operations
  where tenant_id = p_tenant_id and idempotency_key = v_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      return jsonb_build_object('idempotency_key', v_key, 'status', 'conflict', 'error_code', 'IDEMPOTENCY_KEY_REUSED',
        'error_message', 'this idempotency key was already used for a different operation');
    end if;
    return jsonb_build_object(
      'idempotency_key', v_key,
      'status', case when v_existing.status = 'applied' then 'duplicate' else v_existing.status end,
      'error_code', v_existing.error_code,
      'error_message', v_existing.error_message,
      'result', v_existing.result,
      'duplicate', true
    );
  end if;

  v_permission := case v_type
    when 'customer.upsert' then 'customers.manage'
    when 'supplier.upsert' then 'suppliers.manage'
    when 'product.upsert' then 'inventory.manage'
    when 'sales_invoice.confirm' then 'sales.confirm'
    when 'purchase_invoice.confirm' then 'purchases.confirm'
    when 'customer_payment.create' then 'payments.manage'
    when 'supplier_payment.create' then 'payments.manage'
    when 'expense.confirm' then 'expenses.manage'
    when 'account_transfer.confirm' then 'payments.manage'
    when 'journal_entry.post' then 'accounting.post'
    else null
  end;

  if v_permission is null then
    v_status := 'rejected';
    v_error_code := 'UNKNOWN_OPERATION';
    v_error_message := format('unsupported operation type: %s', v_type);
    insert into public.sync_operations (tenant_id, idempotency_key, operation_type, entity_id, payload_hash, status, error_code, error_message, processed_by)
    values (p_tenant_id, v_key, v_type, null, v_hash, v_status, v_error_code, v_error_message, p_user);
    return jsonb_build_object('idempotency_key', v_key, 'status', v_status, 'error_code', v_error_code, 'error_message', v_error_message);
  end if;

  v_entitlements := app.license_entitlements(p_tenant_id);
  if (v_entitlements ->> 'access_mode') is distinct from 'full' then
    v_status := 'rejected';
    v_error_code := 'LICENSE_RESTRICTED';
    v_reason := coalesce(v_entitlements ->> 'reason', 'restricted');
    v_error_message := format('write access is not available for this business (%s)', v_reason);
    insert into public.sync_operations (tenant_id, idempotency_key, operation_type, entity_id, payload_hash, status, error_code, error_message, processed_by)
    values (p_tenant_id, v_key, v_type, null, v_hash, v_status, v_error_code, v_error_message, p_user);
    return jsonb_build_object('idempotency_key', v_key, 'status', v_status, 'error_code', v_error_code, 'error_message', v_error_message);
  end if;

  if not app.has_permission(p_tenant_id, v_permission) then
    v_status := 'rejected';
    v_error_code := 'PERMISSION_DENIED';
    v_error_message := format('permission denied: %s', v_permission);
    insert into public.sync_operations (tenant_id, idempotency_key, operation_type, entity_id, payload_hash, status, error_code, error_message, processed_by)
    values (p_tenant_id, v_key, v_type, null, v_hash, v_status, v_error_code, v_error_message, p_user);
    return jsonb_build_object('idempotency_key', v_key, 'status', v_status, 'error_code', v_error_code, 'error_message', v_error_message);
  end if;

  begin
    v_handler := case v_type
      when 'customer.upsert' then app.sync_upsert_party('customers', p_tenant_id, v_payload, p_user)
      when 'supplier.upsert' then app.sync_upsert_party('suppliers', p_tenant_id, v_payload, p_user)
      when 'product.upsert' then app.sync_upsert_product(p_tenant_id, v_payload, p_user)
      when 'sales_invoice.confirm' then app.sync_confirm_sales_invoice(p_tenant_id, v_payload, p_user, v_key)
      when 'purchase_invoice.confirm' then app.sync_confirm_purchase_invoice(p_tenant_id, v_payload, p_user, v_key)
      when 'expense.confirm' then app.sync_confirm_expense(p_tenant_id, v_payload, p_user)
      when 'account_transfer.confirm' then app.sync_confirm_account_transfer(p_tenant_id, v_payload, p_user)
      when 'journal_entry.post' then app.sync_post_journal_entry(p_tenant_id, v_payload, p_user, v_key)
      when 'customer_payment.create' then app.sync_create_payment(p_tenant_id, 'customer', v_payload, p_user, v_key)
      when 'supplier_payment.create' then app.sync_create_payment(p_tenant_id, 'supplier', v_payload, p_user, v_key)
      else null
    end;
  exception
    when others then
      v_handler := jsonb_build_object(
        'ok', false,
        'error_code', case sqlstate
          when '42501' then 'PERMISSION_DENIED'
          when '23505' then 'DUPLICATE'
          when '23514' then 'VALIDATION_FAILED'
          when '23503' then 'VALIDATION_FAILED'
          when '23502' then 'VALIDATION_FAILED'
          when '22P02' then 'VALIDATION_FAILED'
          when '22003' then 'VALIDATION_FAILED'
          when '22007' then 'VALIDATION_FAILED'
          when '22023' then 'VALIDATION_FAILED'
          when 'P0002' then 'NOT_FOUND'
          when '55000' then 'INVALID_STATE'
          when 'P0001' then 'BUSINESS_RULE_VIOLATION'
          else 'INTERNAL_ERROR'
        end,
        'error_message', sqlerrm
      );
  end;

  if coalesce((v_handler ->> 'ok')::boolean, false) then
    v_status := 'applied';
    v_result := v_handler -> 'result';
    v_error_code := null;
    v_error_message := null;
  elsif coalesce((v_handler ->> 'conflict')::boolean, false) then
    v_status := 'conflict';
    v_error_code := v_handler ->> 'error_code';
    v_error_message := v_handler ->> 'error_message';
    v_result := jsonb_build_object('server_state', v_handler -> 'server_state');
  else
    v_status := 'rejected';
    v_error_code := coalesce(v_handler ->> 'error_code', 'REJECTED');
    v_error_message := coalesce(v_handler ->> 'error_message', 'operation rejected');
    v_result := null;
  end if;

  begin
    v_entity_id := (coalesce(v_result ->> 'id', v_result ->> 'invoice_id', v_result ->> 'payment_id', v_result ->> 'entry_id'))::uuid;
  exception when others then
    v_entity_id := null;
  end;

  insert into public.sync_operations (
    tenant_id, idempotency_key, operation_type, entity_id, payload_hash, status,
    result, error_code, error_message, processed_by
  ) values (
    p_tenant_id, v_key, v_type, v_entity_id, v_hash, v_status, v_result, v_error_code, v_error_message, p_user
  );

  if v_status = 'applied' then
    perform app.record_tenant_audit(
      p_tenant_id, 'sync.' || v_type, 'sync_operation', v_key, null,
      jsonb_build_object('status', 'applied'), jsonb_build_object('idempotency_key', v_key)
    );
  end if;

  return jsonb_build_object(
    'idempotency_key', v_key,
    'operation_type', v_type,
    'status', v_status,
    'error_code', v_error_code,
    'error_message', v_error_message,
    'result', v_result,
    'duplicate', false
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Public RPCs
-- ---------------------------------------------------------------------------
create or replace function public.sync_push(
  p_tenant_id uuid,
  p_operations jsonb,
  p_device_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_results jsonb := '[]'::jsonb;
  v_op jsonb;
  v_op_result jsonb;
begin
  if auth.uid() is null then
    raise exception 'authentication required' using errcode = '28000';
  end if;
  if not app.is_tenant_member(p_tenant_id) then
    raise exception 'not a member of this business' using errcode = '42501';
  end if;
  if p_operations is null or jsonb_typeof(p_operations) <> 'array' then
    raise exception 'operations must be a JSON array' using errcode = '22023';
  end if;
  if jsonb_array_length(p_operations) > 100 then
    raise exception 'at most 100 operations are allowed per batch' using errcode = '22023';
  end if;

  for v_op in select value from jsonb_array_elements(p_operations) loop
    begin
      v_op_result := app.sync_apply_operation(p_tenant_id, v_op, auth.uid());
    exception when others then
      v_op_result := jsonb_build_object(
        'idempotency_key', v_op ->> 'idempotency_key',
        'status', 'rejected',
        'error_code', 'INTERNAL_ERROR',
        'error_message', sqlerrm
      );
    end;
    v_results := v_results || jsonb_build_array(v_op_result);
  end loop;

  if p_device_id is not null then
    insert into public.sync_metadata (tenant_id, device_id, user_id, last_pushed_at)
    values (p_tenant_id, p_device_id, auth.uid(), now())
    on conflict (tenant_id, device_id) do update
      set last_pushed_at = now(), user_id = excluded.user_id;
  end if;

  return jsonb_build_object('results', v_results, 'server_time', now());
end;
$$;

create or replace function public.sync_pull(
  p_tenant_id uuid,
  p_since timestamptz default 'epoch',
  p_device_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_since timestamptz := coalesce(p_since, 'epoch');
  v_now timestamptz := now();
  v_result jsonb;
begin
  if auth.uid() is null then
    raise exception 'authentication required' using errcode = '28000';
  end if;
  if not app.is_tenant_member(p_tenant_id) then
    raise exception 'not a member of this business' using errcode = '42501';
  end if;
  perform app.require_read(p_tenant_id);

  v_result := jsonb_build_object(
    'server_time', v_now,
    'tenant', (select to_jsonb(t) from public.tenants t where t.id = p_tenant_id),
    'branches', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.branches x where x.tenant_id = p_tenant_id and x.updated_at > v_since), '[]'::jsonb),
    'chart_of_accounts', coalesce((select jsonb_agg(to_jsonb(x) order by x.code) from public.chart_of_accounts x where x.tenant_id = p_tenant_id and x.updated_at > v_since), '[]'::jsonb),
    'fiscal_years', coalesce((select jsonb_agg(to_jsonb(x) order by x.start_date) from public.fiscal_years x where x.tenant_id = p_tenant_id and x.updated_at > v_since), '[]'::jsonb),
    'accounting_periods', coalesce((select jsonb_agg(to_jsonb(x) order by x.start_date) from public.accounting_periods x where x.tenant_id = p_tenant_id and x.updated_at > v_since), '[]'::jsonb),
    'warehouses', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.warehouses x where x.tenant_id = p_tenant_id and x.updated_at > v_since), '[]'::jsonb),
    'cash_accounts', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.cash_accounts x where x.tenant_id = p_tenant_id and x.updated_at > v_since), '[]'::jsonb),
    'bank_accounts', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.bank_accounts x where x.tenant_id = p_tenant_id and x.updated_at > v_since), '[]'::jsonb),
    'product_units', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.product_units x where x.tenant_id = p_tenant_id and x.created_at > v_since), '[]'::jsonb),
    'product_categories', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.product_categories x where x.tenant_id = p_tenant_id and x.updated_at > v_since), '[]'::jsonb),
    'products', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.products x where x.tenant_id = p_tenant_id and x.updated_at > v_since), '[]'::jsonb),
    'customers', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.customers x where x.tenant_id = p_tenant_id and x.updated_at > v_since), '[]'::jsonb),
    'suppliers', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.suppliers x where x.tenant_id = p_tenant_id and x.updated_at > v_since), '[]'::jsonb),
    'sales_invoices', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.sales_invoices x where x.tenant_id = p_tenant_id and x.updated_at > v_since), '[]'::jsonb),
    'sales_invoice_items', coalesce((
      select jsonb_agg(to_jsonb(i) order by i.invoice_id, i.line_no)
      from public.sales_invoice_items i
      join public.sales_invoices inv on inv.id = i.invoice_id
      where i.tenant_id = p_tenant_id and (inv.updated_at > v_since or i.created_at > v_since)
    ), '[]'::jsonb),
    'sales_returns', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.sales_returns x where x.tenant_id = p_tenant_id and x.updated_at > v_since), '[]'::jsonb),
    'sales_return_items', coalesce((
      select jsonb_agg(to_jsonb(i) order by i.return_id, i.line_no)
      from public.sales_return_items i
      join public.sales_returns r on r.id = i.return_id
      where i.tenant_id = p_tenant_id and r.updated_at > v_since
    ), '[]'::jsonb),
    'purchase_invoices', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.purchase_invoices x where x.tenant_id = p_tenant_id and x.updated_at > v_since), '[]'::jsonb),
    'purchase_invoice_items', coalesce((
      select jsonb_agg(to_jsonb(i) order by i.invoice_id, i.line_no)
      from public.purchase_invoice_items i
      join public.purchase_invoices inv on inv.id = i.invoice_id
      where i.tenant_id = p_tenant_id and (inv.updated_at > v_since or i.created_at > v_since)
    ), '[]'::jsonb),
    'payments', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.payments x where x.tenant_id = p_tenant_id and x.created_at > v_since), '[]'::jsonb),
    'expenses', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.expenses x where x.tenant_id = p_tenant_id and x.updated_at > v_since), '[]'::jsonb),
    'account_transfers', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.account_transfers x where x.tenant_id = p_tenant_id and x.updated_at > v_since), '[]'::jsonb),
    'journal_entries', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.journal_entries x where x.tenant_id = p_tenant_id and x.created_at > v_since), '[]'::jsonb),
    'journal_entry_lines', coalesce((select jsonb_agg(to_jsonb(x) order by x.entry_id, x.line_no) from public.journal_entry_lines x where x.tenant_id = p_tenant_id and x.created_at > v_since), '[]'::jsonb),
    'inventory_movements', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.inventory_movements x where x.tenant_id = p_tenant_id and x.created_at > v_since), '[]'::jsonb),
    'stock_transfers', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.stock_transfers x where x.tenant_id = p_tenant_id and x.tenant_id = p_tenant_id and (x.created_at > v_since or x.completed_at > v_since)), '[]'::jsonb),
    'inventory_counts', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.inventory_counts x where x.tenant_id = p_tenant_id and (x.created_at > v_since or x.completed_at > v_since)), '[]'::jsonb)
  );

  if p_device_id is not null then
    insert into public.sync_metadata (tenant_id, device_id, user_id, last_pulled_at, last_cursor)
    values (p_tenant_id, p_device_id, auth.uid(), now(), v_now)
    on conflict (tenant_id, device_id) do update
      set last_pulled_at = now(), last_cursor = v_now, user_id = excluded.user_id;
  end if;

  return v_result;
end;
$$;
