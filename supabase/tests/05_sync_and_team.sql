-- 05: offline sync (push/pull, idempotency, conflicts, permissions, licence gate)
--     and team management (invitations, roles, suspension, owner protection, settings)
begin;

select tests.as_postgres();
select tests.create_user('owner@sync.test', 'Sync Owner') as u_owner \gset
select tests.create_user('cashier@sync.test', 'Sync Cashier') as u_cashier \gset
select tests.create_user('other@sync.test', 'Other Owner') as u_other \gset

select tests.login(:'u_owner', 'aal1', 'owner@sync.test');
select public.register_tenant('Sync Store', 'YE', 'YER', 'Asia/Aden') as reg \gset
select tests.as_postgres();
select (:'reg'::jsonb ->> 'tenant_id') as ta \gset
-- Professional plan so the team tests are not capped by trial limits.
update public.licenses
   set plan_id = (select id from public.subscription_plans where code = 'professional'),
       expires_at = now() + interval '30 days', grace_until = now() + interval '37 days'
 where tenant_id = :'ta';
select id as wh1 from public.warehouses where tenant_id = :'ta' and is_default \gset
select id as cash_gl from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'cash' \gset
select id as bank_gl from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'bank' \gset
select id as cap_gl from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'owner_capital' \gset
select id as rent_gl from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'expense_rent' \gset
select gen_random_uuid() as device1 \gset
select gen_random_uuid() as device2 \gset

-- Second business for isolation checks
select tests.login(:'u_other', 'aal1', 'other@sync.test');
select public.register_tenant('Other Store', 'YE', 'YER', 'Asia/Aden') as reg2 \gset
select tests.as_postgres();
select (:'reg2'::jsonb ->> 'tenant_id') as tb \gset

-- ---------------------------------------------------------------------------
-- Offline batch push (client-generated UUIDs, whole trading day in one batch)
-- ---------------------------------------------------------------------------
select tests.login(:'u_owner', 'aal1', 'owner@sync.test');
select jsonb_build_array(
  jsonb_build_object('idempotency_key', 'op-sup-1', 'operation_type', 'supplier.upsert', 'payload', jsonb_build_object(
    'id', '11111111-1111-4111-8111-111111111111', 'name', 'Sync Supplier', 'phone', '700111222')),
  jsonb_build_object('idempotency_key', 'op-cus-1', 'operation_type', 'customer.upsert', 'payload', jsonb_build_object(
    'id', '22222222-2222-4222-8222-222222222222', 'name', 'Sync Customer', 'phone', '733444555')),
  jsonb_build_object('idempotency_key', 'op-prod-1', 'operation_type', 'product.upsert', 'payload', jsonb_build_object(
    'id', '33333333-3333-4333-8333-333333333333', 'sku', 'SYNC-1', 'name', 'Sync Widget',
    'purchase_price', 60, 'selling_price', 100, 'tax_rate', 0, 'track_inventory', true)),
  jsonb_build_object('idempotency_key', 'op-pur-1', 'operation_type', 'purchase_invoice.confirm', 'payload', jsonb_build_object(
    'id', '44444444-4444-4444-8444-444444444444', 'supplier_id', '11111111-1111-4111-8111-111111111111',
    'warehouse_id', :'wh1', 'invoice_date', current_date,
    'items', jsonb_build_array(jsonb_build_object(
      'id', gen_random_uuid(), 'product_id', '33333333-3333-4333-8333-333333333333',
      'description', 'Sync Widget', 'quantity', 10, 'unit_price', 60, 'tax_rate', 0)))),
  jsonb_build_object('idempotency_key', 'op-sale-1', 'operation_type', 'sales_invoice.confirm', 'payload', jsonb_build_object(
    'id', '55555555-5555-4555-8555-555555555555', 'customer_id', '22222222-2222-4222-8222-222222222222',
    'warehouse_id', :'wh1', 'invoice_date', current_date,
    'items', jsonb_build_array(jsonb_build_object(
      'id', gen_random_uuid(), 'product_id', '33333333-3333-4333-8333-333333333333',
      'description', 'Sync Widget', 'quantity', 2, 'unit_price', 100, 'discount_amount', 10, 'tax_rate', 5)),
    'payments', jsonb_build_array(
      jsonb_build_object('id', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'amount', 100, 'account_id', :'cash_gl', 'method', 'cash'),
      jsonb_build_object('id', 'cccccccc-cccc-4ccc-8ccc-cccccccccccc', 'amount', 99.5, 'account_id', :'cash_gl', 'method', 'card')))),
  jsonb_build_object('idempotency_key', 'op-sale-2', 'operation_type', 'sales_invoice.confirm', 'payload', jsonb_build_object(
    'id', '66666666-6666-4666-8666-666666666666', 'warehouse_id', :'wh1', 'invoice_type', 'pos', 'invoice_date', current_date,
    'items', jsonb_build_array(jsonb_build_object(
      'product_id', '33333333-3333-4333-8333-333333333333', 'quantity', 1, 'unit_price', 100, 'tax_rate', 0)),
    'payments', jsonb_build_array(
      jsonb_build_object('id', 'dddddddd-dddd-4ddd-8ddd-dddddddddddd', 'amount', 100, 'account_id', :'cash_gl', 'method', 'cash')))),
  jsonb_build_object('idempotency_key', 'op-exp-1', 'operation_type', 'expense.confirm', 'payload', jsonb_build_object(
    'id', '77777777-7777-4777-8777-777777777777', 'expense_account_id', :'rent_gl',
    'payment_account_id', :'cash_gl', 'amount', 25.5, 'description', 'Generator fuel', 'expense_date', current_date)),
  jsonb_build_object('idempotency_key', 'op-tr-1', 'operation_type', 'account_transfer.confirm', 'payload', jsonb_build_object(
    'id', '88888888-8888-4888-8888-888888888888', 'from_account_id', :'cash_gl', 'to_account_id', :'bank_gl',
    'amount', 40, 'description', 'Bank deposit', 'transfer_date', current_date)),
  jsonb_build_object('idempotency_key', 'op-je-1', 'operation_type', 'journal_entry.post', 'payload', jsonb_build_object(
    'id', '99999999-9999-4999-8999-999999999999', 'entry_date', current_date, 'description', 'Owner top-up',
    'lines', jsonb_build_array(
      jsonb_build_object('account_id', :'cash_gl', 'debit', 10, 'credit', 0),
      jsonb_build_object('account_id', :'cap_gl', 'debit', 0, 'credit', 10)))),
  jsonb_build_object('idempotency_key', 'op-spay-1', 'operation_type', 'supplier_payment.create', 'payload', jsonb_build_object(
    'id', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'supplier_id', '11111111-1111-4111-8111-111111111111',
    'purchase_invoice_id', '44444444-4444-4444-8444-444444444444', 'amount', 200, 'account_id', :'cash_gl',
    'method', 'cash', 'payment_date', current_date))
) as batch1 \gset

select public.sync_push(:'ta', :'batch1', :'device1') as pr1 \gset
select tests.eq(
  (select string_agg(x ->> 'status', ',' order by ord) from jsonb_array_elements(:'pr1'::jsonb -> 'results') with ordinality as e(x, ord)),
  'applied,applied,applied,applied,applied,applied,applied,applied,applied,applied',
  'all ten offline operations applied');
select tests.eq(
  (select count(*)::text from jsonb_array_elements(:'pr1'::jsonb -> 'results') x where x ->> 'status' = 'applied' and (x ->> 'duplicate')::boolean = false),
  '10', 'first push is not marked duplicate');

-- Server state matches the offline business facts
select tests.as_postgres();
select tests.eq((select name from public.customers where id = '22222222-2222-4222-8222-222222222222'), 'Sync Customer', 'customer created via sync');
select tests.eq((select code from public.customers where id = '22222222-2222-4222-8222-222222222222'), 'CUS-00001', 'customer code assigned server-side');
select tests.eq((select sku from public.products where id = '33333333-3333-4333-8333-333333333333'), 'SYNC-1', 'product created via sync');
select tests.eq((select status from public.purchase_invoices where id = '44444444-4444-4444-8444-444444444444'), 'partially_paid', 'purchase confirmed and partially paid');
select tests.eq((select balance_due::text from public.purchase_invoices where id = '44444444-4444-4444-8444-444444444444'), '400.0000', 'purchase balance after offline supplier payment');
select tests.eq((select status from public.sales_invoices where id = '55555555-5555-4555-8555-555555555555'), 'paid', 'credit sale with split payments is paid');
select tests.eq((select total::text from public.sales_invoices where id = '55555555-5555-4555-8555-555555555555'), '199.5000', 'invoice total computed from synced lines');
select tests.eq((select tax_total::text from public.sales_invoices where id = '55555555-5555-4555-8555-555555555555'), '9.5000', 'invoice tax computed server-side');
select tests.eq((select paid_amount::text from public.sales_invoices where id = '55555555-5555-4555-8555-555555555555'), '199.5000', 'split payments fully allocated');
select tests.eq((select count(*)::text from public.payments where sales_invoice_id = '55555555-5555-4555-8555-555555555555'), '2', 'two split payment records');
select tests.eq((select status from public.sales_invoices where id = '66666666-6666-4666-8666-666666666666'), 'paid', 'walk-in POS sale paid');
select tests.eq((select c.code from public.customers c join public.sales_invoices i on i.customer_id = c.id where i.id = '66666666-6666-4666-8666-666666666666'), 'WALKIN', 'walk-in customer auto-created');
select tests.eq((select status from public.expenses where id = '77777777-7777-4777-8777-777777777777'), 'confirmed', 'expense confirmed via sync');
select tests.eq((select status from public.account_transfers where id = '88888888-8888-4888-8888-888888888888'), 'confirmed', 'transfer confirmed via sync');
select tests.eq((select count(*)::text from public.journal_entries where id = '99999999-9999-4999-8999-999999999999'), '1', 'manual journal posted via sync');
select tests.eq((select tests.stock_on_hand(:'ta', '33333333-3333-4333-8333-333333333333', :'wh1')::text), '7.0000', 'stock reflects synced purchase and sales');
select tests.eq((select count(*)::text from public.journal_entries where tenant_id = :'ta'), '12', 'exactly twelve balanced journals posted (docs + 3 receipts)');
select tests.eq((select count(*)::text from public.journal_entries e where e.tenant_id = :'ta' and e.total_debit <> e.total_credit), '0', 'every synced journal is balanced');
select tests.eq((select count(*)::text from public.sync_operations where tenant_id = :'ta' and status = 'applied'), '10', 'sync ledger recorded each operation');
select tests.ok((select count(*) >= 10 from public.tenant_audit_logs where tenant_id = :'ta' and action like 'sync.%'), 'sync operations audited');
select tests.eq((select count(*)::text from public.sync_metadata where tenant_id = :'ta' and device_id = :'device1'), '1', 'device sync metadata stored');

-- Exact balances from the synced ledger
select tests.eq((select coalesce(sum(l.debit - l.credit), 0)::text from public.journal_entry_lines l join public.chart_of_accounts a on a.id = l.account_id where l.tenant_id = :'ta' and a.system_key = 'cash'), '44.0000', 'cash ledger balance');
select tests.eq((select coalesce(sum(l.debit - l.credit), 0)::text from public.journal_entry_lines l join public.chart_of_accounts a on a.id = l.account_id where l.tenant_id = :'ta' and a.system_key = 'bank'), '40.0000', 'bank ledger balance');

-- ---------------------------------------------------------------------------
-- Idempotent replay: same batch returns duplicates and changes nothing
-- ---------------------------------------------------------------------------
select tests.login(:'u_owner', 'aal1', 'owner@sync.test');
select public.sync_push(:'ta', :'batch1', :'device1') as pr2 \gset
select tests.eq(
  (select count(*)::text from jsonb_array_elements(:'pr2'::jsonb -> 'results') x where x ->> 'status' = 'duplicate' and (x ->> 'duplicate')::boolean = true),
  '10', 'replayed batch reports duplicates');
select tests.as_postgres();
select tests.eq((select count(*)::text from public.journal_entries where tenant_id = :'ta'), '12', 'replay did not double-post journals');
select tests.eq((select count(*)::text from public.payments where tenant_id = :'ta'), '4', 'replay did not double-pay');
select tests.eq((select count(*)::text from public.sales_invoices where tenant_id = :'ta'), '2', 'replay did not duplicate invoices');
select tests.eq((select tests.stock_on_hand(:'ta', '33333333-3333-4333-8333-333333333333', :'wh1')::text), '7.0000', 'replay did not move stock');

-- ---------------------------------------------------------------------------
-- Conflict detection
-- ---------------------------------------------------------------------------
select tests.login(:'u_owner', 'aal1', 'owner@sync.test');

-- same key, different payload -> IDEMPOTENCY_KEY_REUSED
select public.sync_push(:'ta', jsonb_build_array(jsonb_build_object(
  'idempotency_key', 'op-cus-1', 'operation_type', 'customer.upsert',
  'payload', jsonb_build_object('id', '22222222-2222-4222-8222-222222222222', 'name', 'Different Payload'))), null) as pr3 \gset
select tests.eq((:'pr3'::jsonb -> 'results' -> 0 ->> 'status'), 'conflict', 'reused key rejected as conflict');
select tests.eq((:'pr3'::jsonb -> 'results' -> 0 ->> 'error_code'), 'IDEMPOTENCY_KEY_REUSED', 'conflict names reused idempotency key');

-- stale optimistic update -> STALE_WRITE with server_state
select tests.as_postgres();
select updated_at as old_cus_ver from public.customers where id = '22222222-2222-4222-8222-222222222222' \gset
update public.customers set phone = '799999999' where id = '22222222-2222-4222-8222-222222222222';
select updated_at as new_cus_ver from public.customers where id = '22222222-2222-4222-8222-222222222222' \gset
select tests.login(:'u_owner', 'aal1', 'owner@sync.test');
select public.sync_push(:'ta', jsonb_build_array(jsonb_build_object(
  'idempotency_key', 'op-cus-upd-1', 'operation_type', 'customer.upsert',
  'payload', jsonb_build_object('id', '22222222-2222-4222-8222-222222222222', 'name', 'Stale Device Edit',
    'expected_updated_at', :'old_cus_ver'))), null) as pr4 \gset
select tests.eq((:'pr4'::jsonb -> 'results' -> 0 ->> 'status'), 'conflict', 'stale edit reported as conflict');
select tests.eq((:'pr4'::jsonb -> 'results' -> 0 ->> 'error_code'), 'STALE_WRITE', 'stale edit conflict code');
select tests.eq((:'pr4'::jsonb -> 'results' -> 0 -> 'result' -> 'server_state' ->> 'phone'), '799999999', 'conflict returns current server state');
select tests.as_postgres();
select tests.eq((select name from public.customers where id = '22222222-2222-4222-8222-222222222222'), 'Sync Customer', 'stale write did not overwrite server data');
select tests.eq((select phone from public.customers where id = '22222222-2222-4222-8222-222222222222'), '799999999', 'server edit preserved');

-- retry with fresh base version succeeds
select tests.login(:'u_owner', 'aal1', 'owner@sync.test');
select public.sync_push(:'ta', jsonb_build_array(jsonb_build_object(
  'idempotency_key', 'op-cus-upd-2', 'operation_type', 'customer.upsert',
  'payload', jsonb_build_object('id', '22222222-2222-4222-8222-222222222222', 'name', 'Rebased Device Edit',
    'expected_updated_at', :'new_cus_ver', 'phone', '733444555'))), null) as pr5 \gset
select tests.eq((:'pr5'::jsonb -> 'results' -> 0 ->> 'status'), 'applied', 'rebase edit applied');

-- missing base version -> MISSING_BASE_VERSION
select public.sync_push(:'ta', jsonb_build_array(jsonb_build_object(
  'idempotency_key', 'op-cus-upd-3', 'operation_type', 'customer.upsert',
  'payload', jsonb_build_object('id', '22222222-2222-4222-8222-222222222222', 'name', 'No Version'))), null) as pr6 \gset
select tests.eq((:'pr6'::jsonb -> 'results' -> 0 ->> 'error_code'), 'MISSING_BASE_VERSION', 'update without expected version rejected');

-- validation, unknown, and empty batches
select jsonb_build_array(
  jsonb_build_object('idempotency_key', 'op-unknown-1', 'operation_type', 'payroll.run', 'payload', '{}'::jsonb),
  jsonb_build_object('idempotency_key', 'op-bad-customer', 'operation_type', 'customer.upsert', 'payload', jsonb_build_object('id', '22222222-2222-4222-8222-999999999999')),
  jsonb_build_object('idempotency_key', 'op-neg-qty', 'operation_type', 'sales_invoice.confirm', 'payload', jsonb_build_object(
    'id', 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee', 'customer_id', '22222222-2222-4222-8222-222222222222',
    'warehouse_id', :'wh1', 'items', jsonb_build_array(jsonb_build_object(
      'product_id', '33333333-3333-4333-8333-333333333333', 'quantity', -5, 'unit_price', 100)))),
  jsonb_build_object('idempotency_key', 'op-oversell', 'operation_type', 'sales_invoice.confirm', 'payload', jsonb_build_object(
    'id', 'ffffffff-ffff-4fff-8fff-ffffffffffff', 'customer_id', '22222222-2222-4222-8222-222222222222',
    'warehouse_id', :'wh1', 'items', jsonb_build_array(jsonb_build_object(
      'product_id', '33333333-3333-4333-8333-333333333333', 'quantity', 500, 'unit_price', 100))))
) as batch_bad \gset
select public.sync_push(:'ta', :'batch_bad', null) as pr7 \gset
select tests.eq((:'pr7'::jsonb -> 'results' -> 0 ->> 'error_code'), 'UNKNOWN_OPERATION', 'unknown operation type rejected');
select tests.eq((:'pr7'::jsonb -> 'results' -> 1 ->> 'error_code'), 'VALIDATION_FAILED', 'customer without a name rejected');
select tests.eq((:'pr7'::jsonb -> 'results' -> 2 ->> 'error_code'), 'VALIDATION_FAILED', 'negative quantity invoice rejected');
select tests.eq((:'pr7'::jsonb -> 'results' -> 3 ->> 'error_code'), 'VALIDATION_FAILED', 'overselling stock rejected');
select tests.as_postgres();
select tests.eq((select count(*)::text from public.sales_invoices where tenant_id = :'ta'), '2', 'rejected sales operations created nothing');
select tests.eq((select count(*)::text from public.journal_entries where tenant_id = :'ta'), '12', 'rejected operations posted nothing');
select tests.eq((select count(*)::text from public.sync_operations where tenant_id = :'ta' and status = 'rejected'), '4', 'rejections recorded in sync ledger');

select tests.login(:'u_owner', 'aal1', 'owner@sync.test');
select tests.throws(format('select public.sync_push(%L, ''{"not":"array"}''::jsonb)', :'ta'), '22023', 'non-array batch rejected');

-- ---------------------------------------------------------------------------
-- Sync authorization: permission, membership and licence gates
-- ---------------------------------------------------------------------------
select tests.login(:'u_other', 'aal1', 'other@sync.test');
select tests.throws(format('select public.sync_push(%L, ''[]''::jsonb)', :'ta'), '42501', 'non-member cannot push to another business');
select tests.throws(format('select public.sync_pull(%L, ''epoch''::timestamptz)', :'ta'), '42501', 'non-member cannot pull another business');
-- id collision across tenants
select public.sync_push(:'tb', jsonb_build_array(jsonb_build_object(
  'idempotency_key', 'op-collide-1', 'operation_type', 'customer.upsert',
  'payload', jsonb_build_object('id', '22222222-2222-4222-8222-222222222222', 'name', 'Collision'))), null) as pr8 \gset
select tests.eq((:'pr8'::jsonb -> 'results' -> 0 ->> 'error_code'), 'ID_COLLISION', 'id owned by another tenant cannot be hijacked');

-- Cashier (restricted role) can sync sales but not journals or master data edits
select tests.login(:'u_owner', 'aal1', 'owner@sync.test');
select public.invite_tenant_member(:'ta', 'cashier@sync.test', 'cashier');
select tests.login(:'u_cashier', 'aal1', 'cashier@sync.test');
select jsonb_build_array(
  jsonb_build_object('idempotency_key', 'op-cashier-je', 'operation_type', 'journal_entry.post', 'payload', jsonb_build_object(
    'description', 'Rogue journal', 'lines', jsonb_build_array(
      jsonb_build_object('account_id', :'cash_gl', 'debit', 5, 'credit', 0),
      jsonb_build_object('account_id', :'cap_gl', 'debit', 0, 'credit', 5)))),
  jsonb_build_object('idempotency_key', 'op-cashier-prod', 'operation_type', 'product.upsert', 'payload', jsonb_build_object(
    'id', gen_random_uuid(), 'name', 'No Manage Permission'))
) as batch_cashier \gset
select public.sync_push(:'ta', :'batch_cashier', null) as pr9 \gset
select tests.eq((:'pr9'::jsonb -> 'results' -> 0 ->> 'error_code'), 'PERMISSION_DENIED', 'cashier cannot post journals via sync');
select tests.eq((:'pr9'::jsonb -> 'results' -> 1 ->> 'error_code'), 'PERMISSION_DENIED', 'cashier cannot manage products via sync');

-- Expired licence (beyond grace) rejects writes with LICENSE_RESTRICTED
select tests.as_postgres();
update public.licenses set starts_at = now() - interval '60 days', expires_at = now() - interval '10 days', grace_until = now() - interval '3 days'
where tenant_id = :'ta';
select tests.eq((app.license_entitlements(:'ta') ->> 'access_mode'), 'read_only', 'licence now read-only');
select tests.login(:'u_owner', 'aal1', 'owner@sync.test');
select public.sync_push(:'ta', jsonb_build_array(jsonb_build_object(
  'idempotency_key', 'op-expired-1', 'operation_type', 'expense.confirm',
  'payload', jsonb_build_object('expense_account_id', :'rent_gl', 'payment_account_id', :'cash_gl', 'amount', 5))), null) as pr10 \gset
select tests.eq((:'pr10'::jsonb -> 'results' -> 0 ->> 'error_code'), 'LICENSE_RESTRICTED', 'read-only licence rejects offline writes');
select tests.as_postgres();
select tests.eq((select count(*)::text from public.expenses where tenant_id = :'ta'), '1', 'restricted write created no expense');
-- Restore licence for the remaining checks
update public.licenses set starts_at = now() - interval '1 day', expires_at = now() + interval '30 days', grace_until = now() + interval '37 days'
where tenant_id = :'ta';

-- ---------------------------------------------------------------------------
-- Incremental pull
-- ---------------------------------------------------------------------------
select tests.login(:'u_owner', 'aal1', 'owner@sync.test');
select public.sync_pull(:'ta', now() - interval '1 hour', :'device1') as pull_full \gset
select tests.eq(jsonb_array_length(:'pull_full'::jsonb -> 'customers'), 2, 'pull returns customers including walk-in');
select tests.eq(jsonb_array_length(:'pull_full'::jsonb -> 'products'), 1, 'pull returns products');
select tests.eq(jsonb_array_length(:'pull_full'::jsonb -> 'sales_invoices'), 2, 'pull returns invoices');
select tests.eq(jsonb_array_length(:'pull_full'::jsonb -> 'payments'), 4, 'pull returns payments');
select tests.eq(jsonb_array_length(:'pull_full'::jsonb -> 'journal_entries'), 12, 'pull returns journals');
select tests.eq(jsonb_array_length(:'pull_full'::jsonb -> 'inventory_movements'), 3, 'pull returns stock movements');
select tests.eq((:'pull_full'::jsonb -> 'tenant' ->> 'name'), 'Sync Store', 'pull returns tenant profile');
select tests.eq((select c ->> 'name' from jsonb_array_elements(:'pull_full'::jsonb -> 'customers') c where c ->> 'id' = '22222222-2222-4222-8222-222222222222'), 'Rebased Device Edit', 'pulled customer reflects latest write');

select public.sync_pull(:'ta', now() + interval '1 hour', :'device1') as pull_empty \gset
select tests.eq(jsonb_array_length(:'pull_empty'::jsonb -> 'customers'), 0, 'no customers after cursor');
select tests.eq(jsonb_array_length(:'pull_empty'::jsonb -> 'sales_invoices'), 0, 'no invoices after cursor');
select tests.eq(jsonb_array_length(:'pull_empty'::jsonb -> 'journal_entries'), 0, 'no journals after cursor');
select tests.eq(jsonb_array_length(:'pull_empty'::jsonb -> 'payments'), 0, 'no payments after cursor');
select tests.eq((select device_id::text from public.sync_metadata where tenant_id = :'ta' and device_id = :'device1'), :'device1', 'pull records device cursor');
select tests.as_postgres();
select tests.ok((select last_cursor from public.sync_metadata where tenant_id = :'ta' and device_id = :'device1') is not null, 'cursor persisted');

-- ---------------------------------------------------------------------------
-- Team management
-- ---------------------------------------------------------------------------
select tests.login(:'u_owner', 'aal1', 'owner@sync.test');
-- Existing members / pending invitations cannot be invited twice
select tests.throws(format('select public.invite_tenant_member(%L, ''cashier@sync.test'', ''viewer'')', :'ta'), '23505', 'duplicate invitation rejected');
select tests.throws(format('select public.invite_tenant_member(%L, ''not-an-email'', ''viewer'')', :'ta'), '22023', 'invalid email rejected');
select tests.throws(format('select public.invite_tenant_member(%L, ''someone@sync.test'', ''superuser'')', :'ta'), 'P0002', 'unknown role rejected');
-- New account invitation flow
select public.invite_tenant_member(:'ta', 'invitee@sync.test', 'viewer') as m_invite \gset
select tests.as_postgres();
select tests.eq((select status::text from public.tenant_members where id = :'m_invite'), 'invited', 'unknown email stays invited');
-- The invitee signs up afterwards, then accepts
select tests.create_user('invitee@sync.test', 'Invited User') as u_invitee \gset
select tests.login(:'u_cashier', 'aal1', 'cashier@sync.test');
select tests.eq(jsonb_array_length(public.get_my_invitations())::text, '0', 'non-invited user sees no invitations');
select tests.login(:'u_invitee', 'aal1', 'invitee@sync.test');
select public.get_my_invitations() as myinv \gset
select tests.eq(jsonb_array_length(:'myinv'::jsonb)::text, '1', 'invitee sees one pending invitation');
select tests.eq((:'myinv'::jsonb -> 0 ->> 'tenant_name'), 'Sync Store', 'invitation carries the business name');
select tests.eq((:'myinv'::jsonb -> 0 ->> 'role_key'), 'viewer', 'invitation carries the offered role');
select tests.eq((:'myinv'::jsonb -> 0 ->> 'member_id'), :'m_invite', 'invitation carries the member id to accept');
select tests.eq((select public.accept_tenant_invitation(:'m_invite'))::text, :'ta', 'invitation accepted');
select tests.eq(jsonb_array_length(public.get_my_invitations())::text, '0', 'accepted invitation leaves the pending list');
select tests.eq((select count(*)::text from public.customers), '2', 'invited viewer now reads tenant data');
select tests.throws(format('insert into public.suppliers (tenant_id, name) values (%L, ''Nope'')', :'ta'), '42501', 'invited viewer cannot write master data');
select tests.as_postgres();
select tests.eq((select status::text from public.tenant_members where id = :'m_invite'), 'active', 'membership active after acceptance');
select tests.eq((select user_id::text from public.tenant_members where id = :'m_invite'), :'u_invitee', 'membership linked to user');

-- Only the invited email may accept
select tests.login(:'u_cashier', 'aal1', 'cashier@sync.test');
select tests.throws(format('select public.accept_tenant_invitation(%L)', :'m_invite'), 'P0002', 'someone else cannot accept the invitation');

-- Owner updates role and status
select tests.login(:'u_owner', 'aal1', 'owner@sync.test');
select public.update_tenant_member(:'m_invite', 'accountant', null) as upd1 \gset
select tests.eq((:'upd1'::jsonb ->> 'role_key'), 'accountant', 'member promoted to accountant');
select tests.login(:'u_invitee', 'aal1', 'invitee@sync.test');
select tests.eq((app.has_permission(:'ta', 'accounting.post'))::text, 'true', 'accountant can post journals');
select tests.eq((select count(*)::text from public.customers), '2', 'accountant can read tenant data');
select tests.login(:'u_owner', 'aal1', 'owner@sync.test');
select public.update_tenant_member(:'m_invite', null, 'suspended') as upd2 \gset
select tests.eq((:'upd2'::jsonb ->> 'status'), 'suspended', 'member suspended');
select tests.login(:'u_invitee', 'aal1', 'invitee@sync.test');
select tests.eq((select count(*)::text from public.customers), '0', 'suspended member loses access');
select tests.as_postgres();

-- Last active owner protection
select tm.id as owner_member from public.tenant_members tm join public.roles r on r.id = tm.role_id
where tm.tenant_id = :'ta' and r.key = 'owner' and tm.user_id = :'u_owner' \gset
select tests.login(:'u_owner', 'aal1', 'owner@sync.test');
select tests.throws(format('select public.update_tenant_member(%L, ''admin'', null)', :'owner_member'), '55000', 'last owner cannot be demoted');
select tests.throws(format('select public.update_tenant_member(%L, null, ''suspended'')', :'owner_member'), '55000', 'last owner cannot be suspended');
-- Non-managers cannot invite or change roles
select tests.login(:'u_cashier', 'aal1', 'cashier@sync.test');
select tests.throws(format('select public.invite_tenant_member(%L, ''x@sync.test'', ''viewer'')', :'ta'), '42501', 'cashier cannot invite members');
select tests.throws(format('select public.update_tenant_member(%L, ''viewer'', null)', :'m_invite'), '42501', 'cashier cannot change roles');
select tests.throws(format('select public.update_tenant_settings(%L, ''{"theme":"dark"}''::jsonb)', :'ta'), '42501', 'cashier cannot change settings');

-- Settings: owner merges JSON, non-manager cannot
select tests.login(:'u_owner', 'aal1', 'owner@sync.test');
select public.update_tenant_settings(:'ta', '{"invoice": {"footer": "Shukran"}, "inventory": {"allow_negative_stock": false}}'::jsonb) as st1 \gset
select public.update_tenant_settings(:'ta', '{"invoice": {"footer": "Shukran", "show_logo": true}}'::jsonb) as st2 \gset
select tests.eq((:'st2'::jsonb -> 'invoice' ->> 'show_logo'), 'true', 'nested setting stored');
select tests.as_postgres();
select tests.ok((select count(*) >= 2 from public.tenant_audit_logs where tenant_id = :'ta' and action = 'tenant.settings_updated'), 'settings changes audited');
select tests.eq((select count(*)::text from public.tenant_audit_logs where tenant_id = :'ta' and action = 'member.joined'), '1', 'invitation acceptance audited');
select tests.eq((select count(*)::text from public.tenant_audit_logs where tenant_id = :'ta' and action = 'member.updated'), '2', 'role and status changes audited');

select tests.ok(true, '05 sync & team');
rollback;
