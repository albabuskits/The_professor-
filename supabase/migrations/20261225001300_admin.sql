-- The Professor — 0013: Super Admin operations (tenants, licenses, plans, audit)

create or replace function app.log_admin_action(
  p_admin public.platform_admins,
  p_action text,
  p_tenant_id uuid default null,
  p_target_type text default null,
  p_target_id text default null,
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
  insert into public.admin_audit_logs (
    admin_user_id, action, tenant_id, target_type, target_id, previous_state, new_state, metadata
  ) values (
    p_admin.user_id, p_action, p_tenant_id, p_target_type, p_target_id, p_previous, p_new,
    coalesce(p_metadata, '{}'::jsonb)
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Dashboard
-- ---------------------------------------------------------------------------
create or replace function public.admin_dashboard_stats()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_admin public.platform_admins;
  v_result jsonb;
begin
  v_admin := app.assert_platform_admin();
  with ent as (
    select t.id, t.status, t.created_at, t.deleted_at, app.license_entitlements(t.id) as e
    from public.tenants t
  )
  select jsonb_build_object(
    'total_businesses', (select count(*) from ent where deleted_at is null),
    'active_businesses', (select count(*) from ent where deleted_at is null and status = 'active'),
    'suspended_businesses', (select count(*) from ent where deleted_at is null and status = 'suspended'),
    'cancelled_businesses', (select count(*) from ent where deleted_at is null and status = 'cancelled'),
    'trial_accounts', (select count(*) from ent where deleted_at is null and e ->> 'effective_status' = 'trial'),
    'active_subscriptions', (select count(*) from ent where deleted_at is null and e ->> 'effective_status' = 'active'),
    'expired_subscriptions', (select count(*) from ent where deleted_at is null and e ->> 'effective_status' = 'expired'),
    'suspended_licenses', (select count(*) from ent where deleted_at is null and e ->> 'effective_status' = 'suspended'),
    'cancelled_licenses', (select count(*) from ent where deleted_at is null and e ->> 'effective_status' = 'cancelled'),
    'expiring_soon', (select count(*) from ent where deleted_at is null and e ->> 'effective_status' in ('trial', 'active')
        and (e ->> 'expires_at')::timestamptz <= now() + interval '7 days'),
    'total_users', (select count(*) from auth.users),
    'new_businesses_30d', (select count(*) from ent where created_at >= now() - interval '30 days'),
    'new_users_30d', (select count(*) from auth.users where created_at >= now() - interval '30 days'),
    'license_status_breakdown', (
      select coalesce(jsonb_object_agg(s, c), '{}'::jsonb)
      from (select coalesce(e ->> 'effective_status', 'none') as s, count(*) as c from ent where deleted_at is null group by 1) x
    ),
    'subscription_revenue_monthly', (
      select coalesce(jsonb_object_agg(currency, amount), '{}'::jsonb)
      from (
        select s.currency, round(sum(case s.billing_cycle when 'yearly' then s.amount / 12.0 else s.amount end), 4) as amount
        from public.subscriptions s
        join public.tenants t on t.id = s.tenant_id and t.deleted_at is null
        where s.status = 'active'
        group by s.currency
      ) rev
    ),
    'recent_tenants', (
      select coalesce(jsonb_agg(row_to_json(x)), '[]'::jsonb) from (
        select t.id, t.name, t.slug, t.status, t.created_at, t.base_currency,
               app.license_entitlements(t.id) ->> 'effective_status' as license_status,
               app.license_entitlements(t.id) ->> 'plan_code' as plan_code
        from public.tenants t where t.deleted_at is null
        order by t.created_at desc limit 5
      ) x
    ),
    'recent_admin_activity', (
      select coalesce(jsonb_agg(row_to_json(a)), '[]'::jsonb) from (
        select al.id, al.admin_user_id, coalesce(p.full_name, p.email, 'Unknown admin') as admin_name,
               al.action, al.tenant_id, al.target_type, al.target_id, al.created_at
        from public.admin_audit_logs al
        left join public.profiles p on p.id = al.admin_user_id
        order by al.created_at desc limit 10
      ) a
    )
  ) into v_result;
  return v_result;
end;
$$;

-- ---------------------------------------------------------------------------
-- Tenant administration
-- ---------------------------------------------------------------------------
create or replace function public.admin_list_tenants(
  p_search text default null,
  p_status text default null,
  p_limit integer default 50,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_admin public.platform_admins;
  v_search text := '%' || lower(btrim(coalesce(p_search, ''))) || '%';
  v_status public.tenant_status;
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 200);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_total bigint;
  v_items jsonb;
begin
  v_admin := app.assert_platform_admin();
  if p_status is not null and btrim(p_status) <> '' then
    begin
      v_status := p_status::public.tenant_status;
    exception when others then
      raise exception 'invalid tenant status filter: %', p_status using errcode = '22023';
    end;
  end if;

  select count(*) into v_total
  from public.tenants t
  where t.deleted_at is null
    and (p_status is null or btrim(p_status) = '' or t.status = v_status)
    and (t.name ilike v_search or t.slug ilike v_search or coalesce(t.email, '') ilike v_search);

  select coalesce(jsonb_agg(row_to_json(x) order by x.created_at desc), '[]'::jsonb) into v_items
  from (
    select t.id, t.name, t.slug, t.email, t.phone, t.country_code, t.base_currency, t.timezone,
           t.status, t.created_at, t.suspended_at, t.suspension_reason,
           coalesce((select count(*) from public.tenant_members tm where tm.tenant_id = t.id and tm.status in ('invited', 'active')), 0) as member_count,
           (select u.email from public.tenant_members tm join auth.users u on u.id = tm.user_id
             where tm.tenant_id = t.id and tm.status = 'active' limit 1) as contact_email,
           app.license_entitlements(t.id) as entitlements
    from public.tenants t
    where t.deleted_at is null
      and (p_status is null or btrim(p_status) = '' or t.status = v_status)
      and (t.name ilike v_search or t.slug ilike v_search or coalesce(t.email, '') ilike v_search)
    order by t.created_at desc
    limit v_limit offset v_offset
  ) x;

  return jsonb_build_object('items', v_items, 'total', v_total, 'limit', v_limit, 'offset', v_offset);
end;
$$;

create or replace function public.admin_get_tenant(p_tenant_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_admin public.platform_admins;
  v_result jsonb;
begin
  v_admin := app.assert_platform_admin();
  select jsonb_build_object(
    'tenant', (select to_jsonb(t) from public.tenants t where t.id = p_tenant_id),
    'entitlements', app.license_entitlements(p_tenant_id),
    'members', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', tm.id, 'user_id', tm.user_id, 'email', coalesce(u.email, tm.invited_email),
        'full_name', p.full_name, 'role_key', r.key, 'status', tm.status,
        'joined_at', tm.joined_at, 'created_at', tm.created_at
      ) order by tm.created_at)
      from public.tenant_members tm
      join public.roles r on r.id = tm.role_id
      left join auth.users u on u.id = tm.user_id
      left join public.profiles p on p.id = tm.user_id
      where tm.tenant_id = p_tenant_id
    ), '[]'::jsonb),
    'licenses', coalesce((
      select jsonb_agg(to_jsonb(l) order by l.created_at desc) from public.licenses l where l.tenant_id = p_tenant_id
    ), '[]'::jsonb),
    'license_history', coalesce((
      select jsonb_agg(to_jsonb(h) order by h.created_at desc) from public.license_history h where h.tenant_id = p_tenant_id limit 50
    ), '[]'::jsonb),
    'subscriptions', coalesce((
      select jsonb_agg(to_jsonb(s) order by s.created_at desc) from public.subscriptions s where s.tenant_id = p_tenant_id
    ), '[]'::jsonb),
    'counts', jsonb_build_object(
      'customers', (select count(*) from public.customers where tenant_id = p_tenant_id),
      'suppliers', (select count(*) from public.suppliers where tenant_id = p_tenant_id),
      'products', (select count(*) from public.products where tenant_id = p_tenant_id),
      'sales_invoices', (select count(*) from public.sales_invoices where tenant_id = p_tenant_id),
      'journal_entries', (select count(*) from public.journal_entries where tenant_id = p_tenant_id)
    )
  ) into v_result;
  if v_result -> 'tenant' = 'null'::jsonb then
    raise exception 'business not found' using errcode = 'P0002';
  end if;
  return v_result;
end;
$$;

create or replace function public.admin_update_tenant_status(
  p_tenant_id uuid,
  p_status public.tenant_status,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin public.platform_admins;
  v_tenant public.tenants;
  v_previous jsonb;
begin
  if p_status = 'cancelled' then
    v_admin := app.assert_platform_admin(array['owner', 'admin']);
  else
    v_admin := app.assert_platform_admin(array['owner', 'admin', 'support']);
  end if;
  select * into v_tenant from public.tenants where id = p_tenant_id and deleted_at is null for update;
  if not found then
    raise exception 'business not found' using errcode = 'P0002';
  end if;
  if v_tenant.status = p_status then
    return jsonb_build_object('tenant_id', p_tenant_id, 'status', p_status, 'unchanged', true);
  end if;
  v_previous := to_jsonb(v_tenant);
  update public.tenants
    set status = p_status,
        suspended_at = case when p_status = 'suspended' then now() else null end,
        suspension_reason = case when p_status = 'suspended' then p_reason else null end
    where id = p_tenant_id;

  perform app.log_admin_action(
    v_admin, 'tenant.status_changed', p_tenant_id, 'tenant', p_tenant_id::text, v_previous,
    (select to_jsonb(t) from public.tenants t where t.id = p_tenant_id),
    jsonb_build_object('reason', p_reason)
  );
  perform app.record_tenant_audit(
    p_tenant_id, 'tenant.status_changed', 'tenant', p_tenant_id::text,
    jsonb_build_object('status', v_tenant.status), jsonb_build_object('status', p_status),
    jsonb_build_object('reason', p_reason)
  );
  return jsonb_build_object('tenant_id', p_tenant_id, 'status', p_status);
end;
$$;

create or replace function public.admin_delete_tenant(
  p_tenant_id uuid,
  p_confirm_name text,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin public.platform_admins;
  v_tenant public.tenants;
  v_previous jsonb;
  v_license record;
begin
  v_admin := app.assert_platform_admin(array['owner', 'admin']);
  select * into v_tenant from public.tenants where id = p_tenant_id for update;
  if not found then
    raise exception 'business not found' using errcode = 'P0002';
  end if;
  if v_tenant.deleted_at is not null then
    return jsonb_build_object('tenant_id', p_tenant_id, 'deleted', true, 'unchanged', true);
  end if;
  if p_confirm_name is null or btrim(p_confirm_name) <> btrim(v_tenant.name) then
    raise exception 'confirmation name does not match the business name' using errcode = '22023';
  end if;
  if p_reason is null or length(btrim(p_reason)) = 0 then
    raise exception 'a deletion reason is required' using errcode = '22023';
  end if;

  v_previous := to_jsonb(v_tenant);
  -- Controlled soft delete: financial records and audit history are retained.
  update public.tenants
    set deleted_at = now(), status = 'cancelled', suspension_reason = p_reason
    where id = p_tenant_id;

  for v_license in
    select * from public.licenses where tenant_id = p_tenant_id and status in ('trial', 'active', 'suspended') for update
  loop
    update public.licenses
      set status = 'cancelled', cancelled_at = now(), cancellation_reason = coalesce(p_reason, 'Business deleted')
      where id = v_license.id;
    insert into public.license_history (license_id, tenant_id, action, previous_state, new_state, performed_by, reason)
    values (v_license.id, p_tenant_id, 'cancelled', to_jsonb(v_license),
            jsonb_build_object('status', 'cancelled', 'reason', p_reason), auth.uid(), p_reason);
  end loop;

  update public.subscriptions
    set status = 'cancelled', cancel_at_period_end = true
    where tenant_id = p_tenant_id and status in ('trialing', 'active', 'past_due');

  perform app.log_admin_action(
    v_admin, 'tenant.deleted', p_tenant_id, 'tenant', p_tenant_id::text, v_previous,
    (select to_jsonb(t) from public.tenants t where t.id = p_tenant_id),
    jsonb_build_object('reason', p_reason, 'mode', 'soft_delete_records_retained')
  );
  return jsonb_build_object('tenant_id', p_tenant_id, 'deleted', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- License administration helpers
-- ---------------------------------------------------------------------------
create or replace function app.plan_period_end(p_plan public.subscription_plans, p_start timestamptz)
returns timestamptz
language sql
immutable
set search_path = ''
as $$
  select case p_plan.billing_cycle
    when 'yearly' then p_start + interval '1 year'
    when 'monthly' then p_start + interval '1 month'
    else p_start + interval '100 years'
  end;
$$;

create or replace function app.admin_license_payload(p_license_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'license', (select to_jsonb(l) from public.licenses l where l.id = p_license_id),
    'entitlements', (select app.license_entitlements(tenant_id) from public.licenses where id = p_license_id),
    'history', coalesce((
      select jsonb_agg(to_jsonb(h) order by h.created_at desc)
      from public.license_history h where h.license_id = p_license_id
    ), '[]'::jsonb)
  );
$$;

create or replace function app.record_license_change(
  p_license public.licenses,
  p_previous jsonb,
  p_action text,
  p_reason text,
  p_admin public.platform_admins,
  p_new_license_id uuid default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_license_id uuid := coalesce(p_new_license_id, p_license.id);
  v_new jsonb;
begin
  select to_jsonb(l) into v_new from public.licenses l where l.id = v_license_id;
  insert into public.license_history (license_id, tenant_id, action, previous_state, new_state, performed_by, reason)
  values (v_license_id, p_license.tenant_id, p_action, p_previous, v_new, p_admin.user_id, p_reason);
  perform app.log_admin_action(
    p_admin, 'license.' || p_action, p_license.tenant_id, 'license', v_license_id::text,
    p_previous, v_new, jsonb_build_object('reason', p_reason)
  );
end;
$$;

create or replace function public.admin_issue_license(
  p_tenant_id uuid,
  p_plan_code text,
  p_license_type text default 'paid',
  p_starts_at timestamptz default now(),
  p_expires_at timestamptz default null,
  p_grace_days integer default null,
  p_max_users integer default null,
  p_max_branches integer default null,
  p_max_warehouses integer default null,
  p_max_devices integer default null,
  p_auto_renew boolean default false,
  p_notes text default null,
  p_supersede boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin public.platform_admins;
  v_tenant public.tenants;
  v_plan public.subscription_plans;
  v_license public.licenses;
  v_existing public.licenses;
  v_type text := coalesce(p_license_type, 'paid');
  v_status public.license_status;
  v_start timestamptz := coalesce(p_starts_at, now());
  v_expires timestamptz;
  v_grace_days integer;
begin
  v_admin := app.assert_platform_admin(array['owner', 'admin', 'billing']);
  if v_type not in ('trial', 'paid', 'lifetime') then
    raise exception 'license type must be trial, paid or lifetime' using errcode = '22023';
  end if;
  select * into v_tenant from public.tenants where id = p_tenant_id and deleted_at is null;
  if not found then
    raise exception 'business not found' using errcode = 'P0002';
  end if;
  select * into v_plan from public.subscription_plans where code = p_plan_code and is_active;
  if not found then
    raise exception 'subscription plan % not found or inactive', p_plan_code using errcode = 'P0002';
  end if;

  v_grace_days := coalesce(p_grace_days, (app.config_value('license.default_grace_days') #>> '{}')::integer, 7);
  if v_grace_days < 0 or v_grace_days > 365 then
    raise exception 'grace days must be between 0 and 365' using errcode = '22023';
  end if;

  if v_type = 'trial' then
    v_status := 'trial';
    v_expires := coalesce(p_expires_at, v_start + make_interval(days => greatest(v_plan.trial_days, 1)));
  elsif v_type = 'lifetime' then
    v_status := 'active';
    v_expires := coalesce(p_expires_at, v_start + interval '100 years');
  else
    v_status := 'active';
    v_expires := coalesce(p_expires_at, app.plan_period_end(v_plan, v_start));
  end if;
  if v_expires <= v_start then
    raise exception 'license expiry must be after its start' using errcode = '22023';
  end if;

  select * into v_existing from public.licenses
  where tenant_id = p_tenant_id and status in ('trial', 'active', 'suspended')
  order by created_at desc limit 1 for update;
  if found then
    if not p_supersede then
      raise exception 'this business already has a current license (%); pass p_supersede=true to replace it',
        v_existing.license_key using errcode = '23505';
    end if;
    update public.licenses
      set status = 'cancelled', cancelled_at = now(), cancellation_reason = 'Superseded by a new license'
      where id = v_existing.id;
    insert into public.license_history (license_id, tenant_id, action, previous_state, new_state, performed_by, reason)
    values (v_existing.id, p_tenant_id, 'superseded', to_jsonb(v_existing),
            jsonb_build_object('status', 'cancelled'), v_admin.user_id, 'Superseded by a new license');
  end if;

  insert into public.licenses (
    tenant_id, plan_id, license_type, status, starts_at, expires_at, grace_days, grace_until,
    max_users, max_branches, max_warehouses, max_devices, auto_renew, renewal_date, notes, created_by
  ) values (
    p_tenant_id, v_plan.id, v_type, v_status, v_start, v_expires, v_grace_days,
    v_expires + make_interval(days => v_grace_days), p_max_users, p_max_branches, p_max_warehouses,
    p_max_devices, coalesce(p_auto_renew, false), v_expires::date, p_notes, v_admin.user_id
  ) returning * into v_license;
  if p_max_users is not null and (p_max_users < 0 or p_max_branches < 0 or p_max_warehouses < 0 or p_max_devices < 0) then
    raise exception 'license limits cannot be negative' using errcode = '22023';
  end if;

  update public.subscriptions set status = 'cancelled', cancel_at_period_end = true
    where tenant_id = p_tenant_id and status in ('trialing', 'active', 'past_due');
  insert into public.subscriptions (
    tenant_id, license_id, plan_id, status, billing_cycle, amount, currency,
    current_period_start, current_period_end
  ) values (
    p_tenant_id, v_license.id, v_plan.id,
    case when v_type = 'trial' then 'trialing' else 'active' end,
    v_plan.billing_cycle, case when v_type = 'trial' then 0 else v_plan.price end, v_plan.currency,
    v_start, v_expires
  );

  insert into public.license_history (license_id, tenant_id, action, previous_state, new_state, performed_by, reason)
  values (v_license.id, p_tenant_id, 'issued', null, to_jsonb(v_license), v_admin.user_id, p_notes);
  perform app.log_admin_action(
    v_admin, 'license.issued', p_tenant_id, 'license', v_license.id::text, null, to_jsonb(v_license),
    jsonb_build_object('superseded_license_id', v_existing.id, 'plan_code', v_plan.code)
  );
  return app.admin_license_payload(v_license.id);
end;
$$;

create or replace function public.admin_update_license(
  p_license_id uuid,
  p_changes jsonb,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin public.platform_admins;
  v_license public.licenses;
  v_previous jsonb;
  v_new public.licenses;
  v_plan public.subscription_plans;
  v_allowed text[] := array['max_users','max_branches','max_warehouses','max_devices','grace_days','starts_at','expires_at','auto_renew','renewal_date','notes','status'];
  v_key text;
  v_grace integer;
begin
  v_admin := app.assert_platform_admin(array['owner', 'admin', 'billing']);
  select * into v_license from public.licenses where id = p_license_id for update;
  if not found then
    raise exception 'license not found' using errcode = 'P0002';
  end if;
  if p_changes is null or jsonb_typeof(p_changes) <> 'object' then
    raise exception 'changes must be a JSON object' using errcode = '22023';
  end if;
  for v_key in select jsonb_object_keys(p_changes) loop
    if not (v_key = any (v_allowed)) then
      raise exception 'field % cannot be changed with this function', v_key using errcode = '22023';
    end if;
  end loop;
  if v_license.status = 'cancelled' then
    raise exception 'cancelled licenses cannot be modified' using errcode = '55000';
  end if;

  v_previous := to_jsonb(v_license);
  v_new := v_license;

  if p_changes ? 'max_users' then v_new.max_users := (p_changes ->> 'max_users')::integer; end if;
  if p_changes ? 'max_branches' then v_new.max_branches := (p_changes ->> 'max_branches')::integer; end if;
  if p_changes ? 'max_warehouses' then v_new.max_warehouses := (p_changes ->> 'max_warehouses')::integer; end if;
  if p_changes ? 'max_devices' then v_new.max_devices := (p_changes ->> 'max_devices')::integer; end if;
  if p_changes ? 'grace_days' then v_new.grace_days := (p_changes ->> 'grace_days')::integer; end if;
  if p_changes ? 'starts_at' then v_new.starts_at := (p_changes ->> 'starts_at')::timestamptz; end if;
  if p_changes ? 'expires_at' then v_new.expires_at := (p_changes ->> 'expires_at')::timestamptz; end if;
  if p_changes ? 'auto_renew' then v_new.auto_renew := (p_changes ->> 'auto_renew')::boolean; end if;
  if p_changes ? 'renewal_date' then v_new.renewal_date := (p_changes ->> 'renewal_date')::date; end if;
  if p_changes ? 'notes' then v_new.notes := p_changes ->> 'notes'; end if;
  if p_changes ? 'status' then
    v_new.status := (p_changes ->> 'status')::public.license_status;
    if v_new.status not in ('trial', 'active', 'suspended') then
      raise exception 'status can only be set to trial, active or suspended here' using errcode = '22023';
    end if;
  end if;

  if v_new.max_users is not null and v_new.max_users < 0
     or v_new.max_branches is not null and v_new.max_branches < 0
     or v_new.max_warehouses is not null and v_new.max_warehouses < 0
     or v_new.max_devices is not null and v_new.max_devices < 0 then
    raise exception 'license limits cannot be negative' using errcode = '22023';
  end if;
  if v_new.grace_days < 0 or v_new.grace_days > 365 then
    raise exception 'grace days must be between 0 and 365' using errcode = '22023';
  end if;
  if v_new.expires_at <= v_new.starts_at then
    raise exception 'license expiry must be after its start' using errcode = '22023';
  end if;
  v_grace := v_new.grace_days;
  v_new.grace_until := v_new.expires_at + make_interval(days => v_grace);

  update public.licenses set
    max_users = v_new.max_users, max_branches = v_new.max_branches,
    max_warehouses = v_new.max_warehouses, max_devices = v_new.max_devices,
    grace_days = v_new.grace_days, starts_at = v_new.starts_at, expires_at = v_new.expires_at,
    grace_until = v_new.grace_until, auto_renew = v_new.auto_renew, renewal_date = v_new.renewal_date,
    notes = v_new.notes, status = v_new.status
  where id = p_license_id;

  update public.subscriptions
    set current_period_start = v_new.starts_at, current_period_end = v_new.expires_at,
        status = case when v_new.status = 'suspended' then status
                      when v_license.license_type = 'trial' then 'trialing' else 'active' end
    where license_id = p_license_id;

  perform app.record_license_change(v_license, v_previous, 'updated', p_reason, v_admin);
  return app.admin_license_payload(p_license_id);
end;
$$;

create or replace function public.admin_extend_license(
  p_license_id uuid,
  p_days integer default null,
  p_new_expires_at timestamptz default null,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin public.platform_admins;
  v_license public.licenses;
  v_previous jsonb;
  v_new_expires timestamptz;
  v_base timestamptz;
begin
  v_admin := app.assert_platform_admin(array['owner', 'admin', 'billing']);
  select * into v_license from public.licenses where id = p_license_id for update;
  if not found then
    raise exception 'license not found' using errcode = 'P0002';
  end if;
  if v_license.status = 'cancelled' then
    raise exception 'cancelled licenses cannot be extended' using errcode = '55000';
  end if;
  if p_days is null and p_new_expires_at is null then
    raise exception 'provide either days or a new expiry date' using errcode = '22023';
  end if;
  if p_days is not null and (p_days <= 0 or p_days > 3650) then
    raise exception 'days must be between 1 and 3650' using errcode = '22023';
  end if;
  v_base := greatest(v_license.expires_at, now());
  v_new_expires := coalesce(p_new_expires_at, v_base + make_interval(days => p_days));
  if v_new_expires <= v_license.expires_at then
    raise exception 'the new expiry (%) must be after the current expiry (%)', v_new_expires, v_license.expires_at
      using errcode = '22023';
  end if;
  v_previous := to_jsonb(v_license);

  update public.licenses
    set expires_at = v_new_expires,
        grace_until = v_new_expires + make_interval(days => grace_days),
        renewal_date = v_new_expires::date,
        status = case when status = 'suspended' then 'suspended'::public.license_status
                      when license_type = 'trial' then 'trial'::public.license_status
                      else 'active'::public.license_status end
    where id = p_license_id;

  update public.subscriptions
    set current_period_end = v_new_expires,
        status = case when status = 'cancelled' then status
                      when (select license_type from public.licenses where id = p_license_id) = 'trial' then 'trialing'
                      else 'active' end
    where license_id = p_license_id;

  perform app.record_license_change(v_license, v_previous, 'extended', p_reason, v_admin);
  return app.admin_license_payload(p_license_id);
end;
$$;

create or replace function public.admin_renew_license(p_license_id uuid, p_reason text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin public.platform_admins;
  v_license public.licenses;
  v_plan public.subscription_plans;
  v_previous jsonb;
  v_base timestamptz;
  v_new_expires timestamptz;
begin
  v_admin := app.assert_platform_admin(array['owner', 'admin', 'billing']);
  select * into v_license from public.licenses where id = p_license_id for update;
  if not found then
    raise exception 'license not found' using errcode = 'P0002';
  end if;
  if v_license.status = 'cancelled' then
    raise exception 'cancelled licenses cannot be renewed' using errcode = '55000';
  end if;
  select * into v_plan from public.subscription_plans where id = v_license.plan_id;
  if v_plan.billing_cycle = 'one_time' then
    raise exception 'one-time licenses cannot be renewed; issue a new license instead' using errcode = '55000';
  end if;
  v_base := greatest(v_license.expires_at, now());
  v_new_expires := app.plan_period_end(v_plan, v_base);
  v_previous := to_jsonb(v_license);

  update public.licenses
    set expires_at = v_new_expires,
        grace_until = v_new_expires + make_interval(days => grace_days),
        renewal_date = v_new_expires::date,
        status = case when status = 'suspended' then 'suspended'::public.license_status else 'active'::public.license_status end
    where id = p_license_id;

  update public.subscriptions
    set current_period_start = v_base, current_period_end = v_new_expires,
        status = case when status = 'cancelled' then status else 'active' end
    where license_id = p_license_id;

  perform app.record_license_change(v_license, v_previous, 'renewed', p_reason, v_admin);
  return app.admin_license_payload(p_license_id);
end;
$$;

create or replace function public.admin_change_plan(
  p_license_id uuid,
  p_plan_code text,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin public.platform_admins;
  v_license public.licenses;
  v_plan public.subscription_plans;
  v_previous jsonb;
begin
  v_admin := app.assert_platform_admin(array['owner', 'admin', 'billing']);
  select * into v_license from public.licenses where id = p_license_id for update;
  if not found then
    raise exception 'license not found' using errcode = 'P0002';
  end if;
  if v_license.status = 'cancelled' then
    raise exception 'cancelled licenses cannot change plan' using errcode = '55000';
  end if;
  select * into v_plan from public.subscription_plans where code = p_plan_code and is_active;
  if not found then
    raise exception 'subscription plan % not found or inactive', p_plan_code using errcode = 'P0002';
  end if;
  v_previous := to_jsonb(v_license);

  update public.licenses set plan_id = v_plan.id where id = p_license_id;
  update public.subscriptions
    set plan_id = v_plan.id, billing_cycle = v_plan.billing_cycle,
        amount = case when (select license_type from public.licenses where id = p_license_id) = 'trial' then 0 else v_plan.price end,
        currency = v_plan.currency
    where license_id = p_license_id;

  perform app.record_license_change(v_license, v_previous, 'plan_changed', p_reason, v_admin);
  return app.admin_license_payload(p_license_id);
end;
$$;

create or replace function public.admin_suspend_license(p_license_id uuid, p_reason text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin public.platform_admins;
  v_license public.licenses;
  v_previous jsonb;
begin
  v_admin := app.assert_platform_admin(array['owner', 'admin', 'support', 'billing']);
  select * into v_license from public.licenses where id = p_license_id for update;
  if not found then
    raise exception 'license not found' using errcode = 'P0002';
  end if;
  if v_license.status = 'cancelled' then
    raise exception 'cancelled licenses cannot be suspended' using errcode = '55000';
  end if;
  if v_license.status = 'suspended' then
    return app.admin_license_payload(p_license_id);
  end if;
  v_previous := to_jsonb(v_license);
  update public.licenses set status = 'suspended' where id = p_license_id;
  perform app.record_license_change(v_license, v_previous, 'suspended', p_reason, v_admin);
  return app.admin_license_payload(p_license_id);
end;
$$;

create or replace function public.admin_reactivate_license(p_license_id uuid, p_reason text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin public.platform_admins;
  v_license public.licenses;
  v_previous jsonb;
begin
  v_admin := app.assert_platform_admin(array['owner', 'admin', 'billing']);
  select * into v_license from public.licenses where id = p_license_id for update;
  if not found then
    raise exception 'license not found' using errcode = 'P0002';
  end if;
  if v_license.status <> 'suspended' then
    raise exception 'only suspended licenses can be reactivated' using errcode = '55000';
  end if;
  v_previous := to_jsonb(v_license);
  update public.licenses
    set status = case when license_type = 'trial' then 'trial'::public.license_status else 'active'::public.license_status end
    where id = p_license_id;
  perform app.record_license_change(v_license, v_previous, 'reactivated', p_reason, v_admin);
  return app.admin_license_payload(p_license_id);
end;
$$;

create or replace function public.admin_cancel_license(p_license_id uuid, p_reason text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin public.platform_admins;
  v_license public.licenses;
  v_previous jsonb;
begin
  v_admin := app.assert_platform_admin(array['owner', 'admin', 'billing']);
  select * into v_license from public.licenses where id = p_license_id for update;
  if not found then
    raise exception 'license not found' using errcode = 'P0002';
  end if;
  if v_license.status = 'cancelled' then
    return app.admin_license_payload(p_license_id);
  end if;
  v_previous := to_jsonb(v_license);
  update public.licenses
    set status = 'cancelled', cancelled_at = now(), cancellation_reason = p_reason
    where id = p_license_id;
  update public.subscriptions set status = 'cancelled', cancel_at_period_end = true where license_id = p_license_id;
  perform app.record_license_change(v_license, v_previous, 'cancelled', p_reason, v_admin);
  return app.admin_license_payload(p_license_id);
end;
$$;

-- ---------------------------------------------------------------------------
-- Plans
-- ---------------------------------------------------------------------------
create or replace function public.admin_list_plans()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_admin public.platform_admins;
begin
  v_admin := app.assert_platform_admin();
  return coalesce((
    select jsonb_agg(to_jsonb(p) order by p.sort_order, p.price)
    from public.subscription_plans p
  ), '[]'::jsonb);
end;
$$;

create or replace function public.admin_upsert_plan(p_plan jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin public.platform_admins;
  v_previous jsonb;
  v_existing public.subscription_plans;
  v_row public.subscription_plans;
  v_code text := nullif(btrim(coalesce(p_plan ->> 'code', '')), '');
  v_name text := nullif(btrim(coalesce(p_plan ->> 'name', '')), '');
begin
  v_admin := app.assert_platform_admin(array['owner', 'admin']);
  if p_plan is null or jsonb_typeof(p_plan) <> 'object' then
    raise exception 'plan must be a JSON object' using errcode = '22023';
  end if;
  if v_code is null or v_code !~ '^[a-z0-9_]+$' then
    raise exception 'plan code must contain lowercase letters, digits and underscores' using errcode = '22023';
  end if;
  select * into v_existing from public.subscription_plans where code = v_code for update;
  if found then
    v_previous := to_jsonb(v_existing);
    update public.subscription_plans set
      name = coalesce(v_name, name),
      name_ar = coalesce(p_plan ->> 'name_ar', name_ar),
      description = coalesce(p_plan ->> 'description', description),
      price = coalesce((p_plan ->> 'price')::numeric, price),
      currency = coalesce(p_plan ->> 'currency', currency),
      billing_cycle = coalesce(p_plan ->> 'billing_cycle', billing_cycle),
      trial_days = coalesce((p_plan ->> 'trial_days')::integer, trial_days),
      max_users = case when p_plan ? 'max_users' then (p_plan ->> 'max_users')::integer else max_users end,
      max_branches = case when p_plan ? 'max_branches' then (p_plan ->> 'max_branches')::integer else max_branches end,
      max_warehouses = case when p_plan ? 'max_warehouses' then (p_plan ->> 'max_warehouses')::integer else max_warehouses end,
      max_devices = case when p_plan ? 'max_devices' then (p_plan ->> 'max_devices')::integer else max_devices end,
      features = case when p_plan ? 'features' then p_plan -> 'features' else features end,
      is_active = coalesce((p_plan ->> 'is_active')::boolean, is_active),
      is_self_service = coalesce((p_plan ->> 'is_self_service')::boolean, is_self_service),
      sort_order = coalesce((p_plan ->> 'sort_order')::integer, sort_order)
    where code = v_code
    returning * into v_row;
  else
    if v_name is null then
      raise exception 'a name is required for a new plan' using errcode = '22023';
    end if;
    insert into public.subscription_plans (
      code, name, name_ar, description, price, currency, billing_cycle, trial_days,
      max_users, max_branches, max_warehouses, max_devices, features, is_active, is_self_service, sort_order
    ) values (
      v_code, v_name, coalesce(p_plan ->> 'name_ar', ''), coalesce(p_plan ->> 'description', ''),
      coalesce((p_plan ->> 'price')::numeric, 0), coalesce(p_plan ->> 'currency', 'USD'),
      coalesce(p_plan ->> 'billing_cycle', 'monthly'), coalesce((p_plan ->> 'trial_days')::integer, 0),
      (p_plan ->> 'max_users')::integer, (p_plan ->> 'max_branches')::integer,
      (p_plan ->> 'max_warehouses')::integer, (p_plan ->> 'max_devices')::integer,
      coalesce(p_plan -> 'features', '{}'::jsonb), coalesce((p_plan ->> 'is_active')::boolean, true),
      coalesce((p_plan ->> 'is_self_service')::boolean, false), coalesce((p_plan ->> 'sort_order')::integer, 0)
    ) returning * into v_row;
  end if;

  if v_row.price < 0 or v_row.trial_days < 0 or v_row.max_users < 0 or v_row.max_branches < 0
     or v_row.max_warehouses < 0 or v_row.max_devices < 0 then
    raise exception 'plan numeric values cannot be negative' using errcode = '22023';
  end if;

  perform app.log_admin_action(
    v_admin, case when v_previous is null then 'plan.created' else 'plan.updated' end,
    null, 'subscription_plan', v_row.id::text, v_previous, to_jsonb(v_row), '{}'::jsonb
  );
  return to_jsonb(v_row);
end;
$$;

-- ---------------------------------------------------------------------------
-- Platform admins & audit log browsing
-- ---------------------------------------------------------------------------
create or replace function public.admin_list_admins()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_admin public.platform_admins;
begin
  v_admin := app.assert_platform_admin();
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'user_id', pa.user_id, 'role', pa.role, 'is_active', pa.is_active,
      'email', u.email, 'full_name', p.full_name, 'created_at', pa.created_at
    ) order by pa.created_at)
    from public.platform_admins pa
    left join auth.users u on u.id = pa.user_id
    left join public.profiles p on p.id = pa.user_id
  ), '[]'::jsonb);
end;
$$;

create or replace function public.admin_set_platform_admin(
  p_user_email text,
  p_role public.admin_role,
  p_is_active boolean default true,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin public.platform_admins;
  v_user_id uuid;
  v_previous jsonb;
  v_existing public.platform_admins;
  v_owners integer;
begin
  v_admin := app.assert_platform_admin(array['owner']);
  select u.id into v_user_id from auth.users u where lower(u.email) = lower(btrim(coalesce(p_user_email, ''))) limit 1;
  if v_user_id is null then
    raise exception 'no user account found for that email' using errcode = 'P0002';
  end if;
  select * into v_existing from public.platform_admins where user_id = v_user_id for update;
  if found then
    v_previous := to_jsonb(v_existing);
    if v_existing.role = 'owner' and v_existing.is_active and (p_role <> 'owner' or not p_is_active) then
      select count(*) into v_owners from public.platform_admins where role = 'owner' and is_active and user_id <> v_user_id;
      if v_owners = 0 then
        raise exception 'the last active platform owner cannot be demoted or deactivated' using errcode = '55000';
      end if;
    end if;
    update public.platform_admins set role = p_role, is_active = p_is_active where user_id = v_user_id;
  else
    insert into public.platform_admins (user_id, role, is_active, created_by)
    values (v_user_id, p_role, p_is_active, v_admin.user_id);
  end if;
  perform app.log_admin_action(
    v_admin, 'platform_admin.updated', null, 'platform_admin', v_user_id::text, v_previous,
    (select to_jsonb(pa) from public.platform_admins pa where pa.user_id = v_user_id),
    jsonb_build_object('reason', p_reason)
  );
  return (select to_jsonb(pa) from public.platform_admins pa where pa.user_id = v_user_id);
end;
$$;

create or replace function public.admin_list_audit_logs(
  p_limit integer default 50,
  p_offset integer default 0,
  p_tenant_id uuid default null,
  p_action text default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_admin public.platform_admins;
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 200);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_total bigint;
  v_items jsonb;
begin
  v_admin := app.assert_platform_admin();
  select count(*) into v_total from public.admin_audit_logs al
  where (p_tenant_id is null or al.tenant_id = p_tenant_id)
    and (p_action is null or btrim(p_action) = '' or al.action = p_action);
  select coalesce(jsonb_agg(row_to_json(x) order by x.created_at desc), '[]'::jsonb) into v_items
  from (
    select al.id, al.admin_user_id, coalesce(p.full_name, u.email, 'Unknown admin') as admin_name,
           u.email as admin_email, al.action, al.tenant_id, t.name as tenant_name,
           al.target_type, al.target_id, al.previous_state, al.new_state, al.metadata, al.created_at
    from public.admin_audit_logs al
    left join public.profiles p on p.id = al.admin_user_id
    left join auth.users u on u.id = al.admin_user_id
    left join public.tenants t on t.id = al.tenant_id
    where (p_tenant_id is null or al.tenant_id = p_tenant_id)
      and (p_action is null or btrim(p_action) = '' or al.action = p_action)
    order by al.created_at desc
    limit v_limit offset v_offset
  ) x;
  return jsonb_build_object('items', v_items, 'total', v_total, 'limit', v_limit, 'offset', v_offset);
end;
$$;
