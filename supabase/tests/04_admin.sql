-- 04: Super Admin operations — MFA enforcement, role-based authorization,
--     tenant management, genuine licensing lifecycle, configurable plans, audit trail
begin;

select tests.as_postgres();
select tests.create_user('platform.owner@professor.test', 'Platform Owner') as u_admin \gset
select tests.create_user('platform.billing@professor.test', 'Billing Admin') as u_billing \gset
select tests.create_user('platform.support@professor.test', 'Support Agent') as u_support \gset
select tests.create_user('tenant.owner@professor.test', 'Tenant Owner') as u_tenant \gset
select tests.create_user('second.owner@professor.test', 'Second Owner') as u_second \gset

-- Bootstrap the first platform owner through the service-role-only helper.
select tests.create_user('bootstrap@professor.test', 'Bootstrap Owner') as u_boot \gset
select public.bootstrap_platform_admin('bootstrap@professor.test', 'owner') as boot \gset
select tests.eq((:'boot'::jsonb ->> 'role'), 'owner', 'first platform owner bootstrapped');
select tests.eq((:'boot'::jsonb ->> 'is_active'), 'true', 'bootstrapped owner is active');
select tests.throws(
  'select public.bootstrap_platform_admin(''bootstrap@professor.test'', ''owner'')',
  '55000', 'bootstrap helper refuses once an owner exists');
delete from public.platform_admins where user_id = :'u_boot';

-- Seed additional platform admins directly in SQL (never possible through the API).
insert into public.platform_admins (user_id, role, is_active) values
  (:'u_admin', 'owner', true),
  (:'u_billing', 'billing', true),
  (:'u_support', 'support', true);

-- A regular business registers itself
select tests.login(:'u_tenant', 'aal1', 'tenant.owner@professor.test');
select public.register_tenant('Corner Shop', 'SA', 'SAR', 'Asia/Riyadh') as reg \gset
select tests.as_postgres();
select (:'reg'::jsonb ->> 'tenant_id') as ta \gset

-- ---------------------------------------------------------------------------
-- Authorization gates
-- ---------------------------------------------------------------------------
select tests.anon();
select tests.throws('select public.admin_dashboard_stats()', '42501', 'anon cannot call admin RPCs');

select tests.login(:'u_tenant', 'aal2', 'tenant.owner@professor.test');
select tests.throws('select public.admin_dashboard_stats()', '42501', 'regular tenant owner is not a platform admin');
select tests.throws(
  'select public.bootstrap_platform_admin(''tenant.owner@professor.test'', ''owner'', true)',
  '42501', 'authenticated client cannot execute the bootstrap helper');
select tests.throws(format('select public.admin_get_tenant(%L)', :'ta'), '42501', 'tenant owner cannot inspect tenants');
select tests.eq((select count(*)::text from public.admin_audit_logs), '0', 'tenant owner sees zero platform audit logs (RLS)');
select tests.eq((select count(*)::text from public.tenants), '1', 'tenant owner sees only own business (RLS)');
select tests.eq((select count(*)::text from public.platform_admins), '0', 'tenant owner cannot read platform admins (RLS)');
select tests.eq((select count(*)::text from public.licenses), '1', 'tenant owner sees only own license (RLS)');

-- Platform admin without MFA (AAL1) is denied
select tests.login(:'u_admin', 'aal1', 'platform.owner@professor.test');
select tests.throws('select public.admin_dashboard_stats()', '42501', 'AAL1 admin session rejected while MFA required');
select tests.throws('select public.admin_list_tenants()', '42501', 'AAL1 admin cannot list tenants');

-- With MFA (AAL2) the dashboard works and is computed from real data
select tests.login(:'u_admin', 'aal2', 'platform.owner@professor.test');
select public.admin_dashboard_stats() as dash \gset
select tests.eq((:'dash'::jsonb ->> 'total_businesses'), '1', 'dashboard counts the registered business');
select tests.eq((:'dash'::jsonb ->> 'trial_accounts'), '1', 'dashboard counts trial accounts');
select tests.ok((:'dash'::jsonb ->> 'total_users')::integer >= 5, 'dashboard counts users');
select tests.ok((:'dash'::jsonb -> 'recent_tenants' -> 0 ->> 'name') = 'Corner Shop', 'recent tenants populated');
select tests.ok((:'dash'::jsonb ->> 'total_businesses') is not null, 'dashboard returns stats');
select tests.eq((select count(*)::text from public.tenants where name = 'Corner Shop'), '1', 'admin RLS sees all tenants');

-- ---------------------------------------------------------------------------
-- Listing, search, detail
-- ---------------------------------------------------------------------------
select public.admin_list_tenants('corner') as list1 \gset
select tests.eq((:'list1'::jsonb ->> 'total'), '1', 'search finds business by name');
select tests.eq((:'list1'::jsonb -> 'items' -> 0 ->> 'name'), 'Corner Shop', 'list returns the business');
select tests.eq((:'list1'::jsonb -> 'items' -> 0 -> 'entitlements' ->> 'effective_status'), 'trial', 'list exposes license status');
select public.admin_list_tenants('no-such-business') as list2 \gset
select tests.eq((:'list2'::jsonb ->> 'total'), '0', 'search misses unknown business');
select tests.throws('select public.admin_list_tenants(null, ''bogus'')', '22023', 'invalid status filter rejected');

select public.admin_get_tenant(:'ta') as detail \gset
select tests.eq((:'detail'::jsonb -> 'tenant' ->> 'name'), 'Corner Shop', 'tenant detail');
select tests.eq((:'detail'::jsonb -> 'members' -> 0 ->> 'role_key'), 'owner', 'tenant detail lists owner');
select tests.eq((:'detail'::jsonb -> 'licenses' -> 0 ->> 'status'), 'trial', 'tenant detail lists trial license');
select tests.throws(format('select public.admin_get_tenant(%L)', gen_random_uuid()), 'P0002', 'unknown tenant rejected');

-- ---------------------------------------------------------------------------
-- Tenant status management and role restrictions
-- ---------------------------------------------------------------------------
select public.admin_update_tenant_status(:'ta', 'suspended', 'Suspected fraud') as susp \gset
select tests.eq((:'susp'::jsonb ->> 'status'), 'suspended', 'tenant suspended');
select tests.eq((app.license_entitlements(:'ta') ->> 'access_mode'), 'blocked', 'suspended tenant is blocked');
select tests.eq((app.license_entitlements(:'ta') ->> 'reason'), 'tenant_suspended', 'suspension reason reported');
select tests.login(:'u_tenant', 'aal1', 'tenant.owner@professor.test');
select tests.eq((select count(*)::text from public.customers), '0', 'suspended tenant sees no data');
select tests.as_postgres();
select tests.eq((select count(*)::text from public.tenants where id = :'ta'), '1', 'rows still exist while suspended');

select tests.login(:'u_admin', 'aal2', 'platform.owner@professor.test');
select public.admin_update_tenant_status(:'ta', 'active', 'Cleared') as act \gset
select tests.eq((:'act'::jsonb ->> 'status'), 'active', 'tenant reactivated');
select tests.eq((app.license_entitlements(:'ta') ->> 'access_mode'), 'full', 'reactivated tenant regains access');

-- Support can suspend/resume tenants but cannot cancel or delete them
select tests.login(:'u_support', 'aal2', 'platform.support@professor.test');
select public.admin_update_tenant_status(:'ta', 'suspended', 'Support hold');
select public.admin_update_tenant_status(:'ta', 'active', 'Support release');
select tests.throws(format('select public.admin_update_tenant_status(%L, ''cancelled'', ''nope'')', :'ta'), '42501', 'support cannot cancel a tenant');
select tests.throws(format('select public.admin_delete_tenant(%L, ''Corner Shop'', ''bad'')', :'ta'), '42501', 'support cannot delete a tenant');
select tests.throws('select public.admin_upsert_plan(''{"code":"x_plan","name":"X"}''::jsonb)', '42501', 'support cannot edit plans');
select tests.throws(format('select public.admin_issue_license(%L, ''basic'')', :'ta'), '42501', 'support cannot issue licenses');

-- Billing can manage licenses/plans but not tenant status
select tests.login(:'u_billing', 'aal2', 'platform.billing@professor.test');
select tests.throws(format('select public.admin_update_tenant_status(%L, ''suspended'', ''x'')', :'ta'), '42501', 'billing cannot suspend tenants');
select tests.throws(format('select public.admin_delete_tenant(%L, ''Corner Shop'', ''x'')', :'ta'), '42501', 'billing cannot delete tenants');
select tests.throws('select public.admin_set_platform_admin(''platform.support@professor.test'', ''billing'')', '42501', 'billing cannot change platform admins');

-- ---------------------------------------------------------------------------
-- Licensing lifecycle
-- ---------------------------------------------------------------------------
select tests.login(:'u_admin', 'aal2', 'platform.owner@professor.test');
select public.admin_issue_license(:'ta', 'professional', 'paid', now(), null, null, null, null, null, null, true, 'Annual deal', true) as lic \gset
select (:'lic'::jsonb -> 'license' ->> 'id') as lic_id \gset
select tests.eq((:'lic'::jsonb -> 'entitlements' ->> 'effective_status'), 'active', 'issued license active');
select tests.eq((:'lic'::jsonb -> 'entitlements' ->> 'plan_code'), 'professional', 'plan applied');
select tests.eq((:'lic'::jsonb -> 'entitlements' ->> 'max_users'), '20', 'license inherits plan limit');
select tests.ok((:'lic'::jsonb -> 'history') is not null, 'history returned');
select tests.eq((select count(*)::text from public.license_history where tenant_id = :'ta' and action in ('issued', 'superseded')), '2', 'license history records issue and supersede');
select tests.eq((select count(*)::text from public.licenses where tenant_id = :'ta' and status = 'cancelled'), '1', 'prior trial superseded (cancelled)');
select tests.eq((select count(*)::text from public.licenses where tenant_id = :'ta'), '2', 'both license records retained');
select tests.throws(format('select public.admin_issue_license(%L, ''basic'')', :'ta'), '23505', 'second current license blocked without supersede');
select tests.throws(format('select public.admin_issue_license(%L, ''nope_plan'')', :'ta'), 'P0002', 'unknown plan rejected');

-- Extend by 30 days
select (select expires_at from public.licenses where id = :'lic_id') as old_exp \gset
select public.admin_extend_license(:'lic_id', 30, null, 'Goodwill') as ext \gset
select tests.ok(((:'ext'::jsonb -> 'license' ->> 'expires_at')::timestamptz) > :'old_exp'::timestamptz, 'extension increases expiry');
select tests.eq((:'ext'::jsonb -> 'license' ->> 'status'), 'active', 'extended license remains active');
select tests.throws(format('select public.admin_extend_license(%L, 0)', :'lic_id'), '22023', 'zero-day extension rejected');

-- Suspend -> blocked; tenant cannot read or write
select public.admin_suspend_license(:'lic_id', 'Payment overdue') as lsup \gset
select tests.eq((:'lsup'::jsonb -> 'entitlements' ->> 'effective_status'), 'suspended', 'license suspended');
select tests.eq((:'lsup'::jsonb -> 'entitlements' ->> 'access_mode'), 'blocked', 'suspended license blocks access');
select tests.login(:'u_tenant', 'aal1', 'tenant.owner@professor.test');
select tests.throws(format('insert into public.customers (tenant_id, name) values (%L, ''Blocked'')', :'ta'), '42501', 'suspended license blocks writes');
select tests.eq((select count(*)::text from public.customers), '0', 'suspended license hides tenant data');
select tests.as_postgres();
select tests.login(:'u_support', 'aal2', 'platform.support@professor.test');
select tests.throws(format('select public.admin_reactivate_license(%L, ''x'')', :'lic_id'), '42501', 'support cannot reactivate licenses');
select public.admin_suspend_license(:'lic_id', 'Support hold') as lsup2 \gset
select tests.eq((:'lsup2'::jsonb -> 'license' ->> 'status'), 'suspended', 'support may suspend a license');
select tests.as_postgres();

-- Billing reactivates, extends and changes plan
select tests.login(:'u_billing', 'aal2', 'platform.billing@professor.test');
select public.admin_reactivate_license(:'lic_id', 'Payment received') as lreact \gset
select tests.eq((:'lreact'::jsonb -> 'entitlements' ->> 'effective_status'), 'active', 'billing reactivates license');
select tests.throws(format('select public.admin_reactivate_license(%L)', :'lic_id'), '55000', 'active license cannot be "reactivated"');
select public.admin_renew_license(:'lic_id', 'Auto-renew') as lren \gset
select tests.ok(((:'lren'::jsonb -> 'license' ->> 'renewal_date')::date) > current_date, 'renewal moves expiry forward');
select public.admin_change_plan(:'lic_id', 'enterprise', 'Upgrade') as lplan \gset
select tests.eq((:'lplan'::jsonb -> 'entitlements' ->> 'plan_code'), 'enterprise', 'plan changed');
select tests.eq((:'lplan'::jsonb -> 'entitlements' ->> 'max_users'), null, 'enterprise has unlimited users');
select public.admin_update_license(:'lic_id', '{"max_users": 50, "grace_days": 10, "notes": "Negotiated"}'::jsonb, 'Custom terms') as lupd \gset
select tests.eq((:'lupd'::jsonb -> 'license' ->> 'max_users'), '50', 'license limit override stored');
select tests.eq((:'lupd'::jsonb -> 'entitlements' ->> 'max_users'), '50', 'override takes precedence over plan');
select tests.throws(format('select public.admin_update_license(%L, ''{"plan_id": "x"}''::jsonb, ''x'')', :'lic_id'), '22023', 'arbitrary fields rejected by update_license');

-- Cancel
select tests.login(:'u_admin', 'aal2', 'platform.owner@professor.test');
select public.admin_cancel_license(:'lic_id', 'Customer left') as lcan \gset
select tests.eq((:'lcan'::jsonb -> 'license' ->> 'status'), 'cancelled', 'license cancelled');
select tests.eq((:'lcan'::jsonb -> 'entitlements' ->> 'access_mode'), 'blocked', 'cancelled license blocks access');
select tests.throws(format('select public.admin_extend_license(%L, 5)', :'lic_id'), '55000', 'cancelled license cannot be extended');
select tests.throws(format('select public.admin_update_license(%L, ''{"notes":"x"}''::jsonb)', :'lic_id'), '55000', 'cancelled license is immutable');
select tests.eq((select count(*)::text from public.license_history where license_id = :'lic_id' and action = 'issued'), '1', 'history preserved');

-- Re-issue a fresh license so the tenant can be deleted later
select public.admin_issue_license(:'ta', 'basic', 'paid', now(), now() + interval '30 days', 3) as lic2 \gset
select (:'lic2'::jsonb -> 'license' ->> 'id') as lic2_id \gset
select tests.eq((:'lic2'::jsonb -> 'entitlements' ->> 'effective_status'), 'active', 'new license active after cancellation');

-- ---------------------------------------------------------------------------
-- Configurable plans (not hardcoded in the client)
-- ---------------------------------------------------------------------------
select public.admin_upsert_plan('{"code":"starter_test","name":"Starter Test","name_ar":"تجربة","price":9.5,"currency":"USD","billing_cycle":"monthly","trial_days":7,"max_users":3,"max_branches":1,"max_warehouses":2,"max_devices":3,"features":{"pos":true,"reports":"basic"},"is_active":true}'::jsonb) as plan1 \gset
select tests.eq((:'plan1'::jsonb ->> 'code'), 'starter_test', 'new plan created');
select tests.eq((:'plan1'::jsonb ->> 'price'), '9.5000', 'plan price stored');
select public.admin_upsert_plan('{"code":"starter_test","price":12,"max_users":4}'::jsonb) as plan2 \gset
select tests.eq((:'plan2'::jsonb ->> 'price'), '12.0000', 'plan price updated');
select tests.eq((:'plan2'::jsonb ->> 'name'), 'Starter Test', 'unspecified fields preserved on update');
select public.admin_list_plans() as plans \gset
select tests.ok(jsonb_array_length(:'plans'::jsonb) >= 5, 'plans list includes seeded and custom plans');
select tests.throws('select public.admin_upsert_plan(''{"code":"Bad Code","name":"x"}''::jsonb)', '22023', 'invalid plan code rejected');
select tests.throws('select public.admin_upsert_plan(''{"code":"neg_plan","name":"Neg","price":-1}''::jsonb)', '23514', 'negative price rejected');

-- ---------------------------------------------------------------------------
-- Platform admin management and last-owner protection
-- ---------------------------------------------------------------------------
select public.admin_set_platform_admin('second.owner@professor.test', 'admin', true, 'New hire') as pa1 \gset
select tests.eq((:'pa1'::jsonb ->> 'role'), 'admin', 'second platform admin added');
select public.admin_list_admins() as admins \gset
select tests.ok(jsonb_array_length(:'admins'::jsonb) >= 4, 'admin list includes all admins');
select tests.throws(
  'select public.admin_set_platform_admin(''platform.owner@professor.test'', ''admin'', true, ''Demote'')',
  '55000', 'last active platform owner cannot be demoted');
select tests.throws(
  'select public.admin_set_platform_admin(''nobody@professor.test'', ''admin'', true, null)',
  'P0002', 'unknown user cannot be made admin');
-- A plain tenant user cannot promote themselves
select tests.login(:'u_tenant', 'aal2', 'tenant.owner@professor.test');
select tests.throws(
  'select public.admin_set_platform_admin(''tenant.owner@professor.test'', ''owner'', true, ''self'')',
  '42501', 'tenant user cannot self-promote');
select tests.as_postgres();

-- ---------------------------------------------------------------------------
-- Controlled soft delete
-- ---------------------------------------------------------------------------
select tests.login(:'u_admin', 'aal2', 'platform.owner@professor.test');
select tests.throws(format('select public.admin_delete_tenant(%L, ''Wrong Name'', ''Leaving'')', :'ta'), '22023', 'confirmation name must match');
select tests.throws(format('select public.admin_delete_tenant(%L, ''Corner Shop'', ''   '')', :'ta'), '22023', 'reason required');
select public.admin_delete_tenant(:'ta', 'Corner Shop', 'Business closed') as del \gset
select tests.eq((:'del'::jsonb ->> 'deleted'), 'true', 'tenant soft-deleted');
select tests.as_postgres();
select tests.ok((select deleted_at from public.tenants where id = :'ta') is not null, 'deleted_at set (records retained)');
select tests.eq((select status::text from public.tenants where id = :'ta'), 'cancelled', 'tenant status cancelled');
select tests.eq((select status::text from public.licenses where id = :'lic2_id'), 'cancelled', 'current license cancelled on delete');
select tests.eq((select count(*)::text from public.journal_entries where tenant_id = :'ta'), '0', 'financial tables retained (empty here)');
select tests.eq((select count(*)::text from public.customers where tenant_id = :'ta'), '0', 'no rows lost (records intact)');

-- ---------------------------------------------------------------------------
-- Admin audit trail
-- ---------------------------------------------------------------------------
select tests.login(:'u_admin', 'aal2', 'platform.owner@professor.test');
select public.admin_list_audit_logs(100, 0, null, null) as audit \gset
select tests.ok((:'audit'::jsonb ->> 'total')::integer >= 10, 'admin actions were audited');
select tests.eq((select count(*)::text from jsonb_array_elements(:'audit'::jsonb -> 'items') x where x ->> 'action' = 'tenant.deleted'), '1', 'deletion audited');
select public.admin_list_audit_logs(100, 0, :'ta', 'license.issued') as audit2 \gset
select tests.ok((:'audit2'::jsonb ->> 'total')::integer >= 2, 'audit log filters by tenant and action');
select tests.eq((select count(*)::text from public.admin_audit_logs where action = 'tenant.status_changed'), '4', 'tenant suspension/resumption audited for owner and support');
select tests.throws('select public.admin_delete_tenant(' || quote_literal(gen_random_uuid()) || ', ''x'', ''y'')', 'P0002', 'deleting unknown tenant rejected');

-- Soft-deleted tenant no longer appears in listings and its old licence cannot grant anything
select public.admin_list_tenants() as after_list \gset
select tests.eq((select count(*)::text from jsonb_array_elements(:'after_list'::jsonb -> 'items') x where x ->> 'id' = :'ta'), '0', 'deleted tenant hidden from list');
select tests.eq((app.license_entitlements(:'ta') ->> 'access_mode'), 'blocked', 'deleted tenant blocked');

-- Replaying delete is idempotent
select public.admin_delete_tenant(:'ta', 'Corner Shop', 'Business closed') as del2 \gset
select tests.eq((:'del2'::jsonb ->> 'unchanged'), 'true', 'repeated delete is a no-op');

select tests.ok(true, '04 admin & licensing');
rollback;
