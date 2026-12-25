-- The Professor — 0014: financial reporting RPCs (server-side, derived from posted ledger lines)

create or replace function app.assert_report_access(p_tenant_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform app.require_read(p_tenant_id);
  if not (app.has_permission(p_tenant_id, 'accounting.view') or app.has_permission(p_tenant_id, 'reports.view')) then
    raise exception 'permission denied: reports.view' using errcode = '42501';
  end if;
end;
$$;

create or replace function app.trial_balance_json(p_tenant_id uuid, p_from date, p_to date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_rows jsonb;
  v_debit numeric(19, 4);
  v_credit numeric(19, 4);
begin
  select
    coalesce(jsonb_agg(jsonb_build_object(
      'account_id', a.id, 'code', a.code, 'name', a.name, 'name_ar', a.name_ar,
      'account_type', a.account_type, 'debit', t.debit, 'credit', t.credit,
      'balance', (t.debit - t.credit)
    ) order by a.code), '[]'::jsonb),
    coalesce(sum(t.debit), 0)::numeric(19, 4),
    coalesce(sum(t.credit), 0)::numeric(19, 4)
  into v_rows, v_debit, v_credit
  from (
    select l.account_id, sum(l.debit)::numeric(19, 4) as debit, sum(l.credit)::numeric(19, 4) as credit
    from public.journal_entry_lines l
    join public.journal_entries e on e.id = l.entry_id
    where l.tenant_id = p_tenant_id
      and e.status in ('posted', 'reversed')
      and (p_from is null or e.entry_date >= p_from)
      and (p_to is null or e.entry_date <= p_to)
    group by l.account_id
  ) t
  join public.chart_of_accounts a on a.id = t.account_id;

  return jsonb_build_object(
    'from', p_from, 'to', p_to, 'rows', v_rows,
    'total_debit', v_debit, 'total_credit', v_credit, 'balanced', v_debit = v_credit
  );
end;
$$;

create or replace function app.pnl_json(p_tenant_id uuid, p_from date, p_to date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_revenue jsonb;
  v_total_revenue numeric(19, 4);
  v_cogs jsonb;
  v_total_cogs numeric(19, 4);
  v_opex jsonb;
  v_total_opex numeric(19, 4);
  v_gross numeric(19, 4);
  v_net numeric(19, 4);
begin
  select
    coalesce(jsonb_agg(jsonb_build_object('account_id', a.id, 'code', a.code, 'name', a.name, 'name_ar', a.name_ar,
      'subtype', a.subtype, 'amount', acc.amount) order by a.code), '[]'::jsonb),
    coalesce(sum(acc.amount), 0)::numeric(19, 4)
  into v_revenue, v_total_revenue
  from (
    select l.account_id, sum(l.credit - l.debit)::numeric(19, 4) as amount
    from public.journal_entry_lines l
    join public.journal_entries e on e.id = l.entry_id
    join public.chart_of_accounts ca on ca.id = l.account_id
    where l.tenant_id = p_tenant_id and e.status in ('posted', 'reversed')
      and ca.account_type = 'revenue'
      and (p_from is null or e.entry_date >= p_from) and (p_to is null or e.entry_date <= p_to)
    group by l.account_id
  ) acc
  join public.chart_of_accounts a on a.id = acc.account_id;

  select
    coalesce(jsonb_agg(jsonb_build_object('account_id', a.id, 'code', a.code, 'name', a.name, 'name_ar', a.name_ar,
      'amount', acc.amount) order by a.code), '[]'::jsonb),
    coalesce(sum(acc.amount), 0)::numeric(19, 4)
  into v_cogs, v_total_cogs
  from (
    select l.account_id, sum(l.debit - l.credit)::numeric(19, 4) as amount
    from public.journal_entry_lines l
    join public.journal_entries e on e.id = l.entry_id
    join public.chart_of_accounts ca on ca.id = l.account_id
    where l.tenant_id = p_tenant_id and e.status in ('posted', 'reversed')
      and ca.account_type = 'expense' and ca.subtype = 'cost_of_goods_sold'
      and (p_from is null or e.entry_date >= p_from) and (p_to is null or e.entry_date <= p_to)
    group by l.account_id
  ) acc
  join public.chart_of_accounts a on a.id = acc.account_id;

  select
    coalesce(jsonb_agg(jsonb_build_object('account_id', a.id, 'code', a.code, 'name', a.name, 'name_ar', a.name_ar,
      'amount', acc.amount) order by a.code), '[]'::jsonb),
    coalesce(sum(acc.amount), 0)::numeric(19, 4)
  into v_opex, v_total_opex
  from (
    select l.account_id, sum(l.debit - l.credit)::numeric(19, 4) as amount
    from public.journal_entry_lines l
    join public.journal_entries e on e.id = l.entry_id
    join public.chart_of_accounts ca on ca.id = l.account_id
    where l.tenant_id = p_tenant_id and e.status in ('posted', 'reversed')
      and ca.account_type = 'expense' and coalesce(ca.subtype, '') <> 'cost_of_goods_sold'
      and (p_from is null or e.entry_date >= p_from) and (p_to is null or e.entry_date <= p_to)
    group by l.account_id
  ) acc
  join public.chart_of_accounts a on a.id = acc.account_id;

  v_gross := v_total_revenue - v_total_cogs;
  v_net := v_gross - v_total_opex;

  return jsonb_build_object(
    'from', p_from, 'to', p_to,
    'revenue', v_revenue, 'total_revenue', v_total_revenue,
    'cost_of_goods_sold', v_cogs, 'total_cost_of_goods_sold', v_total_cogs,
    'gross_profit', v_gross,
    'operating_expenses', v_opex, 'total_operating_expenses', v_total_opex,
    'net_profit', v_net
  );
end;
$$;

create or replace function app.balance_sheet_json(p_tenant_id uuid, p_as_of date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_assets jsonb;
  v_total_assets numeric(19, 4);
  v_liabilities jsonb;
  v_total_liabilities numeric(19, 4);
  v_equity jsonb;
  v_total_equity_accounts numeric(19, 4);
  v_earnings numeric(19, 4);
  v_total_equity numeric(19, 4);
begin
  select
    coalesce(jsonb_agg(jsonb_build_object('account_id', a.id, 'code', a.code, 'name', a.name, 'name_ar', a.name_ar,
      'subtype', a.subtype, 'balance', acc.balance) order by a.code), '[]'::jsonb),
    coalesce(sum(acc.balance), 0)::numeric(19, 4)
  into v_assets, v_total_assets
  from (
    select l.account_id, sum(l.debit - l.credit)::numeric(19, 4) as balance
    from public.journal_entry_lines l join public.journal_entries e on e.id = l.entry_id
    join public.chart_of_accounts ca on ca.id = l.account_id
    where l.tenant_id = p_tenant_id and e.status in ('posted', 'reversed')
      and e.entry_date <= p_as_of and ca.account_type = 'asset'
    group by l.account_id having sum(l.debit - l.credit) <> 0
  ) acc join public.chart_of_accounts a on a.id = acc.account_id;

  select
    coalesce(jsonb_agg(jsonb_build_object('account_id', a.id, 'code', a.code, 'name', a.name, 'name_ar', a.name_ar,
      'subtype', a.subtype, 'balance', acc.balance) order by a.code), '[]'::jsonb),
    coalesce(sum(acc.balance), 0)::numeric(19, 4)
  into v_liabilities, v_total_liabilities
  from (
    select l.account_id, sum(l.credit - l.debit)::numeric(19, 4) as balance
    from public.journal_entry_lines l join public.journal_entries e on e.id = l.entry_id
    join public.chart_of_accounts ca on ca.id = l.account_id
    where l.tenant_id = p_tenant_id and e.status in ('posted', 'reversed')
      and e.entry_date <= p_as_of and ca.account_type = 'liability'
    group by l.account_id having sum(l.credit - l.debit) <> 0
  ) acc join public.chart_of_accounts a on a.id = acc.account_id;

  select
    coalesce(jsonb_agg(jsonb_build_object('account_id', a.id, 'code', a.code, 'name', a.name, 'name_ar', a.name_ar,
      'subtype', a.subtype, 'balance', acc.balance) order by a.code), '[]'::jsonb),
    coalesce(sum(acc.balance), 0)::numeric(19, 4)
  into v_equity, v_total_equity_accounts
  from (
    select l.account_id, sum(l.credit - l.debit)::numeric(19, 4) as balance
    from public.journal_entry_lines l join public.journal_entries e on e.id = l.entry_id
    join public.chart_of_accounts ca on ca.id = l.account_id
    where l.tenant_id = p_tenant_id and e.status in ('posted', 'reversed')
      and e.entry_date <= p_as_of and ca.account_type = 'equity'
    group by l.account_id having sum(l.credit - l.debit) <> 0
  ) acc join public.chart_of_accounts a on a.id = acc.account_id;

  -- Revenue less expenses not yet closed to retained earnings.
  -- Revenue accounts carry credit balances and expense accounts carry debit
  -- balances, so (credit - debit) is positive for profit and negative for losses.
  select
    coalesce(sum(l.credit - l.debit), 0)::numeric(19, 4)
  into v_earnings
  from public.journal_entry_lines l
  join public.journal_entries e on e.id = l.entry_id
  join public.chart_of_accounts ca on ca.id = l.account_id
  where l.tenant_id = p_tenant_id and e.status in ('posted', 'reversed')
    and e.entry_date <= p_as_of and ca.account_type in ('revenue', 'expense');

  v_total_equity := v_total_equity_accounts + v_earnings;
  return jsonb_build_object(
    'as_of', p_as_of,
    'assets', v_assets, 'total_assets', v_total_assets,
    'liabilities', v_liabilities, 'total_liabilities', v_total_liabilities,
    'equity', v_equity, 'current_earnings', v_earnings,
    'total_equity', v_total_equity,
    'total_liabilities_and_equity', v_total_liabilities + v_total_equity,
    'balanced', v_total_assets = v_total_liabilities + v_total_equity
  );
end;
$$;

create or replace function public.get_trial_balance(p_tenant_id uuid, p_from date default null, p_to date default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform app.assert_report_access(p_tenant_id);
  return app.trial_balance_json(p_tenant_id, p_from, p_to);
end;
$$;

create or replace function public.get_profit_and_loss(p_tenant_id uuid, p_from date, p_to date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform app.assert_report_access(p_tenant_id);
  return app.pnl_json(p_tenant_id, p_from, p_to);
end;
$$;

create or replace function public.get_balance_sheet(p_tenant_id uuid, p_as_of date default current_date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform app.assert_report_access(p_tenant_id);
  return app.balance_sheet_json(p_tenant_id, p_as_of);
end;
$$;

create or replace function public.get_general_ledger(
  p_tenant_id uuid,
  p_account_id uuid,
  p_from date default null,
  p_to date default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_opening numeric(19, 4);
  v_lines jsonb;
  v_account public.chart_of_accounts;
begin
  perform app.assert_report_access(p_tenant_id);
  select * into v_account from public.chart_of_accounts where id = p_account_id and tenant_id = p_tenant_id;
  if not found then
    raise exception 'account not found' using errcode = 'P0002';
  end if;
  select coalesce(sum(l.debit - l.credit), 0)::numeric(19, 4) into v_opening
  from public.journal_entry_lines l join public.journal_entries e on e.id = l.entry_id
  where l.tenant_id = p_tenant_id and l.account_id = p_account_id
    and e.status in ('posted', 'reversed') and (p_from is null or e.entry_date < p_from);

  select coalesce(jsonb_agg(row_to_json(x) order by x.entry_date, x.entry_no, x.line_no), '[]'::jsonb) into v_lines
  from (
    select e.entry_date, e.entry_no, e.description as entry_description, e.reference, e.source_type, e.source_id,
           l.line_no, l.description, l.debit, l.credit,
           v_opening + sum(l.debit - l.credit) over (order by e.entry_date, e.entry_no, l.line_no
               rows between unbounded preceding and current row) as running_balance
    from public.journal_entry_lines l join public.journal_entries e on e.id = l.entry_id
    where l.tenant_id = p_tenant_id and l.account_id = p_account_id
      and e.status in ('posted', 'reversed')
      and (p_from is null or e.entry_date >= p_from) and (p_to is null or e.entry_date <= p_to)
  ) x;

  return jsonb_build_object(
    'account', jsonb_build_object('id', v_account.id, 'code', v_account.code, 'name', v_account.name, 'name_ar', v_account.name_ar),
    'from', p_from, 'to', p_to, 'opening_balance', v_opening, 'lines', v_lines
  );
end;
$$;

create or replace function public.get_party_statement(
  p_party_type text,
  p_party_id uuid,
  p_from date default null,
  p_to date default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_tenant_id uuid;
  v_name text;
  v_opening numeric(19, 4);
  v_lines jsonb;
begin
  if p_party_type = 'customer' then
    select tenant_id, name into v_tenant_id, v_name from public.customers where id = p_party_id;
  elsif p_party_type = 'supplier' then
    select tenant_id, name into v_tenant_id, v_name from public.suppliers where id = p_party_id;
  else
    raise exception 'party type must be customer or supplier' using errcode = '22023';
  end if;
  if v_tenant_id is null then
    raise exception 'party not found' using errcode = 'P0002';
  end if;
  perform app.assert_report_access(v_tenant_id);

  select coalesce(sum(l.debit - l.credit), 0)::numeric(19, 4) into v_opening
  from public.journal_entry_lines l join public.journal_entries e on e.id = l.entry_id
  where l.tenant_id = v_tenant_id and l.party_type = p_party_type and l.party_id = p_party_id
    and e.status in ('posted', 'reversed') and (p_from is null or e.entry_date < p_from);

  select coalesce(jsonb_agg(row_to_json(x) order by x.entry_date, x.entry_no, x.line_no), '[]'::jsonb) into v_lines
  from (
    select e.entry_date, e.entry_no, l.line_no, e.description as entry_description, e.reference, e.source_type,
           l.debit, l.credit,
           v_opening + sum(l.debit - l.credit) over (order by e.entry_date, e.entry_no, l.line_no
             rows between unbounded preceding and current row) as running_balance
    from public.journal_entry_lines l join public.journal_entries e on e.id = l.entry_id
    where l.tenant_id = v_tenant_id and l.party_type = p_party_type and l.party_id = p_party_id
      and e.status in ('posted', 'reversed')
      and (p_from is null or e.entry_date >= p_from) and (p_to is null or e.entry_date <= p_to)
  ) x;

  return jsonb_build_object(
    'party_type', p_party_type, 'party_id', p_party_id, 'party_name', v_name,
    'from', p_from, 'to', p_to, 'opening_balance', v_opening, 'lines', v_lines,
    'closing_balance', v_opening + coalesce((
      select sum(l.debit - l.credit) from public.journal_entry_lines l join public.journal_entries e on e.id = l.entry_id
      where l.tenant_id = v_tenant_id and l.party_type = p_party_type and l.party_id = p_party_id
        and e.status in ('posted', 'reversed')
        and (p_from is null or e.entry_date >= p_from) and (p_to is null or e.entry_date <= p_to)
    ), 0)
  );
end;
$$;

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
    select to_char(invoice_date, 'YYYY-MM') as period, sum(total) as sales, 0::numeric as returns
    from public.sales_invoices
    where tenant_id = p_tenant_id and status in ('confirmed', 'partially_paid', 'paid')
      and invoice_date between p_from and p_to group by 1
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

create or replace function public.get_dashboard(p_tenant_id uuid, p_from date, p_to date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform app.assert_report_access(p_tenant_id);
  if p_from is null or p_to is null or p_to < p_from then
    raise exception 'a valid date range is required' using errcode = '22023';
  end if;
  return app.dashboard_json(p_tenant_id, p_from, p_to);
end;
$$;
