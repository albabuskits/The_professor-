-- The Professor — 0015: platform defaults (config, permissions, roles, plans)

insert into public.app_config (key, value, description) values
  ('security.require_admin_mfa', 'true'::jsonb, 'Require AAL2 (MFA) for every Super Admin RPC'),
  ('expired_license_access_mode', '"read_only"'::jsonb, 'full | read_only | blocked after licence expiry and grace'),
  ('license.default_grace_days', '7'::jsonb, 'Grace period applied to newly issued licences'),
  ('default_plan_code', '"free_trial"'::jsonb, 'Plan offered on self-service registration'),
  ('inventory.allow_negative_stock', 'false'::jsonb, 'Reserved: negative stock is currently always rejected'),
  ('inventory.default_low_stock_threshold', '0'::jsonb, 'Fallback reorder threshold when product reorder_level is zero'),
  ('support.email', '"support@theprofessor.app"'::jsonb, 'Support contact shown in the apps')
on conflict (key) do nothing;

insert into public.permissions (key, category, description) values
  ('*', 'system', 'Wildcard — every permission (reserved for the business owner role)'),
  ('tenant.manage', 'tenant', 'Manage business profile, branches and subscription'),
  ('users.manage', 'tenant', 'Invite, update and remove team members'),
  ('accounting.view', 'accounting', 'View chart of accounts, journals and periods'),
  ('accounting.manage_accounts', 'accounting', 'Create and edit accounts and fiscal years'),
  ('accounting.post', 'accounting', 'Post manual journal entries'),
  ('accounting.reverse', 'accounting', 'Reverse posted journal entries'),
  ('accounting.close_period', 'accounting', 'Close and reopen accounting periods'),
  ('sales.view', 'sales', 'View sales documents'),
  ('sales.manage', 'sales', 'Create and edit draft sales documents'),
  ('sales.confirm', 'sales', 'Confirm sales invoices'),
  ('sales.return', 'sales', 'Create and confirm sales returns'),
  ('purchases.view', 'purchases', 'View purchase documents'),
  ('purchases.manage', 'purchases', 'Create and edit draft purchase documents'),
  ('purchases.confirm', 'purchases', 'Confirm purchase invoices'),
  ('inventory.view', 'inventory', 'View products, stock and movements'),
  ('inventory.manage', 'inventory', 'Create and edit products, categories, units and warehouses'),
  ('inventory.adjust', 'inventory', 'Post stock adjustments and inventory counts'),
  ('inventory.transfer', 'inventory', 'Create and complete stock transfers'),
  ('customers.view', 'parties', 'View customers'),
  ('customers.manage', 'parties', 'Create and edit customers'),
  ('suppliers.view', 'parties', 'View suppliers'),
  ('suppliers.manage', 'parties', 'Create and edit suppliers'),
  ('payments.view', 'finance', 'View payments, cash and bank accounts'),
  ('payments.manage', 'finance', 'Record payments, transfers, closings and reconciliations'),
  ('expenses.manage', 'finance', 'Create and confirm expenses'),
  ('reports.view', 'reports', 'View financial and operational reports'),
  ('reports.export', 'reports', 'Export reports and print documents'),
  ('settings.manage', 'settings', 'Manage business settings, currencies and taxes'),
  ('sync.manage', 'sync', 'Run and repair offline synchronisation'),
  ('audit.view', 'audit', 'View the business audit trail')
on conflict (key) do nothing;

insert into public.roles (tenant_id, key, name, name_ar, description, is_system) values
  (null, 'owner', 'Owner', 'المالك', 'Full control of the business', true),
  (null, 'admin', 'Administrator', 'مدير', 'Runs day-to-day operations and team, except ownership and billing', true),
  (null, 'accountant', 'Accountant', 'محاسب', 'Bookkeeping, documents, payments and reports', true),
  (null, 'cashier', 'Cashier', 'أمين صندوق', 'POS, customer receipts and expenses', true),
  (null, 'sales', 'Sales Representative', 'مندوب مبيعات', 'Sales invoices, returns and customers', true),
  (null, 'viewer', 'Viewer', 'مطّلع', 'Read-only access to operational data and reports', true)
on conflict do nothing;

insert into public.role_permissions (role_id, permission_key)
select r.id, '*' from public.roles r where r.tenant_id is null and r.key = 'owner'
on conflict do nothing;

insert into public.role_permissions (role_id, permission_key)
select r.id, p.key from public.roles r cross join public.permissions p
where r.tenant_id is null and r.key = 'admin'
  and p.key not in ('tenant.manage')
on conflict do nothing;

insert into public.role_permissions (role_id, permission_key)
select r.id, p.key from public.roles r cross join public.permissions p
where r.tenant_id is null and r.key = 'accountant'
  and p.key in (
    'accounting.view', 'accounting.manage_accounts', 'accounting.post', 'accounting.reverse',
    'accounting.close_period', 'sales.view', 'sales.confirm', 'sales.return',
    'purchases.view', 'purchases.confirm', 'inventory.view',
    'customers.view', 'suppliers.view', 'payments.view', 'payments.manage', 'expenses.manage',
    'reports.view', 'reports.export', 'sync.manage', 'audit.view'
  )
on conflict do nothing;

insert into public.role_permissions (role_id, permission_key)
select r.id, p.key from public.roles r cross join public.permissions p
where r.tenant_id is null and r.key = 'cashier'
  and p.key in (
    'sales.view', 'sales.manage', 'sales.confirm', 'sales.return',
    'customers.view', 'customers.manage', 'inventory.view',
    'payments.view', 'payments.manage', 'expenses.manage', 'reports.view'
  )
on conflict do nothing;

insert into public.role_permissions (role_id, permission_key)
select r.id, p.key from public.roles r cross join public.permissions p
where r.tenant_id is null and r.key = 'sales'
  and p.key in (
    'sales.view', 'sales.manage', 'sales.confirm', 'sales.return',
    'customers.view', 'customers.manage', 'inventory.view', 'reports.view'
  )
on conflict do nothing;

insert into public.role_permissions (role_id, permission_key)
select r.id, p.key from public.roles r cross join public.permissions p
where r.tenant_id is null and r.key = 'viewer'
  and (p.key like '%.view' or p.key in ('reports.view'))
on conflict do nothing;

insert into public.subscription_plans (
  code, name, name_ar, description, price, currency, billing_cycle, trial_days,
  max_users, max_branches, max_warehouses, max_devices, features, is_active, is_self_service, sort_order
) values
  ('free_trial', 'Free Trial', 'تجربة مجانية', 'Explore The Professor free for 14 days.', 0, 'USD', 'monthly', 14,
   2, 1, 1, 2, '{"pos": true, "reports": "basic", "multi_warehouse": false, "offline_sync": true}'::jsonb,
   true, true, 0),
  ('basic', 'Basic', 'الأساسية', 'For small shops and single-branch businesses.', 19, 'USD', 'monthly', 0,
   5, 2, 2, 5, '{"pos": true, "reports": "standard", "multi_warehouse": true, "offline_sync": true}'::jsonb,
   true, false, 1),
  ('professional', 'Professional', 'الاحترافية', 'For growing businesses with several branches and warehouses.', 49, 'USD', 'monthly', 0,
   20, 5, 5, 20, '{"pos": true, "reports": "advanced", "multi_warehouse": true, "offline_sync": true, "priority_support": true}'::jsonb,
   true, false, 2),
  ('enterprise', 'Enterprise', 'المؤسسات', 'Unlimited scale with dedicated onboarding.', 990, 'USD', 'yearly', 0,
   null, null, null, null, '{"pos": true, "reports": "advanced", "multi_warehouse": true, "offline_sync": true, "priority_support": true, "dedicated_onboarding": true}'::jsonb,
   true, false, 3)
on conflict (code) do nothing;
