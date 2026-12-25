-- The Professor — 0012: additional sync operation handlers

create or replace function app.sync_create_payment(
  p_tenant_id uuid,
  p_party text,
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
  v_payment_id uuid;
  v_row public.payments;
begin
  begin
    v_payment_id := coalesce(nullif(p_payload ->> 'id', '')::uuid, gen_random_uuid());
  exception when others then
    raise exception 'a valid payment id is required' using errcode = '22023';
  end;

  if p_party = 'customer' then
    v_payment_id := app.record_customer_payment_internal(
      p_tenant_id,
      (p_payload ->> 'customer_id')::uuid,
      (p_payload ->> 'amount')::numeric,
      (p_payload ->> 'account_id')::uuid,
      coalesce((p_payload ->> 'payment_date')::date, current_date),
      nullif(p_payload ->> 'sales_invoice_id', '')::uuid,
      coalesce(p_payload ->> 'method', 'cash'),
      p_payload ->> 'reference',
      p_payload ->> 'notes',
      'sync:' || p_idem_key,
      v_payment_id,
      p_user
    );
  elsif p_party = 'supplier' then
    v_payment_id := app.record_supplier_payment_internal(
      p_tenant_id,
      (p_payload ->> 'supplier_id')::uuid,
      (p_payload ->> 'amount')::numeric,
      (p_payload ->> 'account_id')::uuid,
      coalesce((p_payload ->> 'payment_date')::date, current_date),
      nullif(p_payload ->> 'purchase_invoice_id', '')::uuid,
      coalesce(p_payload ->> 'method', 'cash'),
      p_payload ->> 'reference',
      p_payload ->> 'notes',
      'sync:' || p_idem_key,
      v_payment_id,
      p_user
    );
  else
    raise exception 'unsupported party type' using errcode = '22023';
  end if;

  select * into v_row from public.payments where id = v_payment_id;
  return jsonb_build_object('ok', true, 'result', jsonb_build_object(
    'id', v_row.id, 'payment_id', v_row.id, 'payment_no', v_row.payment_no,
    'payment_type', v_row.payment_type, 'party_id', v_row.party_id,
    'sales_invoice_id', v_row.sales_invoice_id, 'purchase_invoice_id', v_row.purchase_invoice_id,
    'amount', v_row.amount, 'payment_date', v_row.payment_date, 'method', v_row.method,
    'journal_entry_id', v_row.journal_entry_id,
    'invoice', case
      when v_row.sales_invoice_id is not null then app.sales_invoice_summary(v_row.sales_invoice_id)
      when v_row.purchase_invoice_id is not null then app.purchase_invoice_summary(v_row.purchase_invoice_id)
    end
  ));
end;
$$;

create or replace function app.expense_summary(p_expense_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', e.id, 'expense_id', e.id, 'expense_no', e.expense_no, 'expense_date', e.expense_date,
    'status', e.status, 'amount', e.amount, 'tax_amount', e.tax_amount, 'total', e.total,
    'description', e.description, 'journal_entry_id', e.journal_entry_id, 'updated_at', e.updated_at
  ) from public.expenses e where e.id = p_expense_id;
$$;

create or replace function app.sync_confirm_expense(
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
  v_existing public.expenses;
begin
  begin
    v_id := coalesce(nullif(p_payload ->> 'id', '')::uuid, gen_random_uuid());
  exception when others then
    raise exception 'a valid expense id is required' using errcode = '22023';
  end;

  select * into v_existing from public.expenses where id = v_id;
  if found then
    if v_existing.tenant_id <> p_tenant_id then
      return jsonb_build_object('ok', false, 'conflict', true, 'error_code', 'ID_COLLISION',
        'error_message', 'expense id belongs to another business');
    end if;
    if v_existing.status = 'confirmed' then
      return jsonb_build_object('ok', true, 'duplicate', true, 'result', app.expense_summary(v_id));
    end if;
    if v_existing.status = 'void' then
      raise exception 'void expenses cannot be confirmed' using errcode = '55000';
    end if;
  else
    insert into public.expenses (
      id, tenant_id, branch_id, expense_no, expense_date, expense_account_id, payment_account_id,
      amount, tax_amount, total, description, payee, reference, created_by
    ) values (
      v_id, p_tenant_id, nullif(p_payload ->> 'branch_id', '')::uuid, '',
      coalesce((p_payload ->> 'expense_date')::date, current_date),
      (p_payload ->> 'expense_account_id')::uuid,
      (p_payload ->> 'payment_account_id')::uuid,
      (p_payload ->> 'amount')::numeric,
      coalesce((p_payload ->> 'tax_amount')::numeric, 0),
      coalesce((p_payload ->> 'amount')::numeric, 0) + coalesce((p_payload ->> 'tax_amount')::numeric, 0),
      p_payload ->> 'description', p_payload ->> 'payee', p_payload ->> 'reference', p_user
    );
  end if;

  perform app.confirm_expense_internal(v_id, p_user);
  return jsonb_build_object('ok', true, 'result', app.expense_summary(v_id));
end;
$$;

create or replace function app.sync_confirm_account_transfer(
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
  v_tr public.account_transfers;
begin
  begin
    v_id := coalesce(nullif(p_payload ->> 'id', '')::uuid, gen_random_uuid());
  exception when others then
    raise exception 'a valid transfer id is required' using errcode = '22023';
  end;

  select * into v_tr from public.account_transfers where id = v_id;
  if found then
    if v_tr.tenant_id <> p_tenant_id then
      return jsonb_build_object('ok', false, 'conflict', true, 'error_code', 'ID_COLLISION',
        'error_message', 'transfer id belongs to another business');
    end if;
    if v_tr.status = 'confirmed' then
      return jsonb_build_object('ok', true, 'duplicate', true, 'result', jsonb_build_object(
        'id', v_tr.id, 'transfer_id', v_tr.id, 'transfer_no', v_tr.transfer_no, 'status', v_tr.status,
        'amount', v_tr.amount, 'journal_entry_id', v_tr.journal_entry_id
      ));
    end if;
    if v_tr.status = 'void' then
      raise exception 'void transfers cannot be confirmed' using errcode = '55000';
    end if;
  else
    insert into public.account_transfers (
      id, tenant_id, transfer_no, from_account_id, to_account_id, amount, transfer_date,
      description, reference, created_by
    ) values (
      v_id, p_tenant_id, '', (p_payload ->> 'from_account_id')::uuid, (p_payload ->> 'to_account_id')::uuid,
      (p_payload ->> 'amount')::numeric,
      coalesce((p_payload ->> 'transfer_date')::date, current_date),
      p_payload ->> 'description', p_payload ->> 'reference', p_user
    );
  end if;

  perform app.confirm_account_transfer_internal(v_id, p_user);
  select * into v_tr from public.account_transfers where id = v_id;
  return jsonb_build_object('ok', true, 'result', jsonb_build_object(
    'id', v_tr.id, 'transfer_id', v_tr.id, 'transfer_no', v_tr.transfer_no, 'status', v_tr.status,
    'amount', v_tr.amount, 'transfer_date', v_tr.transfer_date, 'journal_entry_id', v_tr.journal_entry_id
  ));
end;
$$;

create or replace function app.sync_post_journal_entry(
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
  v_id uuid;
begin
  begin
    v_id := coalesce(nullif(p_payload ->> 'id', '')::uuid, gen_random_uuid());
  exception when others then
    raise exception 'a valid entry id is required' using errcode = '22023';
  end;

  v_id := app.post_journal_entry_internal(
    p_tenant_id,
    coalesce((p_payload ->> 'entry_date')::date, current_date),
    p_payload ->> 'description',
    p_payload -> 'lines',
    coalesce(nullif(p_payload ->> 'source_type', ''), 'manual'),
    nullif(p_payload ->> 'source_id', '')::uuid,
    'sync:' || p_idem_key,
    p_payload ->> 'reference',
    v_id,
    p_user
  );

  return jsonb_build_object('ok', true, 'result', jsonb_build_object(
    'id', v_id, 'entry_id', v_id,
    'entry_no', (select entry_no from public.journal_entries where id = v_id)
  ));
end;
$$;
