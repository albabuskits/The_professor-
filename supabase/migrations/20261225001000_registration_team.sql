-- The Professor — 0010: tenant registration, team management, plan limit guards

-- ---------------------------------------------------------------------------
-- Plan limit triggers
-- ---------------------------------------------------------------------------
create or replace function app.enforce_member_limit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_limit integer;
  v_count integer;
begin
  if new.status not in ('invited', 'active') then
    return new;
  end if;
  v_limit := (app.license_entitlements(new.tenant_id) ->> 'max_users')::integer;
  if v_limit is null then
    return new;
  end if;
  select count(*) into v_count from public.tenant_members tm
  where tm.tenant_id = new.tenant_id and tm.status in ('invited', 'active')
    and tm.id <> new.id;
  if v_count >= v_limit then
    raise exception 'plan limit reached: your plan allows % user(s); upgrade your subscription to add more', v_limit
      using errcode = 'P0001';
  end if;
  return new;
end;
$$;

create trigger tenant_members_enforce_limit
  before insert on public.tenant_members
  for each row execute function app.enforce_member_limit();

create or replace function app.enforce_branch_limit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_limit integer;
  v_count integer;
begin
  v_limit := (app.license_entitlements(new.tenant_id) ->> 'max_branches')::integer;
  if v_limit is null then
    return new;
  end if;
  select count(*) into v_count from public.branches b where b.tenant_id = new.tenant_id;
  if v_count >= v_limit then
    raise exception 'plan limit reached: your plan allows % branch(es); upgrade your subscription to add more', v_limit
      using errcode = 'P0001';
  end if;
  return new;
end;
$$;

create trigger branches_enforce_limit
  before insert on public.branches
  for each row execute function app.enforce_branch_limit();

create or replace function app.enforce_warehouse_limit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_limit integer;
  v_count integer;
begin
  v_limit := (app.license_entitlements(new.tenant_id) ->> 'max_warehouses')::integer;
  if v_limit is null then
    return new;
  end if;
  select count(*) into v_count from public.warehouses w where w.tenant_id = new.tenant_id;
  if v_count >= v_limit then
    raise exception 'plan limit reached: your plan allows % warehouse(s); upgrade your subscription to add more', v_limit
      using errcode = 'P0001';
  end if;
  return new;
end;
$$;

create trigger warehouses_enforce_limit
  before insert on public.warehouses
  for each row execute function app.enforce_warehouse_limit();

-- ---------------------------------------------------------------------------
-- Self-service tenant registration
-- ---------------------------------------------------------------------------
create or replace function public.register_tenant(
  p_business_name text,
  p_country_code text default 'YE',
  p_base_currency text default 'YER',
  p_timezone text default 'Asia/Aden',
  p_plan_code text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_plan public.subscription_plans;
  v_plan_code text;
  v_tenant_id uuid;
  v_slug text;
  v_branch_id uuid;
  v_warehouse_id uuid;
  v_license_id uuid;
  v_role_id uuid;
  v_fiscal_year_id uuid;
  v_cash_account_id uuid;
  v_cash_gl uuid;
  v_expires timestamptz;
  v_grace_days integer;
  v_year integer := extract(year from current_date)::integer;
begin
  if v_user is null then
    raise exception 'authentication required' using errcode = '28000';
  end if;
  if p_business_name is null or length(btrim(p_business_name)) < 2 then
    raise exception 'business name must be at least 2 characters' using errcode = '22023';
  end if;
  if p_country_code is null or p_country_code !~ '^[A-Z]{2}$' then
    raise exception 'country code must be a two-letter uppercase ISO code' using errcode = '22023';
  end if;
  if p_base_currency is null or p_base_currency !~ '^[A-Z]{3}$' then
    raise exception 'currency must be a three-letter uppercase ISO code' using errcode = '22023';
  end if;
  if p_timezone is null or not exists (select 1 from pg_timezone_names tz where tz.name = p_timezone) then
    raise exception 'unknown time zone: %', coalesce(p_timezone, '<null>') using errcode = '22023';
  end if;

  perform app.ensure_profile();

  v_plan_code := coalesce(nullif(btrim(coalesce(p_plan_code, '')), ''), app.config_value('default_plan_code') #>> '{}', 'free_trial');
  select * into v_plan
  from public.subscription_plans sp
  where sp.code = v_plan_code and sp.is_active and sp.is_self_service;
  if not found then
    raise exception 'the selected plan is not available for self-service registration' using errcode = '42501';
  end if;
  if v_plan.trial_days <= 0 then
    raise exception 'plan % does not offer a trial period', v_plan.code using errcode = '55000';
  end if;

  v_grace_days := coalesce((app.config_value('license.default_grace_days') #>> '{}')::integer, 7);

  select id into v_role_id from public.roles where tenant_id is null and key = 'owner';
  if v_role_id is null then
    raise exception 'owner role is not configured' using errcode = 'P0002';
  end if;

  v_slug := btrim(regexp_replace(lower(btrim(p_business_name)), '[^a-z0-9]+', '-', 'g'), '-');
  if v_slug = '' then
    v_slug := 'business';
  end if;
  v_slug := left(v_slug, 40) || '-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 6);

  insert into public.tenants (name, slug, country_code, base_currency, timezone, status, created_by)
  values (btrim(p_business_name), v_slug, p_country_code, p_base_currency, p_timezone, 'active', v_user)
  returning id into v_tenant_id;

  insert into public.branches (tenant_id, code, name, is_default)
  values (v_tenant_id, 'MAIN', 'Main Branch', true) returning id into v_branch_id;

  insert into public.warehouses (tenant_id, branch_id, code, name, is_default)
  values (v_tenant_id, v_branch_id, 'MAIN', 'Main Warehouse', true) returning id into v_warehouse_id;

  insert into public.tenant_members (tenant_id, user_id, role_id, branch_id, status, joined_at)
  values (v_tenant_id, v_user, v_role_id, v_branch_id, 'active', now());

  perform app.seed_chart_of_accounts(v_tenant_id);

  select id into v_cash_gl from public.chart_of_accounts where tenant_id = v_tenant_id and system_key = 'cash';
  insert into public.cash_accounts (tenant_id, branch_id, name, account_id)
  values (v_tenant_id, v_branch_id, 'Main Cash', v_cash_gl) returning id into v_cash_account_id;

  insert into public.product_units (tenant_id, name, name_ar, short_name, is_base) values
    (v_tenant_id, 'Piece', 'حبة', 'pc', true),
    (v_tenant_id, 'Box', 'علبة', 'box', true),
    (v_tenant_id, 'Kilogram', 'كيلوغرام', 'kg', true),
    (v_tenant_id, 'Liter', 'لتر', 'ltr', true);

  insert into public.fiscal_years (tenant_id, name, start_date, end_date)
  values (v_tenant_id, v_year::text, make_date(v_year, 1, 1), make_date(v_year, 12, 31))
  returning id into v_fiscal_year_id;

  v_expires := now() + make_interval(days => v_plan.trial_days);

  -- Limits are inherited from the plan (NULL overrides), so plan changes apply.
  insert into public.licenses (
    tenant_id, plan_id, license_type, status, starts_at, expires_at, grace_days, grace_until,
    created_by, notes
  ) values (
    v_tenant_id, v_plan.id, 'trial', 'trial', now(), v_expires, v_grace_days,
    v_expires + make_interval(days => v_grace_days), v_user, 'Self-service trial'
  ) returning id into v_license_id;

  insert into public.subscriptions (
    tenant_id, license_id, plan_id, status, billing_cycle, amount, currency,
    current_period_start, current_period_end
  ) values (
    v_tenant_id, v_license_id, v_plan.id, 'trialing', v_plan.billing_cycle, v_plan.price,
    v_plan.currency, now(), v_expires
  );

  insert into public.license_history (license_id, tenant_id, action, previous_state, new_state, performed_by, reason)
  values (
    v_license_id, v_tenant_id, 'created', null,
    jsonb_build_object('status', 'trial', 'plan_code', v_plan.code, 'expires_at', v_expires), v_user,
    'Self-service trial registration'
  );

  perform app.record_tenant_audit(
    v_tenant_id, 'tenant.registered', 'tenant', v_tenant_id::text, null,
    jsonb_build_object('name', p_business_name, 'plan', v_plan.code, 'base_currency', p_base_currency)
  );

  return jsonb_build_object(
    'tenant_id', v_tenant_id,
    'slug', v_slug,
    'branch_id', v_branch_id,
    'warehouse_id', v_warehouse_id,
    'cash_account_id', v_cash_account_id,
    'license_id', v_license_id,
    'fiscal_year_id', v_fiscal_year_id,
    'trial_ends_at', v_expires
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Team management
-- ---------------------------------------------------------------------------
create or replace function public.invite_tenant_member(
  p_tenant_id uuid,
  p_email text,
  p_role_key text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_role public.roles;
  v_member_id uuid;
  v_existing_user uuid;
  v_inviter_role text;
  v_limit integer;
  v_count integer;
begin
  perform app.require_permission(p_tenant_id, 'users.manage');
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'a valid email address is required' using errcode = '22023';
  end if;
  select * into v_role from public.roles r
  where r.key = p_role_key and (r.tenant_id is null or r.tenant_id = p_tenant_id);
  if not found then
    raise exception 'role % does not exist', p_role_key using errcode = 'P0002';
  end if;
  v_inviter_role := app.tenant_role_key(p_tenant_id);
  if v_role.key = 'owner' and v_inviter_role <> 'owner' then
    raise exception 'only business owners can grant the owner role' using errcode = '42501';
  end if;

  select u.id into v_existing_user from auth.users u where lower(u.email) = v_email limit 1;

  if exists (
    select 1 from public.tenant_members tm
    where tm.tenant_id = p_tenant_id
      and tm.status in ('invited', 'active')
      and (lower(tm.invited_email) = v_email or (v_existing_user is not null and tm.user_id = v_existing_user))
  ) then
    raise exception 'this email is already a member or has a pending invitation' using errcode = '23505';
  end if;

  v_limit := (app.license_entitlements(p_tenant_id) ->> 'max_users')::integer;
  if v_limit is not null then
    select count(*) into v_count from public.tenant_members tm
    where tm.tenant_id = p_tenant_id and tm.status in ('invited', 'active');
    if v_count >= v_limit then
      raise exception 'plan limit reached: your plan allows % user(s); upgrade your subscription to add more', v_limit
        using errcode = 'P0001';
    end if;
  end if;

  insert into public.tenant_members (
    tenant_id, user_id, role_id, status, invited_email, invited_by, joined_at
  ) values (
    p_tenant_id, v_existing_user, v_role.id,
    case when v_existing_user is not null then 'active'::public.member_status else 'invited'::public.member_status end,
    v_email, auth.uid(),
    case when v_existing_user is not null then now() end
  ) returning id into v_member_id;

  perform app.record_tenant_audit(
    p_tenant_id, 'member.invited', 'tenant_member', v_member_id::text, null,
    jsonb_build_object('email', v_email, 'role', v_role.key,
                       'linked_user', v_existing_user is not null)
  );
  return v_member_id;
end;
$$;

create or replace function public.accept_tenant_invitation(p_member_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_member public.tenant_members;
  v_email text := lower(coalesce(auth.jwt() ->> 'email', ''));
  v_limit integer;
  v_count integer;
begin
  if auth.uid() is null then
    raise exception 'authentication required' using errcode = '28000';
  end if;
  select * into v_member from public.tenant_members where id = p_member_id for update;
  if not found then
    raise exception 'invitation not found' using errcode = 'P0002';
  end if;
  if v_member.status = 'active' and v_member.user_id = auth.uid() then
    return v_member.tenant_id;
  end if;
  if v_member.status <> 'invited' or v_member.user_id is not null
     or lower(coalesce(v_member.invited_email, '')) <> v_email or v_email = '' then
    raise exception 'invitation not found' using errcode = 'P0002';
  end if;

  v_limit := (app.license_entitlements(v_member.tenant_id) ->> 'max_users')::integer;
  if v_limit is not null then
    select count(*) into v_count from public.tenant_members tm
    where tm.tenant_id = v_member.tenant_id and tm.status in ('invited', 'active');
    if v_count > v_limit then
      raise exception 'plan limit reached: this business cannot add more users' using errcode = 'P0001';
    end if;
  end if;

  update public.tenant_members
    set user_id = auth.uid(), status = 'active', joined_at = now()
    where id = p_member_id;

  perform app.record_tenant_audit(
    v_member.tenant_id, 'member.joined', 'tenant_member', p_member_id::text, null,
    jsonb_build_object('user_id', auth.uid())
  );
  return v_member.tenant_id;
end;
$$;

create or replace function public.update_tenant_member(
  p_member_id uuid,
  p_role_key text default null,
  p_status public.member_status default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_member public.tenant_members;
  v_current_role public.roles;
  v_new_role public.roles;
  v_caller_role text;
  v_other_owners integer;
  v_previous jsonb;
begin
  select * into v_member from public.tenant_members where id = p_member_id for update;
  if not found then
    raise exception 'member not found' using errcode = 'P0002';
  end if;
  perform app.require_permission(v_member.tenant_id, 'users.manage');
  v_caller_role := app.tenant_role_key(v_member.tenant_id);
  if v_caller_role is null then
    raise exception 'permission denied' using errcode = '42501';
  end if;

  select * into v_current_role from public.roles where id = v_member.role_id;
  v_new_role := v_current_role;

  if p_role_key is not null and p_role_key <> v_current_role.key then
    select * into v_new_role from public.roles r
    where r.key = p_role_key and (r.tenant_id is null or r.tenant_id = v_member.tenant_id);
    if not found then
      raise exception 'role % does not exist', p_role_key using errcode = 'P0002';
    end if;
    if (v_new_role.key = 'owner' or v_current_role.key = 'owner') and v_caller_role <> 'owner' then
      raise exception 'only business owners can change owner roles' using errcode = '42501';
    end if;
  end if;

  if (p_status is not null and p_status <> v_member.status and v_current_role.key = 'owner')
     or v_new_role.key <> 'owner' then
    if v_current_role.key = 'owner' then
      select count(*) into v_other_owners
      from public.tenant_members tm
      join public.roles r on r.id = tm.role_id
      where tm.tenant_id = v_member.tenant_id and tm.id <> v_member.id
        and tm.status = 'active' and r.key = 'owner';
      if v_other_owners = 0 then
        raise exception 'the last active owner cannot be removed, suspended or demoted' using errcode = '55000';
      end if;
    end if;
  end if;

  v_previous := jsonb_build_object('role', v_current_role.key, 'status', v_member.status);

  update public.tenant_members
    set role_id = v_new_role.id,
        status = coalesce(p_status, status)
    where id = p_member_id
    returning * into v_member;

  perform app.record_tenant_audit(
    v_member.tenant_id, 'member.updated', 'tenant_member', p_member_id::text, v_previous,
    jsonb_build_object('role', v_new_role.key, 'status', v_member.status)
  );

  return jsonb_build_object('id', v_member.id, 'role_key', v_new_role.key, 'status', v_member.status);
end;
$$;

-- ---------------------------------------------------------------------------
-- Tenant settings
-- ---------------------------------------------------------------------------
create or replace function public.update_tenant_settings(p_tenant_id uuid, p_settings jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_previous jsonb;
  v_new jsonb;
begin
  perform app.require_permission(p_tenant_id, 'settings.manage');
  if p_settings is null or jsonb_typeof(p_settings) <> 'object' then
    raise exception 'settings must be a JSON object' using errcode = '22023';
  end if;
  select settings into v_previous from public.tenants where id = p_tenant_id for update;
  v_new := coalesce(v_previous, '{}'::jsonb) || p_settings;
  update public.tenants set settings = v_new where id = p_tenant_id;
  perform app.record_tenant_audit(
    p_tenant_id, 'tenant.settings_updated', 'tenant', p_tenant_id::text, v_previous, v_new
  );
  return v_new;
end;
$$;
