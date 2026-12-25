-- 03: end-to-end trading cycle — purchases, sales, returns, payments, expenses,
--     transfers, cash closing, reconciliation, stock transfers, adjustments, counts, reports
begin;

select tests.as_postgres();
select tests.create_user('owner@ops.test', 'Ops Owner') as u \gset
select tests.login(:'u', 'aal1', 'owner@ops.test');
select public.register_tenant('Operations Co', 'YE', 'YER', 'Asia/Aden') as reg \gset
select tests.as_postgres();
select (:'reg'::jsonb ->> 'tenant_id') as ta \gset
-- Move the test business onto the professional plan so multiple warehouses are allowed.
update public.licenses
   set plan_id = (select id from public.subscription_plans where code = 'professional'),
       max_warehouses = null, max_branches = null, max_users = null
 where tenant_id = :'ta';
select id as wh1 from public.warehouses where tenant_id = :'ta' and is_default \gset
select id as cash_acc from public.cash_accounts where tenant_id = :'ta' limit 1 \gset
select id as cash_gl from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'cash' \gset
select id as bank_gl from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'bank' \gset
select id as ar_gl from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'accounts_receivable' \gset
select id as ap_gl from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'accounts_payable' \gset
select id as inv_gl from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'inventory' \gset
select id as vat_gl from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'tax_payable' \gset
select id as input_vat_gl from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'tax_receivable' \gset
select id as sales_gl from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'sales' \gset
select id as returns_gl from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'sales_returns' \gset
select id as cogs_gl from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'cost_of_goods_sold' \gset
select id as disc_gl from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'discounts_allowed' \gset
select id as rent_gl from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'expense_rent' \gset
select id as gen_exp_gl from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'expense_general' \gset

-- ---------------------------------------------------------------------------
-- Master data created through RLS-protected direct writes
-- ---------------------------------------------------------------------------
select tests.login(:'u', 'aal1', 'owner@ops.test');
insert into public.suppliers (tenant_id, code, name) values (:'ta', '', 'Gulf Supplier') returning id as sup1 \gset
insert into public.customers (tenant_id, name, phone) values (:'ta', 'Retail Customer', '700000001') returning id as cus1 \gset
insert into public.warehouses (tenant_id, code, name) values (:'ta', 'WH2', 'Second Warehouse') returning id as wh2 \gset
insert into public.products (tenant_id, sku, name, name_ar, purchase_price, selling_price, tax_rate)
values (:'ta', 'SKU-TEA', 'Black Tea', 'شاي أسود', 60, 100, 5) returning id as p1 \gset
insert into public.bank_accounts (tenant_id, bank_name, account_name, account_id, currency)
values (:'ta', 'Yemen Bank', 'Operations Co', :'bank_gl', 'YER') returning id as bank_acc \gset
select tests.ok(:'p1' is not null, 'product created');

-- ---------------------------------------------------------------------------
-- Purchase cycle (VAT 5%)
-- ---------------------------------------------------------------------------
insert into public.purchase_invoices (tenant_id, warehouse_id, invoice_no, supplier_id, invoice_date)
values (:'ta', :'wh1', '', :'sup1', current_date) returning id as pur1 \gset
insert into public.purchase_invoice_items (tenant_id, invoice_id, line_no, product_id, description, quantity, unit_price, tax_rate)
values (:'ta', :'pur1', 1, :'p1', 'Black Tea', 20, 60, 5);
select public.confirm_purchase_invoice(:'pur1');
select tests.as_postgres();
select tests.eq((select status from public.purchase_invoices where id = :'pur1'), 'confirmed', 'purchase confirmed');
select tests.eq((select subtotal::text from public.purchase_invoices where id = :'pur1'), '1200.0000', 'purchase subtotal');
select tests.eq((select tax_total::text from public.purchase_invoices where id = :'pur1'), '60.0000', 'purchase tax');
select tests.eq((select total::text from public.purchase_invoices where id = :'pur1'), '1260.0000', 'purchase total');
select tests.eq((select balance_due::text from public.purchase_invoices where id = :'pur1'), '1260.0000', 'purchase balance due');
select tests.eq((select average_cost::text from public.products where id = :'p1'), '60.0000', 'average cost after first purchase');
select tests.eq((select quantity::text from public.inventory_movements where reference_id = :'pur1' and movement_type = 'purchase'), '20.0000', 'purchase movement recorded');
select tests.eq((select coalesce(sum(debit), 0)::text from public.journal_entry_lines where entry_id = (select journal_entry_id from public.purchase_invoices where id = :'pur1')), '1260.0000', 'purchase journal balanced');
select tests.eq((select count(*)::text from public.journal_entry_lines where entry_id = (select journal_entry_id from public.purchase_invoices where id = :'pur1')), '3', 'purchase journal has three lines');

select tests.login(:'u', 'aal1', 'owner@ops.test');
select public.record_supplier_payment(:'ta', :'sup1', 500, :'cash_gl', current_date, :'pur1', 'cash', 'SUP-PAY-1', null, 'pay-sup-1') as sp1 \gset
select tests.ok(:'sp1' is not null, 'supplier payment recorded');
select tests.as_postgres();
select tests.eq((select status from public.purchase_invoices where id = :'pur1'), 'partially_paid', 'purchase partially paid');
select tests.eq((select balance_due::text from public.purchase_invoices where id = :'pur1'), '760.0000', 'purchase balance after payment');
select tests.login(:'u', 'aal1', 'owner@ops.test');
select tests.throws(format('select public.record_supplier_payment(%L, %L, 100, %L, current_date, %L, ''cash'', null, null, ''pay-sup-1'')', :'ta', :'sup1', :'cash_gl', :'pur1'), '23505', 'supplier payment idempotency conflict');
select tests.throws(format('insert into public.payments (tenant_id, payment_no, payment_type, party_type, party_id, account_id, amount) values (%L, '''', ''payment'', ''supplier'', %L, %L, 10)', :'ta', :'sup1', :'cash_gl'), '42501', 'payments cannot be inserted directly by clients');

-- Payment idempotency: replaying an identical supplier payment returns the same id
select tests.eq((select public.record_supplier_payment(:'ta', :'sup1', 500, :'cash_gl', current_date, :'pur1', 'cash', 'SUP-PAY-1', null, 'pay-sup-1')::text), :'sp1', 'supplier payment idempotent replay');
select tests.eq((select paid_amount::text from public.purchase_invoices where id = :'pur1'), '500.0000', 'replay did not double-pay');

-- ---------------------------------------------------------------------------
-- Sales cycle: 10 units, price 100, discount 50, VAT 5%
-- ---------------------------------------------------------------------------
select tests.login(:'u', 'aal1', 'owner@ops.test');
insert into public.sales_invoices (tenant_id, warehouse_id, invoice_no, customer_id, invoice_date, due_date)
values (:'ta', :'wh1', '', :'cus1', current_date, current_date + 30) returning id as sale1 \gset
insert into public.sales_invoice_items (tenant_id, invoice_id, line_no, product_id, description, quantity, unit_price, discount_amount, tax_rate)
values (:'ta', :'sale1', 1, :'p1', 'Black Tea', 10, 100, 50, 5);
select tests.eq((select tax_amount::text from public.sales_invoice_items where invoice_id = :'sale1'), '47.5000', 'line tax computed by trigger');
select tests.eq((select line_total::text from public.sales_invoice_items where invoice_id = :'sale1'), '997.5000', 'line total computed by trigger');
select public.confirm_sales_invoice(:'sale1');
select tests.eq((select invoice_no from public.sales_invoices where id = :'sale1'), 'INV-00001', 'invoice number assigned');
update public.sales_invoices set notes = 'tampered' where id = :'sale1';
select tests.as_postgres();
select tests.eq((select notes from public.sales_invoices where id = :'sale1'), null, 'owner cannot update confirmed invoice (RLS)');
select tests.throws(format('update public.sales_invoices set notes = ''tampered'' where id = %L', :'sale1'), '55000', 'confirmed invoice protected by trigger');
select tests.throws(format('delete from public.sales_invoices where id = %L', :'sale1'), '55000', 'confirmed invoice cannot be deleted');
select tests.eq((select status from public.sales_invoices where id = :'sale1'), 'confirmed', 'sale confirmed');
select tests.eq((select subtotal::text from public.sales_invoices where id = :'sale1'), '1000.0000', 'sale subtotal');
select tests.eq((select discount_total::text from public.sales_invoices where id = :'sale1'), '50.0000', 'sale discount total');
select tests.eq((select tax_total::text from public.sales_invoices where id = :'sale1'), '47.5000', 'sale tax total');
select tests.eq((select total::text from public.sales_invoices where id = :'sale1'), '997.5000', 'sale total');
select tests.eq((select cost_total::text from public.sales_invoices where id = :'sale1'), '600.0000', 'sale cost total');
select tests.eq((select balance_due::text from public.sales_invoices where id = :'sale1'), '997.5000', 'sale balance due');
select tests.eq((select count(*)::text from public.journal_entries where tenant_id = :'ta' and source_id = :'sale1'), '2', 'revenue and COGS entries posted');
select tests.eq((select coalesce(sum(debit), 0)::text from public.journal_entry_lines where entry_id = (select journal_entry_id from public.sales_invoices where id = :'sale1')), '1047.5000', 'sale journal balanced');
select tests.eq((select quantity::text from public.inventory_movements where reference_id = :'sale1' and movement_type = 'sale'), '-10.0000', 'stock relieved');
select tests.eq((select tests.stock_on_hand(:'ta', :'p1', :'wh1')::text), '10.0000', 'stock on hand after sale');

-- First receipt 497.5 -> partially paid
select tests.login(:'u', 'aal1', 'owner@ops.test');
select public.record_customer_payment(:'ta', :'cus1', 497.5, :'cash_gl', current_date, :'sale1', 'cash', 'RCT-1', null, 'pay-cus-1') as cp1 \gset
select tests.as_postgres();
select tests.eq((select status from public.sales_invoices where id = :'sale1'), 'partially_paid', 'invoice partially paid');
select tests.eq((select balance_due::text from public.sales_invoices where id = :'sale1'), '500.0000', 'balance after first receipt');
select tests.login(:'u', 'aal1', 'owner@ops.test');
select tests.throws(format('select public.record_customer_payment(%L, %L, 600, %L, current_date, %L, ''cash'', null, null, null)', :'ta', :'cus1', :'cash_gl', :'sale1'), '23514', 'overpayment rejected');
select tests.throws(format('select public.record_customer_payment(%L, %L, 100, %L, current_date, %L, ''cash'', null, null, ''pay-cus-1'')', :'ta', :'cus1', :'cash_gl', :'sale1'), '23505', 'receipt idempotency conflict (different amount)');

-- ---------------------------------------------------------------------------
-- Sales return: 2 units (net 200 + VAT 10 = 210)
-- ---------------------------------------------------------------------------
select tests.login(:'u', 'aal1', 'owner@ops.test');
insert into public.sales_returns (tenant_id, return_no, invoice_id, customer_id, warehouse_id, return_date, reason)
values (:'ta', '', :'sale1', :'cus1', :'wh1', current_date, 'Damaged boxes') returning id as ret1 \gset
insert into public.sales_return_items (tenant_id, return_id, line_no, product_id, description, quantity, unit_price, tax_rate)
values (:'ta', :'ret1', 1, :'p1', 'Black Tea', 2, 100, 5);
select public.confirm_sales_return(:'ret1');
select tests.as_postgres();
select tests.eq((select status from public.sales_returns where id = :'ret1'), 'confirmed', 'return confirmed');
select tests.eq((select subtotal::text from public.sales_returns where id = :'ret1'), '200.0000', 'return net');
select tests.eq((select tax_total::text from public.sales_returns where id = :'ret1'), '10.0000', 'return VAT');
select tests.eq((select total::text from public.sales_returns where id = :'ret1'), '210.0000', 'return total');
select tests.eq((select cost_total::text from public.sales_returns where id = :'ret1'), '120.0000', 'return cost at original cost');
select tests.eq((select total::text from public.sales_invoices where id = :'sale1'), '787.5000', 'invoice total reduced by credit');
select tests.eq((select balance_due::text from public.sales_invoices where id = :'sale1'), '290.0000', 'invoice balance reduced by credit');
select tests.eq((select status from public.sales_invoices where id = :'sale1'), 'partially_paid', 'invoice stays partially paid');
select tests.eq((select quantity::text from public.inventory_movements where reference_id = :'ret1' and movement_type = 'sale_return'), '2.0000', 'returned stock received');
select tests.eq((select tests.stock_on_hand(:'ta', :'p1', :'wh1')::text), '12.0000', 'stock on hand after return');

-- Final receipt 290 -> paid
select tests.login(:'u', 'aal1', 'owner@ops.test');
select public.record_customer_payment(:'ta', :'cus1', 290, :'cash_gl', current_date, :'sale1', 'cash', 'RCT-2', null, 'pay-cus-2') as cp2 \gset
select tests.as_postgres();
select tests.eq((select status from public.sales_invoices where id = :'sale1'), 'paid', 'invoice fully paid');
select tests.eq((select paid_amount::text from public.sales_invoices where id = :'sale1'), '787.5000', 'paid amount matches credited total');
select tests.eq((select balance_due::text from public.sales_invoices where id = :'sale1'), '0.0000', 'no balance remaining');

-- ---------------------------------------------------------------------------
-- Second purchase: 10 units @ 90 -> moving average (12*60 + 900) / 22 = 73.6364
-- ---------------------------------------------------------------------------
select tests.login(:'u', 'aal1', 'owner@ops.test');
insert into public.purchase_invoices (tenant_id, warehouse_id, invoice_no, supplier_id, invoice_date)
values (:'ta', :'wh1', '', :'sup1', current_date) returning id as pur2 \gset
insert into public.purchase_invoice_items (tenant_id, invoice_id, line_no, product_id, description, quantity, unit_price, tax_rate)
values (:'ta', :'pur2', 1, :'p1', 'Black Tea', 10, 90, 0);
select public.confirm_purchase_invoice(:'pur2');
select tests.as_postgres();
select tests.eq((select average_cost::text from public.products where id = :'p1'), '73.6364', 'weighted average cost updated');
select tests.eq((select total::text from public.purchase_invoices where id = :'pur2'), '900.0000', 'second purchase total');
select tests.eq((select tests.stock_on_hand(:'ta', :'p1', :'wh1')::text), '22.0000', 'stock after second purchase');

-- ---------------------------------------------------------------------------
-- Expense voucher
-- ---------------------------------------------------------------------------
select tests.login(:'u', 'aal1', 'owner@ops.test');
insert into public.expenses (tenant_id, expense_no, expense_date, expense_account_id, payment_account_id, amount, tax_amount, total, description)
values (:'ta', '', current_date, :'rent_gl', :'cash_gl', 100, 15, 0, 'Office rent') returning id as exp1 \gset
select public.confirm_expense(:'exp1');
select tests.as_postgres();
select tests.eq((select status from public.expenses where id = :'exp1'), 'confirmed', 'expense confirmed');
select tests.eq((select total::text from public.expenses where id = :'exp1'), '115.0000', 'expense total computed');
select tests.eq((select expense_no from public.expenses where id = :'exp1'), 'EXP-00001', 'expense number assigned');
select tests.throws(format('update public.expenses set description = ''x'' where id = %L', :'exp1'), '55000', 'confirmed expense immutable');

-- ---------------------------------------------------------------------------
-- Cash transfer and daily cash closing
-- ---------------------------------------------------------------------------
select tests.login(:'u', 'aal1', 'owner@ops.test');
insert into public.account_transfers (tenant_id, transfer_no, from_account_id, to_account_id, amount, transfer_date, description)
values (:'ta', '', :'cash_gl', :'bank_gl', 50, current_date, 'Bank deposit') returning id as tr1 \gset
select public.confirm_account_transfer(:'tr1');
select tests.as_postgres();
select tests.eq((select status from public.account_transfers where id = :'tr1'), 'confirmed', 'transfer confirmed');
select tests.eq((select transfer_no from public.account_transfers where id = :'tr1'), 'AT-00001', 'transfer number assigned');

select tests.login(:'u', 'aal1', 'owner@ops.test');
select public.close_cash_account(:'cash_acc', current_date, 120, 'Nightly count') as close1 \gset
select tests.as_postgres();
select tests.eq((select expected_balance::text from public.cash_closings where id = :'close1'), '122.5000', 'expected cash balance');
select tests.eq((select counted_balance::text from public.cash_closings where id = :'close1'), '120.0000', 'counted cash balance');
select tests.eq((select difference::text from public.cash_closings where id = :'close1'), '-2.5000', 'cash shortage recorded');
select tests.login(:'u', 'aal1', 'owner@ops.test');
select tests.throws(format('select public.close_cash_account(%L, current_date, 120, null)', :'cash_acc'), '23505', 'duplicate closing date rejected');
select tests.as_postgres();
select tests.throws(format('update public.cash_closings set counted_balance = 1 where id = %L', :'close1'), '55000', 'cash closing append-only');

-- ---------------------------------------------------------------------------
-- Bank reconciliation
-- ---------------------------------------------------------------------------
select tests.login(:'u', 'aal1', 'owner@ops.test');
select public.reconcile_bank_account(:'bank_acc', current_date, 55, 'Bank statement', true) as rec1 \gset
select tests.as_postgres();
select tests.eq((select book_balance::text from public.bank_reconciliations where id = :'rec1'), '50.0000', 'bank book balance');
select tests.eq((select difference::text from public.bank_reconciliations where id = :'rec1'), '5.0000', 'bank reconciliation difference');
select tests.eq((select status from public.bank_reconciliations where id = :'rec1'), 'completed', 'reconciliation completed');

-- ---------------------------------------------------------------------------
-- Stock transfer, adjustment, negative stock guard, inventory count
-- ---------------------------------------------------------------------------
select tests.login(:'u', 'aal1', 'owner@ops.test');
insert into public.stock_transfers (tenant_id, transfer_no, from_warehouse_id, to_warehouse_id, transfer_date, notes)
values (:'ta', '', :'wh1', :'wh2', current_date, 'Rebalance stock') returning id as st1 \gset
insert into public.stock_transfer_items (tenant_id, transfer_id, product_id, quantity, unit_cost)
values (:'ta', :'st1', :'p1', 3, 60);
select public.complete_stock_transfer(:'st1');
select tests.eq((select tests.stock_on_hand(:'ta', :'p1', :'wh1')::text), '19.0000', 'source warehouse after transfer');
select tests.eq((select tests.stock_on_hand(:'ta', :'p1', :'wh2')::text), '3.0000', 'destination warehouse after transfer');

select tests.throws(
  format('select public.adjust_stock(%L, %L, %L, -5, ''Too much'', null)', :'ta', :'wh2', :'p1'),
  '23514', 'negative stock prevented');
select public.adjust_stock(:'ta', :'wh1', :'p1', -4, 'Damaged units', 'adj-key-1') as adj1 \gset
select tests.eq((select public.adjust_stock(:'ta', :'wh1', :'p1', -4, 'Damaged units', 'adj-key-1')::text), :'adj1', 'adjustment idempotent');
select tests.throws(
  format('select public.adjust_stock(%L, %L, %L, -1, ''Different'', ''adj-key-1'')', :'ta', :'wh1', :'p1'),
  '23505', 'adjustment idempotency conflict');
select tests.eq((select tests.stock_on_hand(:'ta', :'p1', :'wh1')::text), '15.0000', 'stock after adjustment');

select tests.as_postgres();
select tests.eq((select count(*)::text from public.journal_entries where tenant_id = :'ta' and source_type = 'inventory_adjustment'), '1', 'stock adjustment valued in ledger');
select tests.eq((select total_debit::text from public.journal_entries where tenant_id = :'ta' and source_type = 'inventory_adjustment'), '294.5456', 'adjustment value = 4 x 73.6364');

select tests.login(:'u', 'aal1', 'owner@ops.test');
insert into public.inventory_counts (tenant_id, warehouse_id, count_no, count_date, notes)
values (:'ta', :'wh2', '', current_date, 'Cycle count') returning id as cnt1 \gset
insert into public.inventory_count_items (tenant_id, count_id, product_id, counted_quantity)
values (:'ta', :'cnt1', :'p1', 1);
select public.complete_inventory_count(:'cnt1');
select tests.eq((select tests.stock_on_hand(:'ta', :'p1', :'wh2')::text), '1.0000', 'stock after inventory count');
select tests.as_postgres();
select tests.eq((select total_debit::text from public.journal_entries where tenant_id = :'ta' and source_type = 'inventory_count'), '147.2728', 'count shortage value = 2 x 73.6364');
select tests.eq((select status from public.inventory_counts where id = :'cnt1'), 'completed', 'inventory count completed');

-- ---------------------------------------------------------------------------
-- Financial statements (derived from posted ledger lines)
-- ---------------------------------------------------------------------------
select tests.login(:'u', 'aal1', 'owner@ops.test');
select public.get_trial_balance(:'ta', current_date, current_date) as tb \gset
select public.get_profit_and_loss(:'ta', current_date, current_date) as pnl \gset
select public.get_balance_sheet(:'ta', current_date) as bs \gset
select public.get_dashboard(:'ta', current_date, current_date) as dash \gset
select public.get_party_statement('customer', :'cus1', current_date, current_date) as cstmt \gset
select public.get_party_statement('supplier', :'sup1', current_date, current_date) as sstmt \gset
select tests.ok((:'tb'::jsonb ->> 'balanced')::boolean, 'trial balance balanced');
select tests.eq((:'tb'::jsonb ->> 'total_debit'), (:'tb'::jsonb ->> 'total_credit'), 'trial balance debits = credits');
select tests.eq((:'pnl'::jsonb ->> 'total_revenue'), '800.0000', 'net revenue');
select tests.eq((:'pnl'::jsonb ->> 'total_cost_of_goods_sold'), '480.0000', 'cost of goods sold');
select tests.eq((:'pnl'::jsonb ->> 'gross_profit'), '320.0000', 'gross profit');
select tests.eq((:'pnl'::jsonb ->> 'total_operating_expenses'), '594.3184', 'operating expenses');
select tests.eq((:'pnl'::jsonb ->> 'net_profit'), '-274.3184', 'net loss');
select tests.ok((:'bs'::jsonb ->> 'balanced')::boolean, 'balance sheet balanced');
select tests.eq((:'bs'::jsonb ->> 'total_assets'), '1348.1816', 'total assets');
select tests.eq((:'bs'::jsonb ->> 'total_liabilities'), '1622.5000', 'total liabilities');
select tests.eq((:'bs'::jsonb ->> 'current_earnings'), '-274.3184', 'current earnings');
select tests.eq((:'dash'::jsonb ->> 'total_sales'), '787.5000', 'dashboard sales net of credits');
select tests.eq((:'dash'::jsonb ->> 'total_purchases'), '2160.0000', 'dashboard purchases');
select tests.eq((:'dash'::jsonb ->> 'total_expenses'), '115.0000', 'dashboard expenses');
select tests.eq((:'dash'::jsonb ->> 'cash_balance'), '120.0000', 'dashboard cash balance');
select tests.eq((:'dash'::jsonb ->> 'bank_balances'), '50.0000', 'dashboard bank balance');
select tests.eq((:'dash'::jsonb ->> 'outstanding_receivables'), '0.0000', 'dashboard receivables');
select tests.eq((:'dash'::jsonb ->> 'outstanding_payables'), '1660.0000', 'dashboard payables');
select tests.eq((:'cstmt'::jsonb ->> 'closing_balance'), '0.0000', 'customer statement settled');
select tests.eq((:'sstmt'::jsonb ->> 'closing_balance'), '-1660.0000', 'supplier statement credit balance');
-- report permissions: viewer is denied by app.assert_report_access only if lacking view; check permission path via a sales-only role is omitted here.

select tests.ok(true, '03 trading cycle');
rollback;
