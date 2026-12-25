-- 01: self-service registration, RLS tenant isolation, permissions, plan limits, licensing
begin;

select tests.as_postgres();
select tests.create_user('owner.a@example.com', 'Owner A') as ua \gset
select tests.create_user('owner.b@example.com', 'Owner B') as ub \gset
select tests.create_user('viewer.a@example.com', 'Viewer A') as uv \gset
select tests.create_user('extra.a@example.com', 'Extra A') as ue \gset

-- ---------------------------------------------------------------------------
-- Anonymous callers get nothing
-- ---------------------------------------------------------------------------
select tests.anon();
select tests.throws('select public.register_tenant(''Anon Biz'')', '42501', 'anon cannot register');
select tests.throws('select count(*) from public.tenants', '42501', 'anon cannot read tenants');

-- ---------------------------------------------------------------------------
-- Tenant A self-service registration
-- ---------------------------------------------------------------------------
select tests.login(:'ua', 'aal1', 'owner.a@example.com');
select public.register_tenant('Alpha Trading Co', 'YE', 'YER', 'Asia/Aden') as reg_a \gset
select tests.as_postgres();
select (:'reg_a'::jsonb ->> 'tenant_id') as ta \gset
select tests.ok(:'ta' is not null, 'tenant A created');
select tests.eq((select count(*)::text from public.chart_of_accounts where tenant_id = :'ta'), '25', 'chart of accounts seeded');
select tests.eq((select count(*)::text from public.warehouses where tenant_id = :'ta'), '1', 'default warehouse created');
select tests.eq((select count(*)::text from public.branches where tenant_id = :'ta'), '1', 'default branch created');
select tests.eq((select count(*)::text from public.cash_accounts where tenant_id = :'ta'), '1', 'default cash account created');
select tests.eq((select count(*)::text from public.fiscal_years where tenant_id = :'ta'), '1', 'fiscal year created');
select tests.eq((select count(*)::text from public.product_units where tenant_id = :'ta'), '4', 'default units created');
select tests.eq((select r.key from public.tenant_members tm join public.roles r on r.id = tm.role_id where tm.tenant_id = :'ta' and tm.user_id = :'ua'), 'owner', 'registrant is owner');
select tests.eq((select (app.license_entitlements(:'ta') ->> 'effective_status')), 'trial', 'trial license active');
select tests.eq((select (app.license_entitlements(:'ta') ->> 'access_mode')), 'full', 'trial access is full');
select tests.eq((select (app.license_entitlements(:'ta') ->> 'max_users')), '2', 'trial user limit inherited from plan');
select tests.ok(((app.license_entitlements(:'ta') ->> 'days_remaining')::integer between 13 and 14), 'trial days remaining');
select tests.eq((select count(*)::text from public.tenant_audit_logs where tenant_id = :'ta' and action = 'tenant.registered'), '1', 'registration audited');
select tests.eq((select count(*)::text from public.license_history where tenant_id = :'ta' and action = 'created'), '1', 'license history recorded');

-- Tenant B registration
select tests.login(:'ub', 'aal1', 'owner.b@example.com');
select public.register_tenant('Beta Supplies', 'SA', 'SAR', 'Asia/Riyadh') as reg_b \gset
select tests.as_postgres();
select (:'reg_b'::jsonb ->> 'tenant_id') as tb \gset
select tests.ok(:'tb' <> :'ta', 'tenants are distinct');

-- Owner A creates a customer through RLS-protected direct insert
select tests.login(:'ua', 'aal1', 'owner.a@example.com');
insert into public.customers (tenant_id, name, phone) values (:'ta', 'Customer A', '777000111') returning id as cust_a \gset
select tests.ok(:'cust_a' is not null, 'owner can insert customer');
select tests.ok((select code from public.customers where id = :'cust_a') = 'CUS-00001', 'customer code auto-generated');

-- Owner B cannot see or touch tenant A data
select tests.login(:'ub', 'aal1', 'owner.b@example.com');
select tests.eq((select count(*)::text from public.customers), '0', 'tenant B sees zero customers');
select tests.eq((select count(*)::text from public.tenants), '1', 'owner B sees only own tenant (RLS)');
select tests.eq((select count(*)::text from public.journal_entries where tenant_id = :'ta'), '0', 'tenant A ledger hidden from B');
select tests.eq((select count(*)::text from public.tenant_audit_logs where tenant_id = :'ta'), '0', 'tenant B sees no tenant A audit rows');
select tests.eq((select count(*)::text from public.chart_of_accounts where tenant_id = :'ta'), '0', 'tenant A accounts hidden from B');
update public.customers set name = 'Hacked' where id = :'cust_a';
select tests.eq((select count(*)::text from public.customers), '0', 'cross-tenant update affected nothing visible to B');
select tests.login(:'ua', 'aal1', 'owner.a@example.com');
select tests.eq((select name from public.customers where id = :'cust_a'), 'Customer A', 'customer A unchanged after cross-tenant update attempt');
select tests.as_postgres();
select tests.eq((select name from public.customers where id = :'cust_a'), 'Customer A', 'customer A unchanged (verified as owner)');

-- ---------------------------------------------------------------------------
-- Team, permissions, plan limits
-- ---------------------------------------------------------------------------
select tests.login(:'ua', 'aal1', 'owner.a@example.com');
select public.invite_tenant_member(:'ta', 'viewer.a@example.com', 'viewer') as member_v \gset
select tests.ok(:'member_v' is not null, 'viewer invited (existing account linked)');
select tests.throws(
  format('select public.invite_tenant_member(%L, %L, %L)', :'ta', 'extra.a@example.com', 'viewer'),
  'P0001', 'free trial user limit enforced');
-- Viewer can read tenant A customers but cannot write
select tests.login(:'uv', 'aal1', 'viewer.a@example.com');
select tests.eq((select count(*)::text from public.customers), '1', 'viewer reads own tenant customers');
select tests.throws(
  format('insert into public.customers (tenant_id, name) values (%L, %L)', :'ta', 'Viewer Customer'),
  '42501', 'viewer cannot insert customer');
update public.customers set name = 'Viewer Edit' where id = :'cust_a';
select tests.eq((app.has_permission(:'ta', 'sales.view'))::text, 'true', 'viewer has view permission');
select tests.eq((app.has_permission(:'ta', 'sales.confirm'))::text, 'false', 'viewer lacks confirm permission');
select tests.as_postgres();
select tests.eq((select name from public.customers where id = :'cust_a'), 'Customer A', 'viewer update blocked by RLS/permission');

-- Owner cannot self-update protected tenant columns
select tests.login(:'ua', 'aal1', 'owner.a@example.com');
select tests.eq(public.update_tenant_settings(:'ta', '{"invoice_footer": "Thank you"}'::jsonb) ->> 'invoice_footer', 'Thank you', 'settings updated via RPC');
select tests.throws(
  format('update public.tenants set status = ''cancelled'' where id = %L', :'ta'),
  '42501', 'owner cannot change tenant status directly');
update public.tenants set phone = '555000' where id = :'ta';
select tests.as_postgres();
select tests.eq((select phone from public.tenants where id = :'ta'), '555000', 'owner may update descriptive tenant fields');

-- ---------------------------------------------------------------------------
-- Licensing: grace, expiry (read-only), suspension, reactivation
-- ---------------------------------------------------------------------------
update public.licenses set starts_at = now() - interval '30 days', expires_at = now() - interval '1 day', grace_until = now() + interval '2 days'
where tenant_id = :'ta';
select tests.eq((app.license_entitlements(:'ta') ->> 'access_mode'), 'full', 'grace period keeps full access');
select tests.eq((app.license_entitlements(:'ta') ->> 'in_grace'), 'true', 'in_grace flag set');
select tests.eq((app.license_entitlements(:'ta') ->> 'effective_status'), 'trial', 'grace keeps stored status');

update public.licenses set expires_at = now() - interval '10 days', grace_until = now() - interval '3 days'
where tenant_id = :'ta';
select tests.eq((app.license_entitlements(:'ta') ->> 'effective_status'), 'expired', 'expired after grace');
select tests.eq((app.license_entitlements(:'ta') ->> 'access_mode'), 'read_only', 'expired license is read-only');
select tests.login(:'ua', 'aal1', 'owner.a@example.com');
select tests.eq((select count(*)::text from public.customers), '1', 'read-only tenant can still read');
select tests.throws(
  format('insert into public.customers (tenant_id, name) values (%L, %L)', :'ta', 'Expired Insert'),
  '42501', 'read-only tenant cannot insert');
select tests.as_postgres();

update public.licenses set status = 'suspended' where tenant_id = :'ta';
select tests.eq((app.license_entitlements(:'ta') ->> 'access_mode'), 'blocked', 'suspended license blocks access');
select tests.login(:'ua', 'aal1', 'owner.a@example.com');
select tests.eq((select count(*)::text from public.customers), '0', 'blocked tenant sees no rows');
select tests.as_postgres();

update public.licenses set status = 'trial', expires_at = now() + interval '5 days', grace_until = now() + interval '12 days'
where tenant_id = :'ta';
update public.tenants set status = 'suspended', suspended_at = now(), suspension_reason = 'test' where id = :'ta';
select tests.eq((app.license_entitlements(:'ta') ->> 'reason'), 'tenant_suspended', 'suspended tenant reason');
select tests.eq((app.license_entitlements(:'ta') ->> 'access_mode'), 'blocked', 'suspended tenant blocked');
update public.tenants set status = 'active', suspended_at = null, suspension_reason = null where id = :'ta';

-- //

select tests.ok(true, '01 registration / RLS / licensing');
rollback;
