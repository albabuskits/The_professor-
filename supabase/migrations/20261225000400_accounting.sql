-- The Professor — 0004: double-entry accounting engine
-- Every posted journal entry is balanced, period-locked, traceable, idempotent
-- and immutable. Corrections are made exclusively through reversal entries.

create type public.account_type as enum ('asset', 'liability', 'equity', 'revenue', 'expense');
create type public.period_status as enum ('open', 'closed');
create type public.entry_status as enum ('draft', 'posted', 'reversed');

-- ---------------------------------------------------------------------------
-- Fiscal years and accounting periods
-- ---------------------------------------------------------------------------
create table public.fiscal_years (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  name text not null,
  start_date date not null,
  end_date date not null,
  status text not null default 'open' check (status in ('open', 'closed')),
  closed_at timestamptz,
  closed_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, name),
  constraint fiscal_years_dates_valid check (end_date >= start_date)
);

create index fiscal_years_tenant_idx on public.fiscal_years (tenant_id, start_date desc);

create trigger fiscal_years_set_updated_at
  before update on public.fiscal_years
  for each row execute function app.set_updated_at();

create or replace function app.fiscal_year_no_overlap()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (
    select 1 from public.fiscal_years fy
    where fy.tenant_id = new.tenant_id
      and fy.id <> new.id
      and daterange(fy.start_date, fy.end_date, '[]') && daterange(new.start_date, new.end_date, '[]')
  ) then
    raise exception 'fiscal year dates overlap an existing fiscal year' using errcode = '23P01';
  end if;
  return new;
end;
$$;

create trigger fiscal_years_no_overlap
  before insert or update on public.fiscal_years
  for each row execute function app.fiscal_year_no_overlap();

create table public.accounting_periods (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  fiscal_year_id uuid not null references public.fiscal_years (id) on delete cascade,
  name text not null,
  start_date date not null,
  end_date date not null,
  status public.period_status not null default 'open',
  closed_at timestamptz,
  closed_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (fiscal_year_id, start_date),
  constraint accounting_periods_dates_valid check (end_date >= start_date)
);

create index accounting_periods_tenant_idx on public.accounting_periods (tenant_id, start_date, end_date);

create trigger accounting_periods_set_updated_at
  before update on public.accounting_periods
  for each row execute function app.set_updated_at();

-- ---------------------------------------------------------------------------
-- Chart of accounts and cost centers
-- ---------------------------------------------------------------------------
create table public.chart_of_accounts (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  code text not null check (code ~ '^[0-9A-Za-z._-]{1,20}$'),
  name text not null,
  name_ar text not null default '',
  account_type public.account_type not null,
  subtype text,
  system_key text,
  parent_id uuid references public.chart_of_accounts (id) on delete restrict,
  is_group boolean not null default false,
  is_system boolean not null default false,
  is_active boolean not null default true,
  currency text,
  description text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, code)
);

create unique index chart_of_accounts_system_key_unique
  on public.chart_of_accounts (tenant_id, system_key) where system_key is not null;
create index chart_of_accounts_tenant_type_idx on public.chart_of_accounts (tenant_id, account_type);

create trigger chart_of_accounts_set_updated_at
  before update on public.chart_of_accounts
  for each row execute function app.set_updated_at();

create table public.cost_centers (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  code text not null,
  name text not null,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, code)
);

create trigger cost_centers_set_updated_at
  before update on public.cost_centers
  for each row execute function app.set_updated_at();

-- ---------------------------------------------------------------------------
-- Document sequences
-- ---------------------------------------------------------------------------
create table public.document_sequences (
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  doc_type text not null,
  prefix text not null default '',
  next_number bigint not null default 1 check (next_number >= 1),
  padding integer not null default 5 check (padding between 1 and 12),
  updated_at timestamptz not null default now(),
  primary key (tenant_id, doc_type)
);

create or replace function app.next_document_number(
  p_tenant_id uuid,
  p_doc_type text,
  p_prefix text default '',
  p_padding integer default 5
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_number bigint;
  v_result text;
begin
  insert into public.document_sequences (tenant_id, doc_type, prefix, next_number, padding)
  values (p_tenant_id, p_doc_type, coalesce(p_prefix, ''), 2, coalesce(p_padding, 5))
  on conflict (tenant_id, doc_type)
  do update set next_number = public.document_sequences.next_number + 1, updated_at = now()
  returning next_number - 1 into v_number;

  select s.prefix || lpad(v_number::text, s.padding, '0')
  into v_result
  from public.document_sequences s
  where s.tenant_id = p_tenant_id and s.doc_type = p_doc_type;

  return v_result;
end;
$$;

-- ---------------------------------------------------------------------------
-- Journal entries and lines
-- ---------------------------------------------------------------------------
create table public.journal_entries (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  entry_no text not null,
  entry_date date not null,
  period_id uuid not null references public.accounting_periods (id) on delete restrict,
  description text not null check (length(btrim(description)) > 0),
  reference text,
  source_type text not null default 'manual',
  source_id uuid,
  status public.entry_status not null default 'draft',
  idempotency_key text,
  request_hash text,
  total_debit numeric(19, 4) not null default 0 check (total_debit >= 0),
  total_credit numeric(19, 4) not null default 0 check (total_credit >= 0),
  currency text,
  exchange_rate numeric(19, 6) not null default 1 check (exchange_rate > 0),
  reversal_of_id uuid references public.journal_entries (id) on delete restrict,
  reversed_by_id uuid references public.journal_entries (id) on delete restrict,
  posted_at timestamptz,
  posted_by uuid references auth.users (id) on delete set null,
  created_by uuid references auth.users (id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, entry_no),
  constraint journal_entries_balanced check (total_debit = total_credit),
  constraint journal_entries_draft_unposted check (status <> 'draft' or (posted_at is null and posted_by is null))
);

create unique index journal_entries_idempotency_unique
  on public.journal_entries (tenant_id, idempotency_key) where idempotency_key is not null;
create unique index journal_entries_reversal_unique
  on public.journal_entries (reversal_of_id) where reversal_of_id is not null;
create index journal_entries_tenant_date_idx on public.journal_entries (tenant_id, entry_date desc);
create index journal_entries_tenant_status_idx on public.journal_entries (tenant_id, status);
create index journal_entries_source_idx on public.journal_entries (tenant_id, source_type, source_id);
create index journal_entries_period_idx on public.journal_entries (period_id);

create trigger journal_entries_set_updated_at
  before update on public.journal_entries
  for each row execute function app.set_updated_at();

create table public.journal_entry_lines (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  entry_id uuid not null references public.journal_entries (id) on delete cascade,
  line_no integer not null check (line_no > 0),
  account_id uuid not null references public.chart_of_accounts (id) on delete restrict,
  description text,
  debit numeric(19, 4) not null default 0 check (debit >= 0),
  credit numeric(19, 4) not null default 0 check (credit >= 0),
  cost_center_id uuid references public.cost_centers (id) on delete set null,
  party_type text check (party_type in ('customer', 'supplier')),
  party_id uuid,
  created_at timestamptz not null default now(),
  constraint journal_entry_lines_one_side check (
    (debit > 0 and credit = 0) or (credit > 0 and debit = 0)
  ),
  unique (entry_id, line_no)
);

create index journal_entry_lines_entry_idx on public.journal_entry_lines (entry_id);
create index journal_entry_lines_account_idx on public.journal_entry_lines (tenant_id, account_id);
create index journal_entry_lines_party_idx on public.journal_entry_lines (tenant_id, party_type, party_id);

-- ---------------------------------------------------------------------------
-- Period resolution (auto-creates monthly periods inside an existing fiscal year)
-- ---------------------------------------------------------------------------
create or replace function app.resolve_period(p_tenant_id uuid, p_date date, p_create boolean default true)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_period_id uuid;
  v_fy public.fiscal_years;
  v_start date;
  v_end date;
begin
  select p.id into v_period_id
  from public.accounting_periods p
  where p.tenant_id = p_tenant_id
    and p.start_date <= p_date
    and p.end_date >= p_date
  order by p.start_date desc
  limit 1;

  if v_period_id is not null then
    return v_period_id;
  end if;

  if not p_create then
    raise exception 'no accounting period covers % for this business', p_date using errcode = 'P0002';
  end if;

  select * into v_fy
  from public.fiscal_years fy
  where fy.tenant_id = p_tenant_id
    and fy.start_date <= p_date
    and fy.end_date >= p_date
    and fy.status = 'open'
  limit 1;

  if not found then
    raise exception 'no open fiscal year covers %; create a fiscal year first', p_date using errcode = 'P0002';
  end if;

  v_start := greatest(date_trunc('month', p_date)::date, v_fy.start_date);
  v_end := least((date_trunc('month', p_date) + interval '1 month - 1 day')::date, v_fy.end_date);

  insert into public.accounting_periods (tenant_id, fiscal_year_id, name, start_date, end_date, status)
  values (p_tenant_id, v_fy.id, to_char(p_date, 'YYYY-MM'), v_start, v_end, 'open')
  on conflict (fiscal_year_id, start_date) do nothing;

  select p.id into v_period_id
  from public.accounting_periods p
  where p.fiscal_year_id = v_fy.id and p.start_date = v_start;

  return v_period_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- Immutability and integrity triggers
-- ---------------------------------------------------------------------------
create or replace function app.journal_entry_before_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status <> 'draft' and coalesce(current_setting('app.posting_entry', true), '') <> 'on' then
    raise exception 'journal entries must be posted through the posting functions'
      using errcode = '42501';
  end if;

  if new.entry_no is null or btrim(new.entry_no) = '' then
    new.entry_no := app.next_document_number(new.tenant_id, 'journal_entry', 'JE-', 6);
  end if;

  if new.currency is null then
    select t.base_currency into new.currency from public.tenants t where t.id = new.tenant_id;
  end if;

  if new.period_id is null then
    new.period_id := app.resolve_period(new.tenant_id, new.entry_date, true);
  end if;

  if new.created_by is null then
    new.created_by := auth.uid();
  end if;

  if new.status = 'draft' then
    new.total_debit := 0;
    new.total_credit := 0;
    new.posted_at := null;
    new.posted_by := null;
  end if;

  return new;
end;
$$;

create trigger journal_entries_before_insert
  before insert on public.journal_entries
  for each row execute function app.journal_entry_before_insert();

create or replace function app.journal_entry_before_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.status = 'draft' then
    if new.status = 'posted' then
      if coalesce(current_setting('app.posting_entry', true), '') <> old.id::text then
        raise exception 'journal entries must be posted through the posting functions'
          using errcode = '42501';
      end if;
      return new;
    elsif new.status = 'draft' then
      if new.tenant_id <> old.tenant_id then
        raise exception 'cannot change the tenant of a journal entry' using errcode = '55000';
      end if;
      return new;
    else
      raise exception 'invalid status transition from draft to %', new.status using errcode = '55000';
    end if;
  end if;

  if old.status = 'posted' and new.status = 'reversed' and new.reversed_by_id is not null then
    if coalesce(current_setting('app.reversing_entry', true), '') <> old.id::text then
      raise exception 'journal entries can only be reversed through the reversal function'
        using errcode = '42501';
    end if;
    if (new.tenant_id, new.entry_no, new.entry_date, new.period_id, new.description, new.reference,
        new.source_type, new.source_id, new.idempotency_key, new.request_hash, new.total_debit,
        new.total_credit, new.currency, new.exchange_rate, new.reversal_of_id, new.posted_at,
        new.posted_by, new.created_by, new.created_at)
       is distinct from
       (old.tenant_id, old.entry_no, old.entry_date, old.period_id, old.description, old.reference,
        old.source_type, old.source_id, old.idempotency_key, old.request_hash, old.total_debit,
        old.total_credit, old.currency, old.exchange_rate, old.reversal_of_id, old.posted_at,
        old.posted_by, old.created_by, old.created_at) then
      raise exception 'only the reversal reference may be set on a posted journal entry'
        using errcode = '55000';
    end if;
    return new;
  end if;

  raise exception 'posted and reversed journal entries are immutable; create a reversal entry instead'
    using errcode = '55000';
end;
$$;

create trigger journal_entries_before_update
  before update on public.journal_entries
  for each row execute function app.journal_entry_before_update();

create or replace function app.journal_entry_before_delete()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.status <> 'draft' then
    raise exception 'posted and reversed journal entries cannot be deleted; create a reversal entry instead'
      using errcode = '55000';
  end if;
  return old;
end;
$$;

create trigger journal_entries_before_delete
  before delete on public.journal_entries
  for each row execute function app.journal_entry_before_delete();

create or replace function app.journal_line_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_entry record;
  v_account record;
begin
  if tg_op = 'DELETE' then
    select je.id, je.status into v_entry from public.journal_entries je where je.id = old.entry_id;
    if found and v_entry.status <> 'draft'
       and coalesce(current_setting('app.posting_entry', true), '') <> v_entry.id::text then
      raise exception 'lines of posted journal entries are immutable' using errcode = '55000';
    end if;
    return old;
  end if;

  select je.id, je.tenant_id, je.status into v_entry
  from public.journal_entries je where je.id = new.entry_id;
  if not found then
    raise exception 'journal entry % does not exist', new.entry_id using errcode = '23503';
  end if;
  if v_entry.tenant_id <> new.tenant_id then
    raise exception 'journal line tenant must match its journal entry' using errcode = '23514';
  end if;
  if v_entry.status <> 'draft'
     and coalesce(current_setting('app.posting_entry', true), '') <> v_entry.id::text then
    raise exception 'lines of posted journal entries are immutable' using errcode = '55000';
  end if;

  select ca.id, ca.tenant_id, ca.is_group, ca.is_active into v_account
  from public.chart_of_accounts ca where ca.id = new.account_id;
  if not found or v_account.tenant_id <> v_entry.tenant_id then
    raise exception 'account % does not belong to this business', new.account_id using errcode = '23514';
  end if;
  if v_account.is_group then
    raise exception 'postings to group accounts are not allowed' using errcode = '23514';
  end if;
  if not v_account.is_active then
    raise exception 'account % is inactive', new.account_id using errcode = '23514';
  end if;

  return new;
end;
$$;

create trigger journal_entry_lines_guard
  before insert or update or delete on public.journal_entry_lines
  for each row execute function app.journal_line_guard();

-- ---------------------------------------------------------------------------
-- Internal posting engine (no auth checks; callers MUST authorize first)
-- ---------------------------------------------------------------------------
create or replace function app.post_journal_entry_internal(
  p_tenant_id uuid,
  p_entry_date date,
  p_description text,
  p_lines jsonb,
  p_source_type text default 'manual',
  p_source_id uuid default null,
  p_idempotency_key text default null,
  p_reference text default null,
  p_entry_id uuid default null,
  p_posted_by uuid default null,
  p_reversal_of_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant public.tenants;
  v_entry_id uuid;
  v_existing public.journal_entries;
  v_period public.accounting_periods;
  v_period_id uuid;
  v_total_debit numeric(19, 4) := 0;
  v_total_credit numeric(19, 4) := 0;
  v_line jsonb;
  v_line_no integer := 0;
  v_debit numeric;
  v_credit numeric;
  v_account public.chart_of_accounts;
  v_entry_no text;
  v_hash text;
  v_norm_lines jsonb := '[]'::jsonb;
  v_ordinality integer;
begin
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' then
    raise exception 'journal lines must be a JSON array' using errcode = '22023';
  end if;
  if jsonb_array_length(p_lines) < 2 then
    raise exception 'a journal entry needs at least two lines' using errcode = '23514';
  end if;
  if p_description is null or length(btrim(p_description)) = 0 then
    raise exception 'journal description is required' using errcode = '22023';
  end if;

  select * into v_tenant from public.tenants where id = p_tenant_id;
  if not found then
    raise exception 'tenant % not found', p_tenant_id using errcode = 'P0002';
  end if;

  -- Validate and normalise lines.
  for v_line, v_ordinality in
    select value, ordinality from jsonb_array_elements(p_lines) with ordinality
  loop
    v_line_no := v_line_no + 1;
    begin
      v_debit := coalesce(nullif(v_line ->> 'debit', ''), '0')::numeric;
      v_credit := coalesce(nullif(v_line ->> 'credit', ''), '0')::numeric;
    exception
      when others then
        raise exception 'line %: debit and credit must be valid numbers', v_line_no using errcode = '22023';
    end;

    if v_debit <> round(v_debit, 4) or v_credit <> round(v_credit, 4) then
      raise exception 'line %: amounts may have at most 4 decimal places', v_line_no using errcode = '22023';
    end if;
    if v_debit < 0 or v_credit < 0 then
      raise exception 'line %: debits and credits cannot be negative', v_line_no using errcode = '23514';
    end if;
    if not ((v_debit > 0 and v_credit = 0) or (v_credit > 0 and v_debit = 0)) then
      raise exception 'line %: exactly one of debit or credit must be positive', v_line_no using errcode = '23514';
    end if;
    if v_debit >= 1e14 or v_credit >= 1e14 then
      raise exception 'line %: amount exceeds the supported range', v_line_no using errcode = '22003';
    end if;

    select * into v_account from public.chart_of_accounts
    where id = (v_line ->> 'account_id')::uuid and tenant_id = p_tenant_id;
    if not found then
      raise exception 'line %: account not found in this business', v_line_no using errcode = '23503';
    end if;
    if v_account.is_group then
      raise exception 'line %: account % is a group account and cannot be posted to', v_line_no, v_account.code
        using errcode = '23514';
    end if;
    if not v_account.is_active then
      raise exception 'line %: account % is inactive', v_line_no, v_account.code using errcode = '23514';
    end if;

    v_total_debit := v_total_debit + v_debit;
    v_total_credit := v_total_credit + v_credit;

    v_norm_lines := v_norm_lines || jsonb_build_array(jsonb_build_object(
      'line_no', v_line_no,
      'account_id', v_line ->> 'account_id',
      'debit', v_debit::text,
      'credit', v_credit::text,
      'description', v_line ->> 'description',
      'cost_center_id', nullif(v_line ->> 'cost_center_id', ''),
      'party_type', nullif(v_line ->> 'party_type', ''),
      'party_id', nullif(v_line ->> 'party_id', '')
    ));
  end loop;

  if v_total_debit <> v_total_credit then
    raise exception 'journal entry is not balanced: total debit % <> total credit %', v_total_debit, v_total_credit
      using errcode = '23514';
  end if;
  if v_total_debit = 0 then
    raise exception 'journal entry total must be greater than zero' using errcode = '23514';
  end if;

  v_hash := md5(jsonb_build_object(
    'tenant_id', p_tenant_id,
    'entry_date', p_entry_date,
    'description', p_description,
    'source_type', coalesce(p_source_type, 'manual'),
    'source_id', p_source_id,
    'reference', p_reference,
    'lines', v_norm_lines
  )::text);

  -- Idempotency: same key + same payload returns the existing entry; same key
  -- with a different payload is a conflict and is never silently applied.
  if p_idempotency_key is not null then
    select * into v_existing
    from public.journal_entries je
    where je.tenant_id = p_tenant_id and je.idempotency_key = p_idempotency_key;
    if found then
      if v_existing.request_hash is distinct from v_hash then
        raise exception 'idempotency key % was already used with a different payload', p_idempotency_key
          using errcode = '23505';
      end if;
      return v_existing.id;
    end if;
  end if;

  -- Period lock: resolve (auto-creating the monthly period) and verify it is open.
  v_period_id := app.resolve_period(p_tenant_id, p_entry_date, true);
  select * into v_period from public.accounting_periods where id = v_period_id;
  if v_period.status <> 'open' then
    raise exception 'accounting period % is closed; posting on % is not allowed', v_period.name, p_entry_date
      using errcode = '55000';
  end if;

  v_entry_no := app.next_document_number(p_tenant_id, 'journal_entry', 'JE-', 6);

  perform set_config('app.posting_entry', 'on', true);

  insert into public.journal_entries (
    id, tenant_id, entry_no, entry_date, period_id, description, reference,
    source_type, source_id, status, idempotency_key, request_hash,
    total_debit, total_credit, currency, posted_at, posted_by, created_by, reversal_of_id
  ) values (
    coalesce(p_entry_id, gen_random_uuid()), p_tenant_id, v_entry_no, p_entry_date, v_period_id,
    btrim(p_description), p_reference, coalesce(p_source_type, 'manual'), p_source_id, 'posted',
    p_idempotency_key, v_hash, v_total_debit, v_total_credit, v_tenant.base_currency, now(),
    coalesce(p_posted_by, auth.uid()), coalesce(p_posted_by, auth.uid()), p_reversal_of_id
  )
  returning id into v_entry_id;

  -- Line guards only accept writes while the GUC names this specific entry.
  perform set_config('app.posting_entry', v_entry_id::text, true);

  for v_line in select value from jsonb_array_elements(v_norm_lines) loop
    insert into public.journal_entry_lines (
      tenant_id, entry_id, line_no, account_id, description, debit, credit,
      cost_center_id, party_type, party_id
    ) values (
      p_tenant_id, v_entry_id, (v_line ->> 'line_no')::integer, (v_line ->> 'account_id')::uuid,
      v_line ->> 'description', (v_line ->> 'debit')::numeric, (v_line ->> 'credit')::numeric,
      (v_line ->> 'cost_center_id')::uuid, v_line ->> 'party_type', (v_line ->> 'party_id')::uuid
    );
  end loop;

  perform set_config('app.posting_entry', '', true);

  return v_entry_id;
exception
  when others then
    perform set_config('app.posting_entry', '', true);
    raise;
end;
$$;

-- Public RPC: post a manual journal entry.
create or replace function public.post_journal_entry(
  p_tenant_id uuid,
  p_entry_date date,
  p_description text,
  p_lines jsonb,
  p_source_type text default 'manual',
  p_source_id uuid default null,
  p_idempotency_key text default null,
  p_reference text default null,
  p_entry_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform app.require_permission(p_tenant_id, 'accounting.post');
  return app.post_journal_entry_internal(
    p_tenant_id, p_entry_date, p_description, p_lines, coalesce(p_source_type, 'manual'),
    p_source_id, p_idempotency_key, p_reference, p_entry_id, auth.uid()
  );
end;
$$;

-- Internal reversal (mirror entry), then mark original as reversed.
create or replace function app.reverse_journal_entry_internal(
  p_entry_id uuid,
  p_reversal_date date,
  p_reason text,
  p_idempotency_key text default null,
  p_new_entry_id uuid default null,
  p_performed_by uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_orig public.journal_entries;
  v_lines jsonb;
  v_new_id uuid;
  v_key text;
begin
  select * into v_orig from public.journal_entries where id = p_entry_id for update;
  if not found then
    raise exception 'journal entry % not found', p_entry_id using errcode = 'P0002';
  end if;
  if v_orig.status = 'draft' then
    raise exception 'draft journal entries cannot be reversed; delete or post them instead' using errcode = '55000';
  end if;
  if p_reason is null or length(btrim(p_reason)) = 0 then
    raise exception 'a reversal reason is required' using errcode = '22023';
  end if;

  if v_orig.status = 'reversed' then
    if p_idempotency_key is not null then
      select * into v_orig from public.journal_entries where id = v_orig.reversed_by_id;
      if v_orig.idempotency_key = p_idempotency_key then
        return v_orig.id;
      end if;
    end if;
    raise exception 'journal entry has already been reversed' using errcode = '55000';
  end if;

  select jsonb_agg(jsonb_build_object(
    'account_id', l.account_id,
    'debit', l.credit,
    'credit', l.debit,
    'description', l.description,
    'cost_center_id', l.cost_center_id,
    'party_type', l.party_type,
    'party_id', l.party_id
  ) order by l.line_no)
  into v_lines
  from public.journal_entry_lines l
  where l.entry_id = p_entry_id;

  v_key := coalesce(p_idempotency_key, 'reversal:' || p_entry_id::text);

  v_new_id := app.post_journal_entry_internal(
    v_orig.tenant_id,
    p_reversal_date,
    'Reversal of ' || v_orig.entry_no || ': ' || btrim(p_reason),
    v_lines,
    'reversal',
    p_entry_id,
    v_key,
    v_orig.entry_no,
    coalesce(p_new_entry_id, gen_random_uuid()),
    coalesce(p_performed_by, auth.uid()),
    p_entry_id
  );

  perform set_config('app.reversing_entry', p_entry_id::text, true);
  update public.journal_entries
    set status = 'reversed', reversed_by_id = v_new_id
    where id = p_entry_id;
  perform set_config('app.reversing_entry', '', true);

  return v_new_id;
exception
  when others then
    perform set_config('app.posting_entry', '', true);
    perform set_config('app.reversing_entry', '', true);
    raise;
end;
$$;

create or replace function public.reverse_journal_entry(
  p_entry_id uuid,
  p_reversal_date date,
  p_reason text,
  p_idempotency_key text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant_id uuid;
  v_new_id uuid;
begin
  select tenant_id into v_tenant_id from public.journal_entries where id = p_entry_id;
  if not found then
    raise exception 'journal entry not found' using errcode = 'P0002';
  end if;
  perform app.require_permission(v_tenant_id, 'accounting.reverse');
  v_new_id := app.reverse_journal_entry_internal(p_entry_id, p_reversal_date, p_reason, p_idempotency_key, null, auth.uid());
  perform app.record_tenant_audit(
    v_tenant_id, 'accounting.journal_entry.reversed', 'journal_entry', p_entry_id::text,
    jsonb_build_object('id', p_entry_id), jsonb_build_object('reversal_entry_id', v_new_id),
    jsonb_build_object('reason', p_reason, 'reversal_date', p_reversal_date)
  );
  return v_new_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- Period closing
-- ---------------------------------------------------------------------------
create or replace function public.close_accounting_period(p_period_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_period public.accounting_periods;
begin
  select * into v_period from public.accounting_periods where id = p_period_id for update;
  if not found then
    raise exception 'accounting period not found' using errcode = 'P0002';
  end if;
  perform app.require_permission(v_period.tenant_id, 'accounting.close_period');
  if v_period.status = 'closed' then
    return;
  end if;
  update public.accounting_periods
    set status = 'closed', closed_at = now(), closed_by = auth.uid()
    where id = p_period_id;
  perform app.record_tenant_audit(
    v_period.tenant_id, 'accounting.period.closed', 'accounting_period', p_period_id::text,
    jsonb_build_object('status', 'open'), jsonb_build_object('status', 'closed'),
    jsonb_build_object('name', v_period.name)
  );
end;
$$;

create or replace function public.reopen_accounting_period(p_period_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_period public.accounting_periods;
begin
  select * into v_period from public.accounting_periods where id = p_period_id for update;
  if not found then
    raise exception 'accounting period not found' using errcode = 'P0002';
  end if;
  perform app.require_permission(v_period.tenant_id, 'accounting.close_period');
  if app.tenant_role_key(v_period.tenant_id) not in ('owner', 'admin') then
    raise exception 'only business owners or administrators may reopen a closed period' using errcode = '42501';
  end if;
  if p_reason is null or length(btrim(p_reason)) = 0 then
    raise exception 'a reason is required to reopen an accounting period' using errcode = '22023';
  end if;
  update public.accounting_periods set status = 'open', closed_at = null, closed_by = null where id = p_period_id;
  perform app.record_tenant_audit(
    v_period.tenant_id, 'accounting.period.reopened', 'accounting_period', p_period_id::text,
    jsonb_build_object('status', 'closed'), jsonb_build_object('status', 'open'),
    jsonb_build_object('reason', p_reason)
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Default chart of accounts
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
    (p_tenant_id, '1300', 'Inventory', 'المخزون', 'asset', 'inventory', 'inventory', false, true),
    (p_tenant_id, '1400', 'Prepaid Expenses', 'مصروفات مقدمة', 'asset', 'prepaid', null, false, true),
    -- Liabilities
    (p_tenant_id, '2000', 'Liabilities', 'الالتزامات', 'liability', 'group', null, true, true),
    (p_tenant_id, '2100', 'Accounts Payable', 'الموردون (الذمم الدائنة)', 'liability', 'accounts_payable', 'accounts_payable', false, true),
    (p_tenant_id, '2200', 'VAT Payable', 'ضريبة القيمة المضافة المستحقة', 'liability', 'tax_payable', 'tax_payable', false, true),
    (p_tenant_id, '2210', 'Input VAT Receivable', 'ضريبة المدخلات', 'liability', 'tax_receivable', 'tax_receivable', false, true),
    -- Equity
    (p_tenant_id, '3000', 'Equity', 'حقوق الملكية', 'equity', 'group', null, true, true),
    (p_tenant_id, '3100', 'Owner''s Capital', 'رأس مال المالك', 'equity', 'capital', 'owner_capital', false, true),
    (p_tenant_id, '3200', 'Retained Earnings', 'الأرباح المحتجزة', 'equity', 'retained_earnings', 'retained_earnings', false, true),
    (p_tenant_id, '3300', 'Opening Balance Equity', 'رصيد الافتتاح', 'equity', 'opening_balance_equity', 'opening_balance_equity', false, true),
    -- Revenue
    (p_tenant_id, '4000', 'Revenue', 'الإيرادات', 'revenue', 'group', null, true, true),
    (p_tenant_id, '4100', 'Sales Revenue', 'إيرادات المبيعات', 'revenue', 'sales', 'sales', false, true),
    (p_tenant_id, '4200', 'Other Income', 'إيرادات أخرى', 'revenue', 'other_income', 'other_income', false, true),
    (p_tenant_id, '4300', 'Sales Returns and Allowances', 'مردودات ومسموحات المبيعات', 'revenue', 'contra_revenue', 'sales_returns', false, true),
    -- Cost of sales
    (p_tenant_id, '5000', 'Cost of Goods Sold', 'تكلفة المبيعات', 'expense', 'cost_of_goods_sold', 'cost_of_goods_sold', false, true),
    (p_tenant_id, '6000', 'Expenses', 'المصروفات', 'expense', 'group', null, true, true),
    (p_tenant_id, '6100', 'Rent Expense', 'مصروف الإيجار', 'expense', 'operating_expense', 'expense_rent', false, true),
    (p_tenant_id, '6200', 'Salaries and Wages', 'الرواتب والأجور', 'expense', 'operating_expense', 'expense_salaries', false, true),
    (p_tenant_id, '6300', 'Utilities', 'المرافق والخدمات', 'expense', 'operating_expense', 'expense_utilities', false, true),
    (p_tenant_id, '6400', 'General and Administrative Expenses', 'مصروفات إدارية وعمومية', 'expense', 'operating_expense', 'expense_general', false, true),
    (p_tenant_id, '6500', 'Discounts Allowed', 'الخصومات المسموح بها', 'expense', 'operating_expense', 'discounts_allowed', false, true)
  on conflict (tenant_id, code) do nothing;

  update public.chart_of_accounts c
  set parent_id = p.id
  from public.chart_of_accounts p
  where c.tenant_id = p_tenant_id and p.tenant_id = p_tenant_id
    and (
      (c.code in ('1100', '1110', '1200', '1300', '1400') and p.code = '1000') or
      (c.code in ('2100', '2200', '2210') and p.code = '2000') or
      (c.code in ('3100', '3200', '3300') and p.code = '3000') or
      (c.code in ('4100', '4200', '4300') and p.code = '4000') or
      (c.code in ('6100', '6200', '6300', '6400', '6500') and p.code = '6000')
    )
    and c.parent_id is null;
end;
$$;

-- ---------------------------------------------------------------------------
-- Posting a previously saved draft entry
-- ---------------------------------------------------------------------------
create or replace function app.post_draft_entry_internal(
  p_entry_id uuid,
  p_idempotency_key text default null,
  p_posted_by uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_entry public.journal_entries;
  v_period public.accounting_periods;
  v_lines jsonb;
  v_total_debit numeric(19, 4);
  v_total_credit numeric(19, 4);
  v_line_count integer;
  v_hash text;
begin
  select * into v_entry from public.journal_entries where id = p_entry_id for update;
  if not found then
    raise exception 'journal entry not found' using errcode = 'P0002';
  end if;
  if v_entry.status <> 'draft' then
    if v_entry.status = 'posted' and p_idempotency_key is not null and v_entry.idempotency_key = p_idempotency_key then
      return v_entry.id;
    end if;
    raise exception 'journal entry is not a draft' using errcode = '55000';
  end if;

  select * into v_period from public.accounting_periods where id = v_entry.period_id;
  if v_period.status <> 'open' then
    raise exception 'accounting period % is closed', v_period.name using errcode = '55000';
  end if;

  select count(*), coalesce(sum(l.debit), 0), coalesce(sum(l.credit), 0)
  into v_line_count, v_total_debit, v_total_credit
  from public.journal_entry_lines l where l.entry_id = p_entry_id;

  if v_line_count < 2 then
    raise exception 'a journal entry needs at least two lines' using errcode = '23514';
  end if;
  if v_total_debit <> v_total_credit then
    raise exception 'journal entry is not balanced: total debit % <> total credit %', v_total_debit, v_total_credit
      using errcode = '23514';
  end if;
  if v_total_debit = 0 then
    raise exception 'journal entry total must be greater than zero' using errcode = '23514';
  end if;

  if p_idempotency_key is not null then
    perform 1 from public.journal_entries
      where tenant_id = v_entry.tenant_id and idempotency_key = p_idempotency_key and id <> p_entry_id;
    if found then
      raise exception 'idempotency key % is already in use', p_idempotency_key using errcode = '23505';
    end if;
  end if;

  select jsonb_agg(jsonb_build_object(
    'line_no', l.line_no, 'account_id', l.account_id, 'debit', l.debit::text, 'credit', l.credit::text,
    'description', l.description, 'cost_center_id', l.cost_center_id, 'party_type', l.party_type, 'party_id', l.party_id
  ) order by l.line_no)
  into v_lines
  from public.journal_entry_lines l where l.entry_id = p_entry_id;

  v_hash := md5(jsonb_build_object(
    'tenant_id', v_entry.tenant_id, 'entry_date', v_entry.entry_date, 'description', v_entry.description,
    'source_type', v_entry.source_type, 'source_id', v_entry.source_id, 'reference', v_entry.reference,
    'lines', v_lines
  )::text);

  perform set_config('app.posting_entry', p_entry_id::text, true);
  update public.journal_entries
    set status = 'posted', total_debit = v_total_debit, total_credit = v_total_credit,
        posted_at = now(), posted_by = coalesce(p_posted_by, auth.uid()),
        idempotency_key = p_idempotency_key, request_hash = v_hash
    where id = p_entry_id;
  perform set_config('app.posting_entry', '', true);

  return p_entry_id;
exception
  when others then
    perform set_config('app.posting_entry', '', true);
    raise;
end;
$$;

create or replace function public.post_draft_journal_entry(
  p_entry_id uuid,
  p_idempotency_key text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant_id uuid;
begin
  select tenant_id into v_tenant_id from public.journal_entries where id = p_entry_id;
  if not found then
    raise exception 'journal entry not found' using errcode = 'P0002';
  end if;
  perform app.require_permission(v_tenant_id, 'accounting.post');
  return app.post_draft_entry_internal(p_entry_id, p_idempotency_key, auth.uid());
end;
$$;

-- ---------------------------------------------------------------------------
-- Fiscal year management
-- ---------------------------------------------------------------------------
create or replace function public.create_fiscal_year(
  p_tenant_id uuid,
  p_name text,
  p_start_date date,
  p_end_date date
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  perform app.require_permission(p_tenant_id, 'accounting.manage_accounts');
  insert into public.fiscal_years (tenant_id, name, start_date, end_date)
  values (p_tenant_id, p_name, p_start_date, p_end_date)
  returning id into v_id;
  perform app.record_tenant_audit(
    p_tenant_id, 'accounting.fiscal_year.created', 'fiscal_year', v_id::text, null,
    jsonb_build_object('name', p_name, 'start_date', p_start_date, 'end_date', p_end_date)
  );
  return v_id;
end;
$$;
