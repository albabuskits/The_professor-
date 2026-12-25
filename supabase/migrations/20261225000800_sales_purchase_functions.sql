-- The Professor — 0008: business posting functions (sales, purchases, payments)

create or replace function app.system_account_id(p_tenant_id uuid, p_key text)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  select ca.id into v_id
  from public.chart_of_accounts ca
  where ca.tenant_id = p_tenant_id and ca.system_key = p_key and ca.is_active;
  if v_id is null then
    raise exception 'ledger account "%" is not configured for this business', p_key using errcode = 'P0002';
  end if;
  return v_id;
end;
$$;

-- ===========================================================================
-- SALES INVOICE CONFIRMATION
-- ===========================================================================
create or replace function app.confirm_sales_invoice_internal(
  p_invoice_id uuid,
  p_performed_by uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_inv public.sales_invoices;
  v_item record;
  v_prod public.products;
  v_performed_by uuid := coalesce(p_performed_by, auth.uid());
  v_subtotal numeric(19, 4) := 0;
  v_discount numeric(19, 4) := 0;
  v_tax numeric(19, 4) := 0;
  v_total numeric(19, 4) := 0;
  v_cost_total numeric(19, 4) := 0;
  v_net numeric(19, 4);
  v_tax_amount numeric(19, 4);
  v_line_total numeric(19, 4);
  v_unit_cost numeric(19, 4);
  v_wh uuid;
  v_item_wh uuid;
  v_qty numeric(19, 4);
  v_customer_name text;
  v_sales_lines jsonb := '[]'::jsonb;
  v_cogs_lines jsonb := '[]'::jsonb;
  v_je uuid;
  v_cogs_je uuid;
  v_ar uuid;
  v_sales uuid;
  v_vat uuid;
  v_discounts uuid;
  v_cogs uuid;
  v_inventory uuid;
begin
  select * into v_inv from public.sales_invoices where id = p_invoice_id for update;
  if not found then
    raise exception 'sales invoice not found' using errcode = 'P0002';
  end if;
  if v_inv.status = 'void' then
    raise exception 'void sales invoices cannot be confirmed' using errcode = '55000';
  end if;
  if v_inv.status <> 'draft' then
    return v_inv.id;
  end if;

  select coalesce(
    v_inv.warehouse_id,
    (select w.id from public.warehouses w where w.tenant_id = v_inv.tenant_id and w.is_default limit 1),
    (select w.id from public.warehouses w where w.tenant_id = v_inv.tenant_id and w.is_active order by w.created_at limit 1)
  ) into v_wh;

  if v_inv.customer_id is not null then
    select c.name into v_customer_name from public.customers c where c.id = v_inv.customer_id;
  end if;

  v_ar := app.system_account_id(v_inv.tenant_id, 'accounts_receivable');
  v_sales := app.system_account_id(v_inv.tenant_id, 'sales');
  v_vat := app.system_account_id(v_inv.tenant_id, 'tax_payable');
  v_discounts := app.system_account_id(v_inv.tenant_id, 'discounts_allowed');
  v_cogs := app.system_account_id(v_inv.tenant_id, 'cost_of_goods_sold');
  v_inventory := app.system_account_id(v_inv.tenant_id, 'inventory');

  for v_item in
    select i.* from public.sales_invoice_items i
    where i.invoice_id = p_invoice_id order by i.line_no, i.id
  loop
    v_net := round(v_item.quantity * v_item.unit_price - v_item.discount_amount, 4);
    v_tax_amount := round(v_net * v_item.tax_rate / 100, 4);
    v_line_total := v_net + v_tax_amount;
    v_unit_cost := 0;

    v_subtotal := v_subtotal + round(v_item.quantity * v_item.unit_price, 4);
    v_discount := v_discount + v_item.discount_amount;
    v_tax := v_tax + v_tax_amount;
    v_total := v_total + v_line_total;

    v_item_wh := null;
    if v_item.product_id is not null then
      select * into v_prod from public.products where id = v_item.product_id;
      if v_prod.track_inventory then
        v_item_wh := coalesce(v_item.warehouse_id, v_wh);
        if v_item_wh is null then
          raise exception 'no warehouse configured for product %', v_prod.name using errcode = 'P0002';
        end if;
        v_qty := v_item.quantity;
        v_unit_cost := coalesce(nullif(v_prod.average_cost, 0), v_prod.purchase_price, 0);

        insert into public.inventory_movements (
          tenant_id, warehouse_id, product_id, movement_type, quantity, unit_cost,
          movement_date, reference_type, reference_id, notes, idempotency_key, created_by
        ) values (
          v_inv.tenant_id, v_item_wh, v_item.product_id, 'sale', -v_qty, v_unit_cost,
          v_inv.invoice_date, 'sales_invoice', v_inv.id,
          'Sale ' || v_inv.invoice_no,
          'sale:' || v_inv.id::text || ':' || v_item.id::text, v_performed_by
        );

        v_unit_cost := round(v_qty * v_unit_cost, 4);
        v_cost_total := v_cost_total + v_unit_cost;
      end if;
    end if;

    update public.sales_invoice_items
      set tax_amount = v_tax_amount, line_total = v_line_total,
          unit_cost = case when v_item_wh is null then 0 else round(v_unit_cost / v_item.quantity, 4) end,
          warehouse_id = v_item_wh
      where id = v_item.id;
  end loop;

  if v_total <= 0 then
    raise exception 'sales invoice total must be greater than zero' using errcode = '23514';
  end if;

  v_sales_lines := jsonb_build_array(
    jsonb_build_object('account_id', v_ar, 'debit', v_total, 'credit', 0, 'description', 'Accounts receivable',
                       'party_type', case when v_inv.customer_id is not null then 'customer' end,
                       'party_id', v_inv.customer_id),
    jsonb_build_object('account_id', v_sales, 'debit', 0, 'credit', v_subtotal, 'description', 'Sales revenue')
  );
  if v_discount > 0 then
    v_sales_lines := v_sales_lines || jsonb_build_array(
      jsonb_build_object('account_id', v_discounts, 'debit', v_discount, 'credit', 0, 'description', 'Discounts allowed')
    );
  end if;
  if v_tax > 0 then
    v_sales_lines := v_sales_lines || jsonb_build_array(
      jsonb_build_object('account_id', v_vat, 'debit', 0, 'credit', v_tax, 'description', 'VAT payable')
    );
  end if;

  v_je := app.post_journal_entry_internal(
    v_inv.tenant_id, v_inv.invoice_date, 'Sales invoice ' || v_inv.invoice_no, v_sales_lines,
    'sales_invoice', v_inv.id, 'sales_invoice:' || v_inv.id::text || ':revenue', v_inv.invoice_no,
    null, v_performed_by
  );

  v_cogs_je := null;
  if v_cost_total > 0 then
    v_cogs_lines := jsonb_build_array(
      jsonb_build_object('account_id', v_cogs, 'debit', v_cost_total, 'credit', 0, 'description', 'Cost of goods sold'),
      jsonb_build_object('account_id', v_inventory, 'debit', 0, 'credit', v_cost_total, 'description', 'Inventory relief')
    );
    v_cogs_je := app.post_journal_entry_internal(
      v_inv.tenant_id, v_inv.invoice_date, 'Cost of goods sold for invoice ' || v_inv.invoice_no, v_cogs_lines,
      'sales_invoice_cogs', v_inv.id, 'sales_invoice:' || v_inv.id::text || ':cogs', v_inv.invoice_no,
      null, v_performed_by
    );
  end if;

  perform set_config('app.document_posting', 'on', true);
  update public.sales_invoices
    set subtotal = v_subtotal,
        discount_total = v_discount,
        tax_total = v_tax,
        total = v_total,
        balance_due = v_total - paid_amount,
        cost_total = v_cost_total,
        customer_name = coalesce(v_inv.customer_name, v_customer_name),
        currency = coalesce(v_inv.currency, (select t.base_currency from public.tenants t where t.id = v_inv.tenant_id)),
        status = 'confirmed',
        journal_entry_id = v_je,
        cogs_entry_id = v_cogs_je,
        confirmed_at = now()
    where id = p_invoice_id;
  perform set_config('app.document_posting', '', true);

  perform app.record_tenant_audit(
    v_inv.tenant_id, 'sales_invoice.confirmed', 'sales_invoice', p_invoice_id::text,
    jsonb_build_object('status', 'draft'),
    jsonb_build_object('status', 'confirmed', 'total', v_total, 'journal_entry_id', v_je)
  );

  return p_invoice_id;
exception
  when others then
    perform set_config('app.document_posting', '', true);
    raise;
end;
$$;

create or replace function public.confirm_sales_invoice(p_invoice_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant_id uuid;
begin
  select tenant_id into v_tenant_id from public.sales_invoices where id = p_invoice_id;
  if not found then
    raise exception 'sales invoice not found' using errcode = 'P0002';
  end if;
  perform app.require_permission(v_tenant_id, 'sales.confirm');
  return app.confirm_sales_invoice_internal(p_invoice_id, auth.uid());
end;
$$;

-- ===========================================================================
-- CUSTOMER PAYMENTS (RECEIPTS)
-- ===========================================================================
create or replace function app.record_customer_payment_internal(
  p_tenant_id uuid,
  p_customer_id uuid,
  p_amount numeric,
  p_account_id uuid,
  p_payment_date date default current_date,
  p_sales_invoice_id uuid default null,
  p_method text default 'cash',
  p_reference text default null,
  p_notes text default null,
  p_idempotency_key text default null,
  p_payment_id uuid default null,
  p_performed_by uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_payment_id uuid := coalesce(p_payment_id, gen_random_uuid());
  v_existing public.payments;
  v_customer public.customers;
  v_account public.chart_of_accounts;
  v_inv public.sales_invoices;
  v_amount numeric(19, 4);
  v_paid numeric(19, 4);
  v_je uuid;
  v_ar uuid;
  v_payment_no text;
  v_branch_id uuid;
  v_performed_by uuid := coalesce(p_performed_by, auth.uid());
  v_lines jsonb;
begin
  if p_amount is null or p_amount <= 0 then
    raise exception 'payment amount must be greater than zero' using errcode = '22023';
  end if;
  if p_amount <> round(p_amount, 4) then
    raise exception 'payment amount may have at most 4 decimal places' using errcode = '22023';
  end if;
  v_amount := p_amount;

  if p_idempotency_key is not null then
    select * into v_existing from public.payments
    where tenant_id = p_tenant_id and idempotency_key = p_idempotency_key;
    if found then
      if v_existing.party_id <> p_customer_id or v_existing.amount <> v_amount
         or v_existing.account_id <> p_account_id then
        raise exception 'idempotency key % was already used for a different payment', p_idempotency_key
          using errcode = '23505';
      end if;
      return v_existing.id;
    end if;
  end if;

  select * into v_customer from public.customers where id = p_customer_id and tenant_id = p_tenant_id;
  if not found then
    raise exception 'customer not found in this business' using errcode = 'P0002';
  end if;

  select * into v_account from public.chart_of_accounts
  where id = p_account_id and tenant_id = p_tenant_id and not is_group and is_active;
  if not found or v_account.account_type <> 'asset' then
    raise exception 'payment account must be a postable asset account of this business' using errcode = '23514';
  end if;

  if p_sales_invoice_id is not null then
    select * into v_inv from public.sales_invoices where id = p_sales_invoice_id for update;
    if not found or v_inv.tenant_id <> p_tenant_id then
      raise exception 'sales invoice not found in this business' using errcode = 'P0002';
    end if;
    if v_inv.customer_id is not null and v_inv.customer_id <> p_customer_id then
      raise exception 'customer does not match the invoice customer' using errcode = '23514';
    end if;
    if v_inv.status not in ('confirmed', 'partially_paid') then
      raise exception 'invoice % cannot receive payments in status %', v_inv.invoice_no, v_inv.status
        using errcode = '55000';
    end if;
    if v_amount > v_inv.balance_due then
      raise exception 'payment % exceeds the outstanding balance % of invoice %', v_amount, v_inv.balance_due, v_inv.invoice_no
        using errcode = '23514';
    end if;
    v_branch_id := v_inv.branch_id;
  end if;

  v_ar := app.system_account_id(p_tenant_id, 'accounts_receivable');
  v_lines := jsonb_build_array(
    jsonb_build_object('account_id', p_account_id, 'debit', v_amount, 'credit', 0, 'description', 'Payment received'),
    jsonb_build_object('account_id', v_ar, 'debit', 0, 'credit', v_amount, 'description', 'Customer receivable settled',
                       'party_type', 'customer', 'party_id', p_customer_id)
  );

  v_je := app.post_journal_entry_internal(
    p_tenant_id, coalesce(p_payment_date, current_date),
    'Customer receipt from ' || v_customer.name, v_lines,
    'customer_payment', v_payment_id, 'payment:' || v_payment_id::text || ':journal', p_reference,
    null, v_performed_by
  );

  insert into public.payments (
    id, tenant_id, branch_id, payment_type, party_type, party_id, sales_invoice_id,
    account_id, amount, payment_date, method, reference, notes, journal_entry_id,
    idempotency_key, created_by
  ) values (
    v_payment_id, p_tenant_id, v_branch_id, 'receipt', 'customer', p_customer_id, p_sales_invoice_id,
    p_account_id, v_amount, coalesce(p_payment_date, current_date), coalesce(p_method, 'cash'),
    p_reference, p_notes, v_je, p_idempotency_key, v_performed_by
  )
  returning payment_no into v_payment_no;

  if p_sales_invoice_id is not null then
    v_paid := v_inv.paid_amount + v_amount;
    perform set_config('app.document_posting', 'on', true);
    update public.sales_invoices
      set paid_amount = v_paid,
          balance_due = total - v_paid,
          status = case when v_paid >= total then 'paid' else 'partially_paid' end
      where id = p_sales_invoice_id;
    perform set_config('app.document_posting', '', true);
  end if;

  perform app.record_tenant_audit(
    p_tenant_id, 'customer_payment.recorded', 'payment', v_payment_id::text, null,
    jsonb_build_object('payment_no', v_payment_no, 'amount', v_amount, 'customer_id', p_customer_id,
                       'sales_invoice_id', p_sales_invoice_id, 'journal_entry_id', v_je)
  );

  return v_payment_id;
exception
  when others then
    perform set_config('app.document_posting', '', true);
    raise;
end;
$$;

create or replace function public.record_customer_payment(
  p_tenant_id uuid,
  p_customer_id uuid,
  p_amount numeric,
  p_account_id uuid,
  p_payment_date date default current_date,
  p_sales_invoice_id uuid default null,
  p_method text default 'cash',
  p_reference text default null,
  p_notes text default null,
  p_idempotency_key text default null,
  p_payment_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform app.require_permission(p_tenant_id, 'payments.manage');
  return app.record_customer_payment_internal(
    p_tenant_id, p_customer_id, p_amount, p_account_id, p_payment_date, p_sales_invoice_id,
    p_method, p_reference, p_notes, p_idempotency_key, p_payment_id, auth.uid()
  );
end;
$$;

-- ===========================================================================
-- SUPPLIER PAYMENTS
-- ===========================================================================
create or replace function app.record_supplier_payment_internal(
  p_tenant_id uuid,
  p_supplier_id uuid,
  p_amount numeric,
  p_account_id uuid,
  p_payment_date date default current_date,
  p_purchase_invoice_id uuid default null,
  p_method text default 'cash',
  p_reference text default null,
  p_notes text default null,
  p_idempotency_key text default null,
  p_payment_id uuid default null,
  p_performed_by uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_payment_id uuid := coalesce(p_payment_id, gen_random_uuid());
  v_existing public.payments;
  v_supplier public.suppliers;
  v_account public.chart_of_accounts;
  v_inv public.purchase_invoices;
  v_amount numeric(19, 4);
  v_paid numeric(19, 4);
  v_je uuid;
  v_ap uuid;
  v_payment_no text;
  v_performed_by uuid := coalesce(p_performed_by, auth.uid());
  v_lines jsonb;
begin
  if p_amount is null or p_amount <= 0 then
    raise exception 'payment amount must be greater than zero' using errcode = '22023';
  end if;
  if p_amount <> round(p_amount, 4) then
    raise exception 'payment amount may have at most 4 decimal places' using errcode = '22023';
  end if;
  v_amount := p_amount;

  if p_idempotency_key is not null then
    select * into v_existing from public.payments
    where tenant_id = p_tenant_id and idempotency_key = p_idempotency_key;
    if found then
      if v_existing.party_id <> p_supplier_id or v_existing.amount <> v_amount
         or v_existing.account_id <> p_account_id then
        raise exception 'idempotency key % was already used for a different payment', p_idempotency_key
          using errcode = '23505';
      end if;
      return v_existing.id;
    end if;
  end if;

  select * into v_supplier from public.suppliers where id = p_supplier_id and tenant_id = p_tenant_id;
  if not found then
    raise exception 'supplier not found in this business' using errcode = 'P0002';
  end if;

  select * into v_account from public.chart_of_accounts
  where id = p_account_id and tenant_id = p_tenant_id and not is_group and is_active;
  if not found or v_account.account_type <> 'asset' then
    raise exception 'payment account must be a postable asset account of this business' using errcode = '23514';
  end if;

  if p_purchase_invoice_id is not null then
    select * into v_inv from public.purchase_invoices where id = p_purchase_invoice_id for update;
    if not found or v_inv.tenant_id <> p_tenant_id then
      raise exception 'purchase invoice not found in this business' using errcode = 'P0002';
    end if;
    if v_inv.supplier_id <> p_supplier_id then
      raise exception 'supplier does not match the invoice supplier' using errcode = '23514';
    end if;
    if v_inv.status not in ('confirmed', 'partially_paid') then
      raise exception 'invoice % cannot receive payments in status %', v_inv.invoice_no, v_inv.status
        using errcode = '55000';
    end if;
    if v_amount > v_inv.balance_due then
      raise exception 'payment % exceeds the outstanding balance % of invoice %', v_amount, v_inv.balance_due, v_inv.invoice_no
        using errcode = '23514';
    end if;
  end if;

  v_ap := app.system_account_id(p_tenant_id, 'accounts_payable');
  v_lines := jsonb_build_array(
    jsonb_build_object('account_id', v_ap, 'debit', v_amount, 'credit', 0, 'description', 'Supplier payable settled',
                       'party_type', 'supplier', 'party_id', p_supplier_id),
    jsonb_build_object('account_id', p_account_id, 'debit', 0, 'credit', v_amount, 'description', 'Payment to supplier')
  );

  v_je := app.post_journal_entry_internal(
    p_tenant_id, coalesce(p_payment_date, current_date),
    'Supplier payment to ' || v_supplier.name, v_lines,
    'supplier_payment', v_payment_id, 'payment:' || v_payment_id::text || ':journal', p_reference,
    null, v_performed_by
  );

  insert into public.payments (
    id, tenant_id, payment_type, party_type, party_id, purchase_invoice_id,
    account_id, amount, payment_date, method, reference, notes, journal_entry_id,
    idempotency_key, created_by
  ) values (
    v_payment_id, p_tenant_id, 'payment', 'supplier', p_supplier_id, p_purchase_invoice_id,
    p_account_id, v_amount, coalesce(p_payment_date, current_date), coalesce(p_method, 'cash'),
    p_reference, p_notes, v_je, p_idempotency_key, v_performed_by
  )
  returning payment_no into v_payment_no;

  if p_purchase_invoice_id is not null then
    v_paid := v_inv.paid_amount + v_amount;
    perform set_config('app.document_posting', 'on', true);
    update public.purchase_invoices
      set paid_amount = v_paid,
          balance_due = total - v_paid,
          status = case when v_paid >= total then 'paid' else 'partially_paid' end
      where id = p_purchase_invoice_id;
    perform set_config('app.document_posting', '', true);
  end if;

  perform app.record_tenant_audit(
    p_tenant_id, 'supplier_payment.recorded', 'payment', v_payment_id::text, null,
    jsonb_build_object('payment_no', v_payment_no, 'amount', v_amount, 'supplier_id', p_supplier_id,
                       'purchase_invoice_id', p_purchase_invoice_id, 'journal_entry_id', v_je)
  );

  return v_payment_id;
exception
  when others then
    perform set_config('app.document_posting', '', true);
    raise;
end;
$$;

create or replace function public.record_supplier_payment(
  p_tenant_id uuid,
  p_supplier_id uuid,
  p_amount numeric,
  p_account_id uuid,
  p_payment_date date default current_date,
  p_purchase_invoice_id uuid default null,
  p_method text default 'cash',
  p_reference text default null,
  p_notes text default null,
  p_idempotency_key text default null,
  p_payment_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform app.require_permission(p_tenant_id, 'payments.manage');
  return app.record_supplier_payment_internal(
    p_tenant_id, p_supplier_id, p_amount, p_account_id, p_payment_date, p_purchase_invoice_id,
    p_method, p_reference, p_notes, p_idempotency_key, p_payment_id, auth.uid()
  );
end;
$$;

-- ===========================================================================
-- PURCHASE INVOICE CONFIRMATION
-- ===========================================================================
create or replace function app.confirm_purchase_invoice_internal(
  p_invoice_id uuid,
  p_performed_by uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_inv public.purchase_invoices;
  v_item record;
  v_prod public.products;
  v_performed_by uuid := coalesce(p_performed_by, auth.uid());
  v_subtotal numeric(19, 4) := 0;
  v_discount numeric(19, 4) := 0;
  v_tax numeric(19, 4) := 0;
  v_total numeric(19, 4) := 0;
  v_inventory_total numeric(19, 4) := 0;
  v_expense_total numeric(19, 4) := 0;
  v_net numeric(19, 4);
  v_tax_amount numeric(19, 4);
  v_line_total numeric(19, 4);
  v_unit_cost numeric(19, 4);
  v_wh uuid;
  v_item_wh uuid;
  v_old_stock numeric(19, 4);
  v_new_avg numeric(19, 4);
  v_lines jsonb;
  v_je uuid;
  v_ap uuid;
  v_inventory uuid;
  v_input_vat uuid;
  v_expense uuid;
begin
  select * into v_inv from public.purchase_invoices where id = p_invoice_id for update;
  if not found then
    raise exception 'purchase invoice not found' using errcode = 'P0002';
  end if;
  if v_inv.status = 'void' then
    raise exception 'void purchase invoices cannot be confirmed' using errcode = '55000';
  end if;
  if v_inv.status <> 'draft' then
    return v_inv.id;
  end if;

  select coalesce(
    v_inv.warehouse_id,
    (select w.id from public.warehouses w where w.tenant_id = v_inv.tenant_id and w.is_default limit 1),
    (select w.id from public.warehouses w where w.tenant_id = v_inv.tenant_id and w.is_active order by w.created_at limit 1)
  ) into v_wh;

  v_ap := app.system_account_id(v_inv.tenant_id, 'accounts_payable');
  v_inventory := app.system_account_id(v_inv.tenant_id, 'inventory');
  v_input_vat := app.system_account_id(v_inv.tenant_id, 'tax_receivable');
  v_expense := app.system_account_id(v_inv.tenant_id, 'expense_general');

  for v_item in
    select i.* from public.purchase_invoice_items i
    where i.invoice_id = p_invoice_id order by i.line_no, i.id
  loop
    v_net := round(v_item.quantity * v_item.unit_price - v_item.discount_amount, 4);
    v_tax_amount := round(v_net * v_item.tax_rate / 100, 4);
    v_line_total := v_net + v_tax_amount;

    v_subtotal := v_subtotal + round(v_item.quantity * v_item.unit_price, 4);
    v_discount := v_discount + v_item.discount_amount;
    v_tax := v_tax + v_tax_amount;
    v_total := v_total + v_line_total;

    v_item_wh := null;
    if v_item.product_id is not null then
      select * into v_prod from public.products where id = v_item.product_id for update;
      if v_prod.track_inventory then
        -- Purchase invoice items are received in the invoice header's warehouse.
        v_item_wh := v_wh;
        if v_item_wh is null then
          raise exception 'no warehouse configured for product %', v_prod.name using errcode = 'P0002';
        end if;
        v_unit_cost := round(v_net / v_item.quantity, 4);

        select coalesce(sum(m.quantity), 0) into v_old_stock
        from public.inventory_movements m
        where m.tenant_id = v_inv.tenant_id and m.product_id = v_item.product_id;

        insert into public.inventory_movements (
          tenant_id, warehouse_id, product_id, movement_type, quantity, unit_cost,
          movement_date, reference_type, reference_id, notes, idempotency_key, created_by
        ) values (
          v_inv.tenant_id, v_item_wh, v_item.product_id, 'purchase', v_item.quantity, v_unit_cost,
          v_inv.invoice_date, 'purchase_invoice', v_inv.id,
          'Purchase ' || v_inv.invoice_no,
          'purchase:' || v_inv.id::text || ':' || v_item.id::text, v_performed_by
        );

        -- Weighted average cost after the receipt.
        if v_old_stock <= 0 then
          v_new_avg := v_unit_cost;
        else
          v_new_avg := round((v_old_stock * v_prod.average_cost + v_net) / (v_old_stock + v_item.quantity), 4);
        end if;
        update public.products set average_cost = greatest(v_new_avg, 0) where id = v_item.product_id;

        v_inventory_total := v_inventory_total + v_net;
      else
        v_expense_total := v_expense_total + v_net;
      end if;
    else
      v_expense_total := v_expense_total + v_net;
    end if;

    update public.purchase_invoice_items
      set tax_amount = v_tax_amount, line_total = v_line_total
      where id = v_item.id;
  end loop;

  if v_total <= 0 then
    raise exception 'purchase invoice total must be greater than zero' using errcode = '23514';
  end if;

  v_lines := jsonb_build_array(
    jsonb_build_object('account_id', v_ap, 'debit', 0, 'credit', v_total, 'description', 'Accounts payable',
                       'party_type', 'supplier', 'party_id', v_inv.supplier_id)
  );
  if v_inventory_total > 0 then
    v_lines := v_lines || jsonb_build_array(
      jsonb_build_object('account_id', v_inventory, 'debit', v_inventory_total, 'credit', 0, 'description', 'Inventory purchased')
    );
  end if;
  if v_expense_total > 0 then
    v_lines := v_lines || jsonb_build_array(
      jsonb_build_object('account_id', v_expense, 'debit', v_expense_total, 'credit', 0, 'description', 'Purchases expensed')
    );
  end if;
  if v_tax > 0 then
    v_lines := v_lines || jsonb_build_array(
      jsonb_build_object('account_id', v_input_vat, 'debit', v_tax, 'credit', 0, 'description', 'Input VAT receivable')
    );
  end if;

  v_je := app.post_journal_entry_internal(
    v_inv.tenant_id, v_inv.invoice_date, 'Purchase invoice ' || v_inv.invoice_no, v_lines,
    'purchase_invoice', v_inv.id, 'purchase_invoice:' || v_inv.id::text || ':journal', v_inv.invoice_no,
    null, v_performed_by
  );

  perform set_config('app.document_posting', 'on', true);
  update public.purchase_invoices
    set subtotal = v_subtotal,
        discount_total = v_discount,
        tax_total = v_tax,
        total = v_total,
        balance_due = v_total - paid_amount,
        currency = coalesce(v_inv.currency, (select t.base_currency from public.tenants t where t.id = v_inv.tenant_id)),
        status = 'confirmed',
        journal_entry_id = v_je,
        confirmed_at = now()
    where id = p_invoice_id;
  perform set_config('app.document_posting', '', true);

  perform app.record_tenant_audit(
    v_inv.tenant_id, 'purchase_invoice.confirmed', 'purchase_invoice', p_invoice_id::text,
    jsonb_build_object('status', 'draft'),
    jsonb_build_object('status', 'confirmed', 'total', v_total, 'journal_entry_id', v_je)
  );

  return p_invoice_id;
exception
  when others then
    perform set_config('app.document_posting', '', true);
    raise;
end;
$$;

create or replace function public.confirm_purchase_invoice(p_invoice_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant_id uuid;
begin
  select tenant_id into v_tenant_id from public.purchase_invoices where id = p_invoice_id;
  if not found then
    raise exception 'purchase invoice not found' using errcode = 'P0002';
  end if;
  perform app.require_permission(v_tenant_id, 'purchases.confirm');
  return app.confirm_purchase_invoice_internal(p_invoice_id, auth.uid());
end;
$$;

-- ===========================================================================
-- SALES RETURN CONFIRMATION (credit note)
-- ===========================================================================
create or replace function app.confirm_sales_return_internal(
  p_return_id uuid,
  p_performed_by uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ret public.sales_returns;
  v_inv public.sales_invoices;
  v_item record;
  v_prod public.products;
  v_performed_by uuid := coalesce(p_performed_by, auth.uid());
  v_subtotal numeric(19, 4) := 0;
  v_tax numeric(19, 4) := 0;
  v_total numeric(19, 4) := 0;
  v_cost_total numeric(19, 4) := 0;
  v_net numeric(19, 4);
  v_tax_amount numeric(19, 4);
  v_line_total numeric(19, 4);
  v_unit_cost numeric(19, 4);
  v_wh uuid;
  v_item_wh uuid;
  v_original_item public.sales_invoice_items;
  v_lines jsonb;
  v_cogs_lines jsonb;
  v_je uuid;
  v_cogs_je uuid;
  v_sales_returns uuid;
  v_vat uuid;
  v_ar uuid;
  v_cogs uuid;
  v_inventory uuid;
  v_reduction numeric(19, 4);
  v_new_total numeric(19, 4);
  v_new_balance numeric(19, 4);
  v_new_status text;
begin
  select * into v_ret from public.sales_returns where id = p_return_id for update;
  if not found then
    raise exception 'sales return not found' using errcode = 'P0002';
  end if;
  if v_ret.status = 'void' then
    raise exception 'void sales returns cannot be confirmed' using errcode = '55000';
  end if;
  if v_ret.status <> 'draft' then
    return v_ret.id;
  end if;

  select * into v_inv from public.sales_invoices where id = v_ret.invoice_id for update;

  select coalesce(
    v_ret.warehouse_id, v_inv.warehouse_id,
    (select w.id from public.warehouses w where w.tenant_id = v_ret.tenant_id and w.is_default limit 1),
    (select w.id from public.warehouses w where w.tenant_id = v_ret.tenant_id and w.is_active order by w.created_at limit 1)
  ) into v_wh;

  v_sales_returns := app.system_account_id(v_ret.tenant_id, 'sales_returns');
  v_vat := app.system_account_id(v_ret.tenant_id, 'tax_payable');
  v_ar := app.system_account_id(v_ret.tenant_id, 'accounts_receivable');
  v_cogs := app.system_account_id(v_ret.tenant_id, 'cost_of_goods_sold');
  v_inventory := app.system_account_id(v_ret.tenant_id, 'inventory');

  for v_item in
    select i.* from public.sales_return_items i
    where i.return_id = p_return_id order by i.line_no, i.id
  loop
    v_net := round(v_item.quantity * v_item.unit_price, 4);
    v_tax_amount := round(v_net * v_item.tax_rate / 100, 4);
    v_line_total := v_net + v_tax_amount;

    v_subtotal := v_subtotal + v_net;
    v_tax := v_tax + v_tax_amount;
    v_total := v_total + v_line_total;

    v_unit_cost := 0;
    v_item_wh := null;
    if v_item.product_id is not null then
      select * into v_prod from public.products where id = v_item.product_id;
      if v_prod.track_inventory then
        v_item_wh := v_wh;
        if v_item_wh is null then
          raise exception 'no warehouse configured for returned product %', v_prod.name using errcode = 'P0002';
        end if;
        v_unit_cost := v_prod.average_cost;
        if v_item.invoice_item_id is not null then
          select * into v_original_item from public.sales_invoice_items where id = v_item.invoice_item_id;
          if found and v_original_item.unit_cost > 0 then
            v_unit_cost := v_original_item.unit_cost;
          end if;
        end if;

        insert into public.inventory_movements (
          tenant_id, warehouse_id, product_id, movement_type, quantity, unit_cost,
          movement_date, reference_type, reference_id, notes, idempotency_key, created_by
        ) values (
          v_ret.tenant_id, v_item_wh, v_item.product_id, 'sale_return', v_item.quantity, v_unit_cost,
          v_ret.return_date, 'sales_return', v_ret.id,
          'Sales return ' || v_ret.return_no,
          'sales_return:' || v_ret.id::text || ':' || v_item.id::text, v_performed_by
        );
        v_cost_total := v_cost_total + round(v_item.quantity * v_unit_cost, 4);
      end if;
    end if;

    update public.sales_return_items
      set tax_amount = v_tax_amount, line_total = v_line_total, unit_cost = v_unit_cost
      where id = v_item.id;
  end loop;

  if v_total <= 0 then
    raise exception 'sales return total must be greater than zero' using errcode = '23514';
  end if;

  v_lines := jsonb_build_array(
    jsonb_build_object('account_id', v_sales_returns, 'debit', v_subtotal, 'credit', 0, 'description', 'Sales returns'),
    jsonb_build_object('account_id', v_ar, 'debit', 0, 'credit', v_total, 'description', 'Receivable credited',
                       'party_type', case when v_inv.customer_id is not null then 'customer' end,
                       'party_id', v_inv.customer_id)
  );
  if v_tax > 0 then
    v_lines := v_lines || jsonb_build_array(
      jsonb_build_object('account_id', v_vat, 'debit', v_tax, 'credit', 0, 'description', 'VAT payable reversed')
    );
  end if;

  v_je := app.post_journal_entry_internal(
    v_ret.tenant_id, v_ret.return_date, 'Sales return ' || v_ret.return_no || ' against ' || v_inv.invoice_no,
    v_lines, 'sales_return', v_ret.id, 'sales_return:' || v_ret.id::text || ':revenue', v_ret.return_no,
    null, v_performed_by
  );

  v_cogs_je := null;
  if v_cost_total > 0 then
    v_cogs_lines := jsonb_build_array(
      jsonb_build_object('account_id', v_inventory, 'debit', v_cost_total, 'credit', 0, 'description', 'Inventory returned'),
      jsonb_build_object('account_id', v_cogs, 'debit', 0, 'credit', v_cost_total, 'description', 'Cost of sales reversed')
    );
    v_cogs_je := app.post_journal_entry_internal(
      v_ret.tenant_id, v_ret.return_date, 'Inventory returned on ' || v_ret.return_no, v_cogs_lines,
      'sales_return_cogs', v_ret.id, 'sales_return:' || v_ret.id::text || ':cogs', v_ret.return_no,
      null, v_performed_by
    );
  end if;

  -- Apply the credit to the outstanding balance of the original invoice.
  v_reduction := least(v_inv.balance_due, v_total);
  v_new_total := v_inv.total - v_reduction;
  v_new_balance := v_inv.balance_due - v_reduction;
  v_new_status := case
    when v_new_balance = 0 then 'paid'
    when v_inv.paid_amount > 0 then 'partially_paid'
    else 'confirmed'
  end;

  perform set_config('app.document_posting', 'on', true);
  update public.sales_invoices
    set total = v_new_total, balance_due = v_new_balance, status = v_new_status
    where id = v_inv.id;
  update public.sales_returns
    set subtotal = v_subtotal, tax_total = v_tax, total = v_total, cost_total = v_cost_total,
        customer_id = coalesce(v_ret.customer_id, v_inv.customer_id),
        warehouse_id = v_wh,
        status = 'confirmed', journal_entry_id = v_je, cogs_entry_id = v_cogs_je, confirmed_at = now()
    where id = p_return_id;
  perform set_config('app.document_posting', '', true);

  perform app.record_tenant_audit(
    v_ret.tenant_id, 'sales_return.confirmed', 'sales_return', p_return_id::text,
    jsonb_build_object('status', 'draft'),
    jsonb_build_object('status', 'confirmed', 'total', v_total, 'journal_entry_id', v_je)
  );

  return p_return_id;
exception
  when others then
    perform set_config('app.document_posting', '', true);
    raise;
end;
$$;

create or replace function public.confirm_sales_return(p_return_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant_id uuid;
begin
  select tenant_id into v_tenant_id from public.sales_returns where id = p_return_id;
  if not found then
    raise exception 'sales return not found' using errcode = 'P0002';
  end if;
  perform app.require_permission(v_tenant_id, 'sales.return');
  return app.confirm_sales_return_internal(p_return_id, auth.uid());
end;
$$;
