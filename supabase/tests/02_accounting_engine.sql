-- 02: double-entry engine — posting rules, idempotency, immutability, reversal, period close
begin;

select tests.as_postgres();
select tests.create_user('owner@acct.test', 'Owner') as u_owner \gset
select tests.create_user('viewer@acct.test', 'Viewer') as u_viewer \gset

select tests.login(:'u_owner', 'aal1', 'owner@acct.test');
select public.register_tenant('Ledger Lab', 'YE', 'YER', 'Asia/Aden') as reg \gset
select tests.as_postgres();
select (:'reg'::jsonb ->> 'tenant_id') as ta \gset
select id as cash_id from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'cash' \gset
select id as bank_id from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'bank' \gset
select id as cap_id from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'owner_capital' \gset
select id as rent_id from public.chart_of_accounts where tenant_id = :'ta' and system_key = 'expense_rent' \gset
select id as group_id from public.chart_of_accounts where tenant_id = :'ta' and code = '1000' \gset

-- ---------------------------------------------------------------------------
-- Permissions
-- ---------------------------------------------------------------------------
select tests.login(:'u_owner', 'aal1', 'owner@acct.test');
select public.invite_tenant_member(:'ta', 'viewer@acct.test', 'viewer');
select tests.login(:'u_viewer', 'aal1', 'viewer@acct.test');
select tests.throws(
  format('select public.post_journal_entry(%L, current_date, ''No permission'', %L::jsonb)', :'ta',
    json_build_array(
      json_build_object('account_id', :'cash_id', 'debit', 10, 'credit', 0),
      json_build_object('account_id', :'cap_id', 'debit', 0, 'credit', 10))::text),
  '42501', 'viewer cannot post journal entries');

-- ---------------------------------------------------------------------------
-- Valid posting, idempotency and validation
-- ---------------------------------------------------------------------------
select tests.login(:'u_owner', 'aal1', 'owner@acct.test');
select public.post_journal_entry(
  :'ta', current_date, 'Owner investment',
  jsonb_build_array(
    jsonb_build_object('account_id', :'cash_id', 'debit', 1000.5000, 'credit', 0, 'description', 'Cash in'),
    jsonb_build_object('account_id', :'cap_id', 'debit', 0, 'credit', 1000.5000, 'description', 'Capital')
  ),
  'manual', null, 'je-key-1', 'REF-1'
) as je1 \gset
select tests.ok(:'je1' is not null, 'balanced entry posted');

select tests.eq((select public.post_journal_entry(
  :'ta', current_date, 'Owner investment',
  jsonb_build_array(
    jsonb_build_object('account_id', :'cash_id', 'debit', 1000.5000, 'credit', 0, 'description', 'Cash in'),
    jsonb_build_object('account_id', :'cap_id', 'debit', 0, 'credit', 1000.5000, 'description', 'Capital')
  ),
  'manual', null, 'je-key-1', 'REF-1')::text), :'je1', 'same key + same payload is idempotent');

select tests.throws(
  format('select public.post_journal_entry(%L, current_date, ''Changed'', %L::jsonb, ''manual'', null, ''je-key-1'', null)', :'ta',
    json_build_array(
      json_build_object('account_id', :'cash_id', 'debit', 5, 'credit', 0),
      json_build_object('account_id', :'cap_id', 'debit', 0, 'credit', 5))::text),
  '23505', 'same key with a different payload is rejected');

-- Unbalanced
select tests.throws(
  format('select public.post_journal_entry(%L, current_date, ''Unbalanced'', %L::jsonb, ''manual'', null, null, null)', :'ta',
    json_build_array(
      json_build_object('account_id', :'cash_id', 'debit', 100, 'credit', 0),
      json_build_object('account_id', :'cap_id', 'debit', 0, 'credit', 90))::text),
  '23514', 'unbalanced entry rejected');

-- More than 4 decimals
select tests.throws(
  format('select public.post_journal_entry(%L, current_date, ''Too precise'', %L::jsonb, ''manual'', null, null, null)', :'ta',
    json_build_array(
      json_build_object('account_id', :'cash_id', 'debit', 10.12345, 'credit', 0),
      json_build_object('account_id', :'cap_id', 'debit', 0, 'credit', 10.12345))::text),
  '22023', 'more than 4 decimal places rejected');

-- Both sides on one line
select tests.throws(
  format('select public.post_journal_entry(%L, current_date, ''Both sides'', %L::jsonb, ''manual'', null, null, null)', :'ta',
    json_build_array(
      json_build_object('account_id', :'cash_id', 'debit', 10, 'credit', 10),
      json_build_object('account_id', :'cap_id', 'debit', 10, 'credit', 10))::text),
  '23514', 'line with debit and credit rejected');

-- Group account
select tests.throws(
  format('select public.post_journal_entry(%L, current_date, ''Group'', %L::jsonb, ''manual'', null, null, null)', :'ta',
    json_build_array(
      json_build_object('account_id', :'group_id', 'debit', 50, 'credit', 0),
      json_build_object('account_id', :'cap_id', 'debit', 0, 'credit', 50))::text),
  '23514', 'posting to a group account rejected');

-- Account from another tenant
select tests.as_postgres();
select tests.create_user('other@acct.test', 'Other') as u_other \gset
select tests.login(:'u_other', 'aal1', 'other@acct.test');
select public.register_tenant('Other Ledger', 'YE', 'YER', 'Asia/Aden') as reg2 \gset
select tests.as_postgres();
select (:'reg2'::jsonb ->> 'tenant_id') as tb \gset
select id as b_cash_id from public.chart_of_accounts where tenant_id = :'tb' and system_key = 'cash' \gset
select tests.login(:'u_owner', 'aal1', 'owner@acct.test');
select tests.throws(
  format('select public.post_journal_entry(%L, current_date, ''Cross tenant'', %L::jsonb, ''manual'', null, null, null)', :'ta',
    json_build_array(
      json_build_object('account_id', :'b_cash_id', 'debit', 50, 'credit', 0),
      json_build_object('account_id', :'cap_id', 'debit', 0, 'credit', 50))::text),
  '23503', 'account of another tenant rejected');

-- ---------------------------------------------------------------------------
-- Stored entry integrity
-- ---------------------------------------------------------------------------
select tests.as_postgres();
select tests.eq((select entry_no from public.journal_entries where id = :'je1'), 'JE-000001', 'entry numbering');
select tests.eq((select status::text from public.journal_entries where id = :'je1'), 'posted', 'status posted');
select tests.eq((select total_debit::text from public.journal_entries where id = :'je1'), '1000.5000', 'total stored with 4dp');
select tests.eq((select count(*)::text from public.journal_entry_lines where entry_id = :'je1'), '2', 'two lines stored');
select tests.eq((select count(*)::text from public.accounting_periods where tenant_id = :'ta'), '1', 'monthly period auto-created');
select id as period_id from public.accounting_periods where tenant_id = :'ta' limit 1 \gset

select tests.throws(format('update public.journal_entries set description = ''tampered'' where id = %L', :'je1'), '55000', 'posted entry cannot be updated');
select tests.throws(format('delete from public.journal_entries where id = %L', :'je1'), '55000', 'posted entry cannot be deleted');
select tests.throws(format('update public.journal_entry_lines set debit = 9999 where entry_id = %L', :'je1'), '55000', 'posted lines cannot be updated');
select tests.throws(format('delete from public.journal_entry_lines where entry_id = %L', :'je1'), '55000', 'posted lines cannot be deleted');

select tests.login(:'u_owner', 'aal1', 'owner@acct.test');
select tests.throws(
  format('insert into public.journal_entries (tenant_id, entry_no, entry_date, period_id, description) values (%L, ''JE-X'', current_date, %L, ''direct'')', :'ta', :'period_id'),
  '42501', 'authenticated role cannot insert journal entries directly');

-- ---------------------------------------------------------------------------
-- Reversal
-- ---------------------------------------------------------------------------
select public.reverse_journal_entry(:'je1', current_date, 'Posted by mistake', 'rev-key-1') as rev1 \gset
select tests.ok(:'rev1' is not null, 'reversal posted');
select tests.throws(format('select public.reverse_journal_entry(%L, current_date, ''Again'', null)', :'je1'), '55000', 'entry cannot be reversed twice');
select tests.as_postgres();
select tests.eq((select status::text from public.journal_entries where id = :'je1'), 'reversed', 'original marked reversed');
select tests.eq((select reversed_by_id::text from public.journal_entries where id = :'je1'), :'rev1', 'reversed_by_id linked');
select tests.eq((select reversal_of_id::text from public.journal_entries where id = :'rev1'), :'je1', 'reversal_of_id linked');
select tests.eq((select total_debit::text from public.journal_entries where id = :'rev1'), '1000.5000', 'reversal total equals original');
select tests.eq((select coalesce(sum(l.debit - l.credit), 0)::text from public.journal_entry_lines l join public.chart_of_accounts a on a.id = l.account_id where l.entry_id = :'rev1' and a.system_key = 'cash'), '-1000.5000', 'reversal mirrors cash line');
select tests.throws(format('update public.journal_entries set description = ''x'' where id = %L', :'rev1'), '55000', 'reversal entry is immutable too');

-- Net balances after reversal are zero
select tests.eq((select coalesce(sum(l.debit - l.credit), 0)::text from public.journal_entry_lines l join public.chart_of_accounts a on a.id = l.account_id where l.tenant_id = :'ta' and a.system_key = 'cash'), '0.0000', 'cash nets to zero after reversal');

-- ---------------------------------------------------------------------------
-- Period close / reopen
-- ---------------------------------------------------------------------------
select tests.login(:'u_owner', 'aal1', 'owner@acct.test');
select public.close_accounting_period(:'period_id');
select tests.as_postgres();
select tests.eq((select status::text from public.accounting_periods where id = :'period_id'), 'closed', 'period closed');
select tests.login(:'u_owner', 'aal1', 'owner@acct.test');
select tests.throws(
  format('select public.post_journal_entry(%L, current_date, ''In closed period'', %L::jsonb, ''manual'', null, null, null)', :'ta',
    json_build_array(
      json_build_object('account_id', :'cash_id', 'debit', 25, 'credit', 0),
      json_build_object('account_id', :'rent_id', 'debit', 0, 'credit', 25))::text),
  '55000', 'posting into a closed period rejected');
select tests.throws(format('select public.reopen_accounting_period(%L, null)', :'period_id'), '22023', 'reopen requires a reason');
select public.reopen_accounting_period(:'period_id', 'Correcting entry');
select tests.as_postgres();
select tests.eq((select status::text from public.accounting_periods where id = :'period_id'), 'open', 'period reopened with reason');
select tests.login(:'u_owner', 'aal1', 'owner@acct.test');

-- Draft entry → post through RPC
select tests.as_postgres();
insert into public.journal_entries (tenant_id, entry_no, entry_date, period_id, description, status, created_by)
values (:'ta', 'DRAFT-1', current_date, :'period_id', 'Draft rent accrual', 'draft', :'u_owner') returning id as draft_id \gset
insert into public.journal_entry_lines (tenant_id, entry_id, line_no, account_id, debit, credit, description) values
  (:'ta', :'draft_id', 1, :'rent_id', 75.2500, 0, 'Rent'),
  (:'ta', :'draft_id', 2, :'bank_id', 0, 75.2500, 'Bank');
select tests.login(:'u_owner', 'aal1', 'owner@acct.test');
select tests.eq((select public.post_draft_journal_entry(:'draft_id', 'draft-post-1')::text), :'draft_id', 'draft posted');
select tests.throws(format('select public.post_draft_journal_entry(%L, null)', :'draft_id'), '55000', 'non-draft cannot be posted again');
select tests.as_postgres();
select tests.eq((select status::text from public.journal_entries where id = :'draft_id'), 'posted', 'draft status updated');
select tests.eq((select total_debit::text from public.journal_entries where id = :'draft_id'), '75.2500', 'draft totals computed on posting');
select tests.eq((select posted_by::text from public.journal_entries where id = :'draft_id'), :'u_owner', 'posted_by recorded');

select tests.ok(true, '02 accounting engine');
rollback;
