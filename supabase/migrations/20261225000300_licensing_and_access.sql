-- The Professor — 0003: plans, licenses, subscriptions, access control helpers

create type public.license_status as enum ('trial', 'active', 'expired', 'suspended', 'cancelled');

-- ---------------------------------------------------------------------------
-- Subscription plans (configurable from Super Admin; never hardcoded in apps)
-- ---------------------------------------------------------------------------
create table public.subscription_plans (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[a-z0-9_]+$'),
  name text not null,
  name_ar text not null default '',
  description text not null default '',
  price numeric(19, 4) not null default 0 check (price >= 0),
  currency text not null default 'USD' check (currency ~ '^[A-Z]{3}$'),
  billing_cycle text not null default 'monthly' check (billing_cycle in ('monthly', 'yearly', 'one_time')),
  trial_days integer not null default 0 check (trial_days >= 0),
  max_users integer check (max_users is null or max_users >= 0),
  max_branches integer check (max_branches is null or max_branches >= 0),
  max_warehouses integer check (max_warehouses is null or max_warehouses >= 0),
  max_devices integer check (max_devices is null or max_devices >= 0),
  features jsonb not null default '{}'::jsonb,
  is_active boolean not null default true,
  is_self_service boolean not null default false,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create trigger subscription_plans_set_updated_at
  before update on public.subscription_plans
  for each row execute function app.set_updated_at();

-- ---------------------------------------------------------------------------
-- Licenses (authoritative entitlement for a tenant)
-- ---------------------------------------------------------------------------
create table public.licenses (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  plan_id uuid not null references public.subscription_plans (id) on delete restrict,
  license_key text not null unique
    default ('LIC-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 16))),
  license_type text not null default 'trial' check (license_type in ('trial', 'paid', 'lifetime')),
  status public.license_status not null default 'trial',
  starts_at timestamptz not null default now(),
  expires_at timestamptz not null,
  grace_days integer not null default 7 check (grace_days between 0 and 365),
  grace_until timestamptz,
  max_users integer check (max_users is null or max_users >= 0),
  max_branches integer check (max_branches is null or max_branches >= 0),
  max_warehouses integer check (max_warehouses is null or max_warehouses >= 0),
  max_devices integer check (max_devices is null or max_devices >= 0),
  auto_renew boolean not null default false,
  renewal_date date,
  notes text,
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  cancelled_at timestamptz,
  cancellation_reason text,
  constraint licenses_period_valid check (expires_at > starts_at),
  constraint licenses_grace_after_expiry check (grace_until is null or grace_until >= expires_at)
);

create index licenses_tenant_idx on public.licenses (tenant_id, created_at desc);

-- At most one current (trial/active/suspended) license per tenant.
create unique index licenses_one_current_per_tenant
  on public.licenses (tenant_id)
  where status in ('trial', 'active', 'suspended');

create trigger licenses_set_updated_at
  before update on public.licenses
  for each row execute function app.set_updated_at();

create table public.license_history (
  id uuid primary key default gen_random_uuid(),
  license_id uuid not null references public.licenses (id) on delete cascade,
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  action text not null,
  previous_state jsonb,
  new_state jsonb,
  performed_by uuid references auth.users (id) on delete set null,
  reason text,
  created_at timestamptz not null default now()
);

create index license_history_license_idx on public.license_history (license_id, created_at desc);
create index license_history_tenant_idx on public.license_history (tenant_id, created_at desc);

create trigger license_history_append_only
  before update or delete on public.license_history
  for each row execute function app.prevent_mutation();

-- Billing arrangement attached to a license.
create table public.subscriptions (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  license_id uuid not null unique references public.licenses (id) on delete cascade,
  plan_id uuid not null references public.subscription_plans (id) on delete restrict,
  status text not null default 'trialing' check (status in ('trialing', 'active', 'past_due', 'cancelled')),
  billing_cycle text not null default 'monthly' check (billing_cycle in ('monthly', 'yearly', 'one_time')),
  amount numeric(19, 4) not null default 0 check (amount >= 0),
  currency text not null default 'USD',
  started_at timestamptz not null default now(),
  current_period_start timestamptz not null default now(),
  current_period_end timestamptz,
  cancel_at_period_end boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index subscriptions_tenant_idx on public.subscriptions (tenant_id);
create index subscriptions_status_idx on public.subscriptions (status);

create trigger subscriptions_set_updated_at
  before update on public.subscriptions
  for each row execute function app.set_updated_at();

-- ---------------------------------------------------------------------------
-- Access control helpers (SECURITY DEFINER; safe to call from RLS policies)
-- ---------------------------------------------------------------------------
create or replace function app.license_entitlements(p_tenant_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_tenant public.tenants;
  v_lic public.licenses;
  v_plan public.subscription_plans;
  v_status text := 'none';
  v_access text := 'blocked';
  v_reason text;
  v_in_grace boolean := false;
  v_mode text;
  v_days integer;
begin
  select * into v_tenant from public.tenants where id = p_tenant_id;
  if not found then
    return jsonb_build_object('tenant_id', p_tenant_id, 'access_mode', 'blocked', 'effective_status', 'none', 'reason', 'tenant_not_found');
  end if;

  select * into v_lic
  from public.licenses l
  where l.tenant_id = p_tenant_id
  order by (l.status in ('trial', 'active', 'suspended')) desc, l.created_at desc
  limit 1;

  if v_lic.id is not null then
    select * into v_plan from public.subscription_plans where id = v_lic.plan_id;
  end if;

  v_mode := coalesce(app.config_value('expired_license_access_mode') #>> '{}', 'read_only');

  if v_tenant.deleted_at is not null then
    v_status := coalesce(v_lic.status::text, 'none');
    v_access := 'blocked';
    v_reason := 'tenant_deleted';
  elsif v_tenant.status = 'pending' then
    v_status := coalesce(v_lic.status::text, 'none');
    v_access := 'blocked';
    v_reason := 'tenant_pending';
  elsif v_tenant.status = 'suspended' then
    v_status := coalesce(v_lic.status::text, 'none');
    v_access := 'blocked';
    v_reason := 'tenant_suspended';
  elsif v_tenant.status = 'cancelled' then
    v_status := coalesce(v_lic.status::text, 'none');
    v_access := 'blocked';
    v_reason := 'tenant_cancelled';
  elsif v_lic.id is null then
    v_status := 'none';
    v_access := 'blocked';
    v_reason := 'no_license';
  elsif v_lic.status in ('suspended', 'cancelled') then
    v_status := v_lic.status::text;
    v_access := 'blocked';
    v_reason := 'license_' || v_lic.status::text;
  elsif now() < v_lic.starts_at then
    v_status := v_lic.status::text;
    v_access := 'blocked';
    v_reason := 'license_not_started';
  elsif now() <= v_lic.expires_at then
    v_status := v_lic.status::text;
    v_access := 'full';
  elsif now() <= coalesce(v_lic.grace_until, v_lic.expires_at) then
    v_status := v_lic.status::text;
    v_in_grace := true;
    v_access := 'full';
    v_reason := 'grace_period';
  else
    v_status := 'expired';
    v_access := case when v_mode = 'full' then 'full' when v_mode = 'read_only' then 'read_only' else 'blocked' end;
    v_reason := 'license_expired';
  end if;

  if v_lic.id is not null then
    v_days := greatest(0, floor(extract(epoch from (v_lic.expires_at - now())) / 86400))::integer;
  end if;

  return jsonb_build_object(
    'tenant_id', p_tenant_id,
    'tenant_name', v_tenant.name,
    'tenant_status', v_tenant.status,
    'license_id', v_lic.id,
    'license_key', v_lic.license_key,
    'license_type', v_lic.license_type,
    'plan_code', v_plan.code,
    'plan_name', v_plan.name,
    'plan_name_ar', v_plan.name_ar,
    'effective_status', v_status,
    'stored_status', v_lic.status,
    'in_grace', v_in_grace,
    'reason', v_reason,
    'access_mode', v_access,
    'starts_at', v_lic.starts_at,
    'expires_at', v_lic.expires_at,
    'grace_until', coalesce(v_lic.grace_until, v_lic.expires_at + make_interval(days => v_lic.grace_days)),
    'days_remaining', v_days,
    'max_users', coalesce(v_lic.max_users, v_plan.max_users),
    'max_branches', coalesce(v_lic.max_branches, v_plan.max_branches),
    'max_warehouses', coalesce(v_lic.max_warehouses, v_plan.max_warehouses),
    'max_devices', coalesce(v_lic.max_devices, v_plan.max_devices),
    'features', coalesce(v_plan.features, '{}'::jsonb)
  );
end;
$$;

create or replace function app.is_tenant_member(p_tenant_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.tenant_members tm
    where tm.tenant_id = p_tenant_id
      and tm.user_id = auth.uid()
      and tm.status = 'active'
  );
$$;

create or replace function app.tenant_role_key(p_tenant_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select r.key
  from public.tenant_members tm
  join public.roles r on r.id = tm.role_id
  where tm.tenant_id = p_tenant_id
    and tm.user_id = auth.uid()
    and tm.status = 'active'
  limit 1;
$$;

create or replace function app.has_permission(p_tenant_id uuid, p_permission text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.tenant_members tm
    join public.role_permissions rp on rp.role_id = tm.role_id
    where tm.tenant_id = p_tenant_id
      and tm.user_id = auth.uid()
      and tm.status = 'active'
      and rp.permission_key in (p_permission, '*')
  );
$$;

create or replace function app.can_read_tenant(p_tenant_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select app.is_tenant_member(p_tenant_id)
     and (app.license_entitlements(p_tenant_id) ->> 'access_mode') in ('full', 'read_only');
$$;

create or replace function app.can_write_tenant(p_tenant_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select app.is_tenant_member(p_tenant_id)
     and (app.license_entitlements(p_tenant_id) ->> 'access_mode') = 'full';
$$;

create or replace function app.require_permission(p_tenant_id uuid, p_permission text)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'authentication required' using errcode = '28000';
  end if;
  if not app.has_permission(p_tenant_id, p_permission) then
    raise exception 'permission denied: %', p_permission using errcode = '42501';
  end if;
  if (app.license_entitlements(p_tenant_id) ->> 'access_mode') is distinct from 'full' then
    raise exception 'write access is not available for this business (%): %',
      app.license_entitlements(p_tenant_id) ->> 'reason',
      app.license_entitlements(p_tenant_id) ->> 'access_mode'
      using errcode = '42501';
  end if;
end;
$$;

create or replace function app.require_read(p_tenant_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'authentication required' using errcode = '28000';
  end if;
  if not app.can_read_tenant(p_tenant_id) then
    raise exception 'read access is not available for this business'
      using errcode = '42501';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Platform administrator helpers
-- ---------------------------------------------------------------------------
create or replace function app.is_platform_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.platform_admins pa
    where pa.user_id = auth.uid() and pa.is_active
  );
$$;

create or replace function app.assert_platform_admin(p_roles text[] default null)
returns public.platform_admins
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_admin public.platform_admins;
  v_require_mfa boolean := true;
  v_aal text;
begin
  if auth.uid() is null then
    raise exception 'authentication required' using errcode = '28000';
  end if;
  select * into v_admin
  from public.platform_admins pa
  where pa.user_id = auth.uid() and pa.is_active;
  if not found then
    raise exception 'platform administrator access required' using errcode = '42501';
  end if;
  if p_roles is not null and not (v_admin.role::text = any (p_roles)) then
    raise exception 'platform administrator role % is not allowed to perform this action', v_admin.role
      using errcode = '42501';
  end if;
  v_require_mfa := coalesce((app.config_value('security.require_admin_mfa') #>> '{}')::boolean, true);
  v_aal := coalesce(auth.jwt() ->> 'aal', 'aal1');
  if v_require_mfa and v_aal <> 'aal2' then
    raise exception 'multi-factor authentication (AAL2) is required for administrative actions'
      using errcode = '42501';
  end if;
  return v_admin;
end;
$$;

-- ---------------------------------------------------------------------------
-- Tenant audit helper
-- ---------------------------------------------------------------------------
create or replace function app.record_tenant_audit(
  p_tenant_id uuid,
  p_action text,
  p_entity_type text default null,
  p_entity_id text default null,
  p_previous jsonb default null,
  p_new jsonb default null,
  p_metadata jsonb default '{}'::jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.tenant_audit_logs (tenant_id, user_id, action, entity_type, entity_id, previous_state, new_state, metadata)
  values (p_tenant_id, auth.uid(), p_action, p_entity_type, p_entity_id, p_previous, p_new, coalesce(p_metadata, '{}'::jsonb));
end;
$$;

-- ---------------------------------------------------------------------------
-- Client-facing entitlement endpoint. The client uses this for UI gating only;
-- all writes are still authorized server-side by app.require_permission().
-- ---------------------------------------------------------------------------
create or replace function public.get_my_entitlements(p_tenant_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'authentication required' using errcode = '28000';
  end if;
  if not app.is_tenant_member(p_tenant_id) then
    raise exception 'not a member of this business' using errcode = '42501';
  end if;
  return app.license_entitlements(p_tenant_id)
    || jsonb_build_object(
      'user_id', auth.uid(),
      'role_key', app.tenant_role_key(p_tenant_id),
      'permissions', coalesce((
        select jsonb_agg(rp.permission_key order by rp.permission_key)
        from public.tenant_members tm
        join public.role_permissions rp on rp.role_id = tm.role_id
        where tm.tenant_id = p_tenant_id and tm.user_id = auth.uid() and tm.status = 'active'
      ), '[]'::jsonb)
    );
end;
$$;
