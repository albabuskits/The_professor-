-- The Professor — 0021: accounting corrections from the book-of-accounts audit
--
-- 1. Input VAT recoverable is an asset (1210, under Assets), not a liability.
-- 2. Discounts allowed are a contra-revenue account (4400, under Revenue), not an
--    operating expense, so net revenue is presented net of sales discounts.
-- 3. Inventory overages/shortages post to a dedicated Inventory Adjustments
--    expense account (6600) instead of general administrative expense.
-- 4. Sales returns always reduce the invoice total in full. Any credit in excess
--    of the unpaid balance becomes a customer credit (A/R credit balance) and
--    reduces the amount applied to the invoice; it never leaves a partially paid
--    invoice total unadjusted or drives balance_due negative.
-- 5. Bank reconciliations cannot be completed while a difference remains between
--    the statement balance and the general ledger book balance.
-- 6. The dashboard sales chart reports sales returns by period instead of zero.

-- ---------------------------------------------------------------------------
-- Chart of accounts corrections for existing businesses
-- ---------------------------------------------------------------------------
update public.chart_of_accounts c
set account_type = 'asset',
    subtype = 'tax_receivable',
    parent_id = (
      select p.id from public.chart_of_accounts p
      where p.tenant_id = c.tenant_id and p.code = '1000'
    )
where c.system_key = 'tax_receivable' and c.is_system;

update public.chart_of_accounts c
set code = '1210'
where c.system_key = 'tax_receivable' and c.is_system and c.code = '2210'
  and not exists (
    select 1 from public.chart_of_accounts x
    where x.tenant_id = c.tenant_id and x.code = '1210' and x.id <> c.id
  );

update public.chart_of_accounts c
set account_type = 'revenue',
    subtype = 'contra_revenue',
    parent_id = (
      select p.id from public.chart_of_accounts p
      where p.tenant_id = c.tenant_id and p.code = '4000'
    )
where c.system_key = 'discounts_allowed' and c.is_system;

update public.chart_of_accounts c
set code = '4400'
where c.system_key = 'discounts_allowed' and c.is_system and c.code = '6500'
  and not exists (
    select 1 from public.chart_of_accounts x
    where x.tenant_id = c.tenant_id and x.code = '4400' and x.id <> c.id
  );

insert into public.chart_of_accounts (
  tenant_id, code, name, name_ar, account_type, subtype, system_key,
  parent_id, is_group, is_system, is_active
)
select
  t.id, '6600', 'Inventory Adjustments', 'تسويات المخزون', 'expense',
  'operating_expense', 'inventory_adjustment',
  (select p.id from public.chart_of_accounts p where p.tenant_id = t.id and p.code = '6000'),
  false, true, true
from public.tenants t
where not exists (
  select 1 from public.chart_of_accounts c
  where c.tenant_id = t.id and c.system_key = 'inventory_adjustment'
)
and not exists (
  select 1 from public.chart_of_accounts c
  where c.tenant_id = t.id and c.code = '6600'
)
on conflict (tenant_id, code) do nothing;

-- ---------------------------------------------------------------------------
-- Expense vouchers may debit expense accounts or contra-revenue accounts
-- (e.g. discounts allowed); regular revenue accounts are not expense targets.
-- ---------------------------------------------------------------------------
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
  if v_exp.account_type <> 'expense'
     and not (v_exp.account_type = 'revenue' and v_exp.subtype = 'contra_revenue') then
    raise exception 'expense account must be an expense or contra-revenue account' using errcode = '23514';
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

-- ---------------------------------------------------------------------------
-- Updated default chart of accounts for new businesses
-- ---------------------------------------------------------------------------
create or replace function app.seed_chart_of_accounts(p_tenant_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.chart_of_accounts (tenant_id, code, name, name_ar, account_type, subtype, system_key, is_group, is_system)
  values
    -- Assets
    (p_tenant_id, '1000', 'Assets', 'الأصول', 'asset', 'group', null, true, true),
    (p_tenant_id, '1100', 'Cash on Hand', 'الصندوق', 'asset', 'cash', 'cash', false, true),
    (p_tenant_id, '1110', 'Bank Accounts', 'الحسابات البنكية', 'asset', 'bank', 'bank', false, true),
    (p_tenant_id, '1200', 'Accounts Receivable', 'العملاء (الذمم المدينة)', 'asset', 'accounts_receivable', 'accounts_receivable', false, true),
    (p_tenant_id, '1210', 'Input VAT Receivable', 'ضريبة المدخلات', 'asset', 'tax_receivable', 'tax_receivable', false, true),
    (p_tenant_id, '1300', 'Inventory', 'المخزون', 'asset', 'inventory', 'inventory', false, true),
    (p_tenant_id, '1400', 'Prepaid Expenses', 'مصروفات مقدمة', 'asset', 'prepaid', null, false, true),
    -- Liabilities
    (p_tenant_id, '2000', 'Liabilities', 'الالتزامات', 'liability', 'group', null, true, true),
    (p_tenant_id, '2100', 'Accounts Payable', 'الموردون (الذمم الدائنة)', 'liability', 'accounts_payable', 'accounts_payable', false, true),
    (p_tenant_id, '2200', 'VAT Payable', 'ضريبة القيمة المضافة المستحقة', 'liability', 'tax_payable', 'tax_payable', false, true),
    -- Equity
    (p_tenant_id, '3000', 'Equity', 'حقوق الملكية', 'equity', 'group', null, true, true),
    (p_tenant_id, '3100', 'Owner''s Capital', 'رأس مال المالك', 'equity', 'capital', 'owner_capital', false, true),
    (p_tenant_id, '3200', 'Retained Earnings', 'الأرباح المحتجزة', 'equity', 'retained_earnings', 'retained_earnings', false, true),
    (p_tenant_id, '3300', 'Opening Balance Equity', 'رصيد الافتتاح', 'equity', 'opening_balance_equity', 'opening_balance_equity', false, true),
    -- Revenue (sales returns and discounts allowed are contra-revenue)
    (p_tenant_id, '4000', 'Revenue', 'الإيرادات', 'revenue', 'group', null, true, true),
    (p_tenant_id, '4100', 'Sales Revenue', 'إيرادات المبيعات', 'revenue', 'sales', 'sales', false, true),
    (p_tenant_id, '4200', 'Other Income', 'إيرادات أخرى', 'revenue', 'other_income', 'other_income', false, true),
    (p_tenant_id, '4300', 'Sales Returns and Allowances', 'مردودات ومسموحات المبيعات', 'revenue', 'contra_revenue', 'sales_returns', false, true),
    (p_tenant_id, '4400', 'Discounts Allowed', 'الخصومات المسموح بها', 'revenue', 'contra_revenue', 'discounts_allowed', false, true),
    -- Cost of sales
    (p_tenant_id, '5000', 'Cost of Goods Sold', 'تكلفة المبيعات', 'expense', 'cost_of_goods_sold', 'cost_of_goods_sold', false, true),
    -- Operating expenses
    (p_tenant_id, '6000', 'Expenses', 'المصروفات', 'expense', 'group', null, true, true),
    (p_tenant_id, '6100', 'Rent Expense', 'مصروف الإيجار', 'expense', 'operating_expense', 'expense_rent', false, true),
    (p_tenant_id, '6200', 'Salaries and Wages', 'الرواتب والأجور', 'expense', 'operating_expense', 'expense_salaries', false, true),
    (p_tenant_id, '6300', 'Utilities', 'المرافق والخدمات', 'expense', 'operating_expense', 'expense_utilities', false, true),
    (p_tenant_id, '6400', 'General and Administrative Expenses', 'مصروفات إدارية وعمومية', 'expense', 'operating_expense', 'expense_general', false, true),
    (p_tenant_id, '6600', 'Inventory Adjustments', 'تسويات المخزون', 'expense', 'operating_expense', 'inventory_adjustment', false, true)
  on conflict (tenant_id, code) do nothing;

  update public.chart_of_accounts c
  set parent_id = p.id
  from public.chart_of_accounts p
  where c.tenant_id = p_tenant_id and p.tenant_id = p_tenant_id
    and (
      (c.code in ('1100', '1110', '1200', '1210', '1300', '1400') and p.code = '1000') or
      (c.code in ('2100', '2200') and p.code = '2000') or
      (c.code in ('3100', '3200', '3300') and p.code = '3000') or
      (c.code in ('4100', '4200', '4300', '4400') and p.code = '4000') or
      (c.code in ('6100', '6200', '6300', '6400', '6600') and p.code = '6000')
    )
    and c.parent_id is null;
end;
$$;

-- ---------------------------------------------------------------------------
-- Sales return confirmation: full credit note, no negative balances
-- ---------------------------------------------------------------------------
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
  v_prev_returned numeric(19, 4);
  v_lines jsonb;
  v_cogs_lines jsonb;
  v_je uuid;
  v_cogs_je uuid;
  v_sales_returns uuid;
  v_vat uuid;
  v_ar uuid;
  v_cogs uuid;
  v_inventory uuid;
  v_new_total numeric(19, 4);
  v_new_paid numeric(19, 4);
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
  if v_inv.status not in ('confirmed', 'partially_paid', 'paid') then
    raise exception 'sales returns require a confirmed invoice' using errcode = '55000';
  end if;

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
    -- A linked return line may not exceed the quantity originally invoiced on
    -- that line (net of previous confirmed returns).
    if v_item.invoice_item_id is not null then
      select * into v_original_item from public.sales_invoice_items
      where id = v_item.invoice_item_id
        and invoice_id = v_ret.invoice_id
        and tenant_id = v_ret.tenant_id;
      if not found then
        raise exception 'return line references an item that is not on the original invoice' using errcode = '23514';
      end if;
      if v_item.product_id is distinct from v_original_item.product_id
         or v_item.unit_price <> v_original_item.unit_price
         or v_item.tax_rate <> v_original_item.tax_rate then
        raise exception 'linked return line must match the invoiced product, unit price and tax rate' using errcode = '23514';
      end if;
      select coalesce(sum(ri.quantity), 0) into v_prev_returned
      from public.sales_return_items ri
      join public.sales_returns r on r.id = ri.return_id
      where r.invoice_id = v_ret.invoice_id
        and r.tenant_id = v_ret.tenant_id
        and r.status = 'confirmed'
        and ri.invoice_item_id = v_original_item.id;
      if v_prev_returned + v_item.quantity > v_original_item.quantity then
        raise exception 'returned quantity exceeds the invoiced quantity for %', v_original_item.description
          using errcode = '23514';
      end if;
    end if;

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

  -- The credit note may not exceed the value still carried on the invoice
  -- (original total less previous confirmed returns).
  if v_total > v_inv.total then
    raise exception 'sales return total % exceeds the remaining value % of invoice %',
      v_total, v_inv.total, v_inv.invoice_no using errcode = '23514';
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

  -- Reduce the invoice total in full. Credit exceeding the unpaid balance is a
  -- customer credit (carried as an A/R credit balance); the invoice's paid
  -- amount is capped at the new total so balance_due never goes negative.
  v_new_total := v_inv.total - v_total;
  v_new_paid := least(v_inv.paid_amount, v_new_total);
  v_new_balance := v_new_total - v_new_paid;
  v_new_status := case
    when v_new_balance = 0 then 'paid'
    when v_new_paid > 0 then 'partially_paid'
    else 'confirmed'
  end;

  perform set_config('app.document_posting', 'on', true);
  update public.sales_invoices
    set total = v_new_total, paid_amount = v_new_paid, balance_due = v_new_balance, status = v_new_status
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
    jsonb_build_object('status', 'confirmed', 'total', v_total, 'journal_entry_id', v_je,
                       'customer_credit', greatest(v_total - (v_inv.balance_due), 0))
  );

  return p_return_id;
exception
  when others then
    perform set_config('app.document_posting', '', true);
    raise;
end;
$$;

-- ---------------------------------------------------------------------------
-- Inventory adjustments post to the dedicated adjustment account
-- ---------------------------------------------------------------------------
create or replace function app.post_inventory_value_entry(
  p_tenant_id uuid,
  p_entry_date date,
  p_reference_type text,
  p_reference_id uuid,
  p_idempotency_key text,
  p_reference text,
  p_description text,
  p_quantity numeric,
  p_unit_cost numeric,
  p_performed_by uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_value numeric(19, 4);
  v_inventory uuid;
  v_adjustment uuid;
  v_lines jsonb;
begin
  v_value := round(abs(p_quantity) * coalesce(p_unit_cost, 0), 4);
  if v_value <= 0 then
    return null;
  end if;

  v_inventory := app.system_account_id(p_tenant_id, 'inventory');
  v_adjustment := app.system_account_id(p_tenant_id, 'inventory_adjustment');

  if p_quantity > 0 then
    v_lines := jsonb_build_array(
      jsonb_build_object('account_id', v_inventory, 'debit', v_value, 'credit', 0, 'description', p_description),
      jsonb_build_object('account_id', v_adjustment, 'debit', 0, 'credit', v_value, 'description', p_description)
    );
  else
    v_lines := jsonb_build_array(
      jsonb_build_object('account_id', v_adjustment, 'debit', v_value, 'credit', 0, 'description', p_description),
      jsonb_build_object('account_id', v_inventory, 'debit', 0, 'credit', v_value, 'description', p_description)
    );
  end if;

  return app.post_journal_entry_internal(
    p_tenant_id, p_entry_date, p_description, v_lines, p_reference_type, p_reference_id,
    p_idempotency_key, p_reference, null, p_performed_by
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Bank reconciliation completion requires a zero difference
-- ---------------------------------------------------------------------------
create or replace function public.reconcile_bank_account(
  p_bank_account_id uuid,
  p_statement_date date,
  p_statement_balance numeric,
  p_notes text default null,
  p_complete boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_bank public.bank_accounts;
  v_book numeric(19, 4);
  v_difference numeric(19, 4);
  v_id uuid;
begin
  select * into v_bank from public.bank_accounts where id = p_bank_account_id;
  if not found then
    raise exception 'bank account not found' using errcode = 'P0002';
  end if;
  perform app.require_permission(v_bank.tenant_id, 'payments.manage');
  if p_statement_balance is null or p_statement_balance <> round(p_statement_balance, 4) then
    raise exception 'statement balance must be a valid amount with at most 4 decimal places' using errcode = '22023';
  end if;

  v_book := app.account_balance(v_bank.tenant_id, v_bank.account_id, p_statement_date);
  v_difference := round(p_statement_balance - v_book, 4);

  if coalesce(p_complete, false) and v_difference <> 0 then
    raise exception 'bank reconciliation cannot be completed with an unreconciled difference of %',
      v_difference using errcode = '23514';
  end if;

  insert into public.bank_reconciliations (
    tenant_id, bank_account_id, statement_date, statement_balance, book_balance, difference,
    status, notes, created_by, completed_at
  ) values (
    v_bank.tenant_id, p_bank_account_id, p_statement_date, p_statement_balance, v_book,
    v_difference,
    case when p_complete then 'completed' else 'in_progress' end,
    p_notes, auth.uid(), case when p_complete then now() end
  )
  on conflict (tenant_id, bank_account_id, statement_date) do update
    set statement_balance = excluded.statement_balance,
        book_balance = excluded.book_balance,
        difference = excluded.difference,
        status = excluded.status,
        notes = coalesce(excluded.notes, public.bank_reconciliations.notes),
        completed_at = excluded.completed_at
  returning id into v_id;

  perform app.record_tenant_audit(
    v_bank.tenant_id, 'bank_account.reconciled', 'bank_reconciliation', v_id::text, null,
    jsonb_build_object('bank_account_id', p_bank_account_id, 'statement_date', p_statement_date,
                       'statement_balance', p_statement_balance, 'book_balance', v_book,
                       'difference', v_difference, 'completed', coalesce(p_complete, false))
  );
  return v_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- Dashboard sales chart includes confirmed sales returns by period
-- ---------------------------------------------------------------------------
create or replace function app.dashboard_json(p_tenant_id uuid, p_from date, p_to date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_pnl jsonb;
  v_bs jsonb;
  v_gross_sales numeric(19, 4);
  v_returns numeric(19, 4);
  v_purchases numeric(19, 4);
  v_expenses numeric(19, 4);
  v_ar numeric(19, 4);
  v_ap numeric(19, 4);
  v_inventory numeric(19, 4);
  v_sales_chart jsonb;
  v_expense_chart jsonb;
  v_recent jsonb;
begin
  v_pnl := app.pnl_json(p_tenant_id, p_from, p_to);
  v_bs := app.balance_sheet_json(p_tenant_id, p_to);

  select coalesce(sum(total), 0)::numeric(19, 4) into v_gross_sales
  from public.sales_invoices
  where tenant_id = p_tenant_id and status in ('confirmed', 'partially_paid', 'paid')
    and invoice_date between p_from and p_to;
  select coalesce(sum(total), 0)::numeric(19, 4) into v_returns
  from public.sales_returns
  where tenant_id = p_tenant_id and status = 'confirmed' and return_date between p_from and p_to;
  select coalesce(sum(total), 0)::numeric(19, 4) into v_purchases
  from public.purchase_invoices
  where tenant_id = p_tenant_id and status in ('confirmed', 'partially_paid', 'paid')
    and invoice_date between p_from and p_to;
  select coalesce(sum(total), 0)::numeric(19, 4) into v_expenses
  from public.expenses where tenant_id = p_tenant_id and status = 'confirmed' and expense_date between p_from and p_to;
  select coalesce(sum(balance_due), 0)::numeric(19, 4) into v_ar
  from public.sales_invoices where tenant_id = p_tenant_id and status in ('confirmed', 'partially_paid');
  select coalesce(sum(balance_due), 0)::numeric(19, 4) into v_ap
  from public.purchase_invoices where tenant_id = p_tenant_id and status in ('confirmed', 'partially_paid');

  select coalesce(sum(s.quantity * greatest(p.average_cost, 0)), 0)::numeric(19, 4) into v_inventory
  from (
    select m.product_id, sum(m.quantity) as quantity from public.inventory_movements m
    where m.tenant_id = p_tenant_id group by m.product_id
  ) s join public.products p on p.id = s.product_id and p.track_inventory;

  select coalesce(jsonb_agg(jsonb_build_object('period', period, 'sales', sales, 'returns', returns) order by period), '[]'::jsonb)
  into v_sales_chart
  from (
    select period, sum(sales)::numeric(19, 4) as sales, sum(returns)::numeric(19, 4) as returns
    from (
      select to_char(invoice_date, 'YYYY-MM') as period, total as sales, 0::numeric as returns
      from public.sales_invoices
      where tenant_id = p_tenant_id and status in ('confirmed', 'partially_paid', 'paid')
        and invoice_date between p_from and p_to
      union all
      select to_char(return_date, 'YYYY-MM') as period, 0::numeric as sales, total as returns
      from public.sales_returns
      where tenant_id = p_tenant_id and status = 'confirmed'
        and return_date between p_from and p_to
    ) u
    group by period
  ) s;

  select coalesce(jsonb_agg(jsonb_build_object('period', period, 'expenses', expenses) order by period), '[]'::jsonb)
  into v_expense_chart
  from (
    select to_char(expense_date, 'YYYY-MM') as period, sum(total) as expenses
    from public.expenses where tenant_id = p_tenant_id and status = 'confirmed'
      and expense_date between p_from and p_to group by 1
  ) e;

  select coalesce(jsonb_agg(row_to_json(x) order by x.created_at desc), '[]'::jsonb) into v_recent
  from (
    select e.id, e.entry_no, e.entry_date, e.description, e.source_type, e.total_debit, e.created_at
    from public.journal_entries e
    where e.tenant_id = p_tenant_id and e.status in ('posted', 'reversed')
    order by e.created_at desc limit 10
  ) x;

  return jsonb_build_object(
    'from', p_from, 'to', p_to,
    -- Invoice totals already reflect confirmed sales returns applied as credits.
    'total_sales', v_gross_sales,
    'gross_sales', v_gross_sales,
    'sales_returns', v_returns,
    'total_purchases', v_purchases,
    'total_expenses', v_expenses,
    'total_revenue', (v_pnl ->> 'total_revenue')::numeric,
    'net_profit', (v_pnl ->> 'net_profit')::numeric,
    'gross_profit', (v_pnl ->> 'gross_profit')::numeric,
    'outstanding_receivables', v_ar,
    'outstanding_payables', v_ap,
    'inventory_valuation', v_inventory,
    'total_assets', (v_bs ->> 'total_assets')::numeric,
    'total_liabilities', (v_bs ->> 'total_liabilities')::numeric,
    'total_equity', (v_bs ->> 'total_equity')::numeric,
    'cash_balance', coalesce((
      select sum(case when a.subtype = 'cash' then x.balance else 0 end)
      from jsonb_to_recordset(v_bs -> 'assets') as x(code text, subtype text, balance numeric)
      join public.chart_of_accounts a on a.tenant_id = p_tenant_id and a.code = x.code
    ), 0),
    'bank_balances', coalesce((
      select sum(case when a.subtype = 'bank' then x.balance else 0 end)
      from jsonb_to_recordset(v_bs -> 'assets') as x(code text, subtype text, balance numeric)
      join public.chart_of_accounts a on a.tenant_id = p_tenant_id and a.code = x.code
    ), 0),
    'sales_chart', v_sales_chart,
    'expense_chart', v_expense_chart,
    'recent_transactions', v_recent
  );
end;
$$;
