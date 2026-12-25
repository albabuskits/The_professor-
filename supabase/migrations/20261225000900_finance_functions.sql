-- The Professor — 0009: expenses, transfers, cash closing, bank reconciliation

create or replace function app.account_balance(p_tenant_id uuid, p_account_id uuid, p_as_of date default current_date)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(l.debit - l.credit), 0)::numeric(19, 4)
  from public.journal_entry_lines l
  join public.journal_entries e on e.id = l.entry_id
  where l.tenant_id = p_tenant_id
    and l.account_id = p_account_id
    and e.entry_date <= p_as_of
    and e.status in ('posted', 'reversed');
$$;

-- ---------------------------------------------------------------------------
-- Expense vouchers
-- ---------------------------------------------------------------------------
create or replace function app.confirm_expense_internal(p_expense_id uuid, p_performed_by uuid default null)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_exp public.expenses;
  v_performed_by uuid := coalesce(p_performed_by, auth.uid());
  v_tax_receivable uuid;
  v_lines jsonb;
  v_je uuid;
begin
  select * into v_exp from public.expenses where id = p_expense_id for update;
  if not found then
    raise exception 'expense not found' using errcode = 'P0002';
  end if;
  if v_exp.status = 'void' then
    raise exception 'void expenses cannot be confirmed' using errcode = '55000';
  end if;
  if v_exp.status <> 'draft' then
    return v_exp.id;
  end if;

  v_lines := jsonb_build_array(
    jsonb_build_object('account_id', v_exp.expense_account_id, 'debit', v_exp.amount, 'credit', 0, 'description', v_exp.description),
    jsonb_build_object('account_id', v_exp.payment_account_id, 'debit', 0, 'credit', v_exp.total, 'description', 'Expense payment')
  );
  if v_exp.tax_amount > 0 then
    v_tax_receivable := app.system_account_id(v_exp.tenant_id, 'tax_receivable');
    v_lines := v_lines || jsonb_build_array(
      jsonb_build_object('account_id', v_tax_receivable, 'debit', v_exp.tax_amount, 'credit', 0, 'description', 'Input VAT receivable')
    );
  end if;

  v_je := app.post_journal_entry_internal(
    v_exp.tenant_id, v_exp.expense_date, 'Expense ' || v_exp.expense_no || ': ' || v_exp.description,
    v_lines, 'expense', v_exp.id, 'expense:' || v_exp.id::text || ':journal', v_exp.reference,
    null, v_performed_by
  );

  perform set_config('app.document_posting', 'on', true);
  update public.expenses
    set status = 'confirmed', journal_entry_id = v_je, confirmed_at = now()
    where id = p_expense_id;
  perform set_config('app.document_posting', '', true);

  perform app.record_tenant_audit(
    v_exp.tenant_id, 'expense.confirmed', 'expense', p_expense_id::text,
    jsonb_build_object('status', 'draft'),
    jsonb_build_object('status', 'confirmed', 'total', v_exp.total, 'journal_entry_id', v_je)
  );
  return p_expense_id;
exception
  when others then
    perform set_config('app.document_posting', '', true);
    raise;
end;
$$;

create or replace function public.confirm_expense(p_expense_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant_id uuid;
begin
  select tenant_id into v_tenant_id from public.expenses where id = p_expense_id;
  if not found then
    raise exception 'expense not found' using errcode = 'P0002';
  end if;
  perform app.require_permission(v_tenant_id, 'expenses.manage');
  return app.confirm_expense_internal(p_expense_id, auth.uid());
end;
$$;

-- ---------------------------------------------------------------------------
-- Transfers between cash / bank accounts
-- ---------------------------------------------------------------------------
create or replace function app.confirm_account_transfer_internal(p_transfer_id uuid, p_performed_by uuid default null)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tr public.account_transfers;
  v_performed_by uuid := coalesce(p_performed_by, auth.uid());
  v_lines jsonb;
  v_je uuid;
begin
  select * into v_tr from public.account_transfers where id = p_transfer_id for update;
  if not found then
    raise exception 'account transfer not found' using errcode = 'P0002';
  end if;
  if v_tr.status = 'void' then
    raise exception 'void transfers cannot be confirmed' using errcode = '55000';
  end if;
  if v_tr.status <> 'draft' then
    return v_tr.id;
  end if;

  v_lines := jsonb_build_array(
    jsonb_build_object('account_id', v_tr.to_account_id, 'debit', v_tr.amount, 'credit', 0, 'description', 'Transfer in'),
    jsonb_build_object('account_id', v_tr.from_account_id, 'debit', 0, 'credit', v_tr.amount, 'description', 'Transfer out')
  );

  v_je := app.post_journal_entry_internal(
    v_tr.tenant_id, v_tr.transfer_date,
    coalesce(nullif(btrim(coalesce(v_tr.description, '')), ''), 'Account transfer ' || v_tr.transfer_no),
    v_lines, 'account_transfer', v_tr.id, 'account_transfer:' || v_tr.id::text || ':journal', v_tr.reference,
    null, v_performed_by
  );

  perform set_config('app.document_posting', 'on', true);
  update public.account_transfers
    set status = 'confirmed', journal_entry_id = v_je, confirmed_at = now()
    where id = p_transfer_id;
  perform set_config('app.document_posting', '', true);

  perform app.record_tenant_audit(
    v_tr.tenant_id, 'account_transfer.confirmed', 'account_transfer', p_transfer_id::text,
    jsonb_build_object('status', 'draft'),
    jsonb_build_object('status', 'confirmed', 'amount', v_tr.amount, 'journal_entry_id', v_je)
  );
  return p_transfer_id;
exception
  when others then
    perform set_config('app.document_posting', '', true);
    raise;
end;
$$;

create or replace function public.confirm_account_transfer(p_transfer_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant_id uuid;
begin
  select tenant_id into v_tenant_id from public.account_transfers where id = p_transfer_id;
  if not found then
    raise exception 'account transfer not found' using errcode = 'P0002';
  end if;
  perform app.require_permission(v_tenant_id, 'payments.manage');
  return app.confirm_account_transfer_internal(p_transfer_id, auth.uid());
end;
$$;

-- ---------------------------------------------------------------------------
-- Daily cash closing
-- ---------------------------------------------------------------------------
create or replace function public.close_cash_account(
  p_cash_account_id uuid,
  p_closing_date date,
  p_counted_balance numeric,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cash public.cash_accounts;
  v_performed_by uuid := auth.uid();
  v_expected numeric(19, 4);
  v_difference numeric(19, 4);
  v_je uuid;
  v_closing_id uuid;
  v_diff_account uuid;
  v_lines jsonb;
begin
  select * into v_cash from public.cash_accounts where id = p_cash_account_id for update;
  if not found then
    raise exception 'cash account not found' using errcode = 'P0002';
  end if;
  perform app.require_permission(v_cash.tenant_id, 'payments.manage');
  if p_counted_balance is null or p_counted_balance < 0 then
    raise exception 'counted balance must be zero or greater' using errcode = '22023';
  end if;
  if p_counted_balance <> round(p_counted_balance, 4) then
    raise exception 'counted balance may have at most 4 decimal places' using errcode = '22023';
  end if;
  if exists (
    select 1 from public.cash_closings c
    where c.tenant_id = v_cash.tenant_id and c.cash_account_id = p_cash_account_id and c.closing_date = p_closing_date
  ) then
    raise exception 'cash account "%" is already closed for %', v_cash.name, p_closing_date using errcode = '23505';
  end if;

  v_expected := app.account_balance(v_cash.tenant_id, v_cash.account_id, p_closing_date);
  v_difference := round(p_counted_balance - v_expected, 4);

  if v_difference <> 0 then
    if v_difference < 0 then
      v_diff_account := app.system_account_id(v_cash.tenant_id, 'expense_general');
      v_lines := jsonb_build_array(
        jsonb_build_object('account_id', v_diff_account, 'debit', -v_difference, 'credit', 0, 'description', 'Cash shortage'),
        jsonb_build_object('account_id', v_cash.account_id, 'debit', 0, 'credit', -v_difference, 'description', 'Cash shortage adjustment')
      );
    else
      v_diff_account := app.system_account_id(v_cash.tenant_id, 'other_income');
      v_lines := jsonb_build_array(
        jsonb_build_object('account_id', v_cash.account_id, 'debit', v_difference, 'credit', 0, 'description', 'Cash overage'),
        jsonb_build_object('account_id', v_diff_account, 'debit', 0, 'credit', v_difference, 'description', 'Cash overage income')
      );
    end if;
    v_je := app.post_journal_entry_internal(
      v_cash.tenant_id, p_closing_date,
      'Cash over/short for ' || v_cash.name || ' on ' || p_closing_date,
      v_lines, 'cash_closing', p_cash_account_id,
      'cash_closing:' || p_cash_account_id::text || ':' || p_closing_date::text, null, null, v_performed_by
    );
  end if;

  insert into public.cash_closings (
    tenant_id, cash_account_id, closing_date, expected_balance, counted_balance, difference,
    notes, journal_entry_id, closed_by
  ) values (
    v_cash.tenant_id, p_cash_account_id, p_closing_date, v_expected, p_counted_balance, v_difference,
    p_notes, v_je, v_performed_by
  ) returning id into v_closing_id;

  perform app.record_tenant_audit(
    v_cash.tenant_id, 'cash_account.closed', 'cash_closing', v_closing_id::text, null,
    jsonb_build_object('cash_account_id', p_cash_account_id, 'closing_date', p_closing_date,
                       'expected_balance', v_expected, 'counted_balance', p_counted_balance,
                       'difference', v_difference, 'journal_entry_id', v_je)
  );
  return v_closing_id;
exception
  when others then
    perform set_config('app.document_posting', '', true);
    raise;
end;
$$;

-- ---------------------------------------------------------------------------
-- Bank reconciliation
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

  insert into public.bank_reconciliations (
    tenant_id, bank_account_id, statement_date, statement_balance, book_balance, difference,
    status, notes, created_by, completed_at
  ) values (
    v_bank.tenant_id, p_bank_account_id, p_statement_date, p_statement_balance, v_book,
    round(p_statement_balance - v_book, 4),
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
                       'difference', round(p_statement_balance - v_book, 4), 'completed', p_complete)
  );
  return v_id;
end;
$$;
