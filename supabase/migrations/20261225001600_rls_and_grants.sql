-- The Professor — 0016: row level security and privilege hardening
--
-- Model:
--   * Every public table has RLS enabled. Tables without a policy are deny-all
--     for API roles (e.g. document_sequences, audit logs are read-only).
--   * All writes are additionally gated by can_write_tenant() (active tenant +
--     licence with full access) and a granular permission.
--   * Posted financial documents are never writable directly: writes are
--     limited to draft rows, confirmation happens through SECURITY DEFINER RPCs.
--   * Platform tables are visible only to platform administrators.

-- ---------------------------------------------------------------------------
-- Helpers used inside policies
-- ---------------------------------------------------------------------------
create or replace function app.has_any_permission(p_tenant_id uuid, p_permissions text[])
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
      and (rp.permission_key = '*' or rp.permission_key = any (p_permissions))
  );
$$;

create or replace function app.shares_tenant_with(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.tenant_members me
    join public.tenant_members other on other.tenant_id = me.tenant_id
    where me.user_id = auth.uid() and me.status = 'active'
      and other.user_id = p_user_id and other.status = 'active'
  );
$$;

create or replace function app.sales_invoice_is_draft(p_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$ select exists (select 1 from public.sales_invoices where id = p_id and status = 'draft'); $$;

create or replace function app.sales_return_is_draft(p_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$ select exists (select 1 from public.sales_returns where id = p_id and status = 'draft'); $$;

create or replace function app.purchase_invoice_is_draft(p_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$ select exists (select 1 from public.purchase_invoices where id = p_id and status = 'draft'); $$;

create or replace function app.expense_is_draft(p_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$ select exists (select 1 from public.expenses where id = p_id and status = 'draft'); $$;

create or replace function app.account_transfer_is_draft(p_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$ select exists (select 1 from public.account_transfers where id = p_id and status = 'draft'); $$;

create or replace function app.stock_transfer_is_draft(p_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$ select exists (select 1 from public.stock_transfers where id = p_id and status = 'draft'); $$;

create or replace function app.inventory_count_is_draft(p_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$ select exists (select 1 from public.inventory_counts where id = p_id and status = 'draft'); $$;

-- ---------------------------------------------------------------------------
-- Enable RLS on every table in the public schema
-- ---------------------------------------------------------------------------
do $$
declare
  t record;
begin
  for t in
    select c.relname
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'r'
  loop
    execute format('alter table public.%I enable row level security', t.relname);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------------
-- Platform tables
-- ---------------------------------------------------------------------------
create policy app_config_select on public.app_config
  for select to authenticated using (app.is_platform_admin());
create policy app_config_admin_write on public.app_config
  for all to authenticated using (app.is_platform_admin()) with check (app.is_platform_admin());

create policy platform_admins_select on public.platform_admins
  for select to authenticated using (app.is_platform_admin());

create policy admin_audit_logs_select on public.admin_audit_logs
  for select to authenticated using (app.is_platform_admin());

create policy subscription_plans_select on public.subscription_plans
  for select to authenticated using (is_active or app.is_platform_admin());

create policy permissions_select on public.permissions
  for select to authenticated using (true);

create policy role_permissions_select on public.role_permissions
  for select to authenticated using (true);

create policy roles_select on public.roles
  for select to authenticated using (tenant_id is null or app.is_tenant_member(tenant_id));

-- ---------------------------------------------------------------------------
-- Identity & tenancy
-- ---------------------------------------------------------------------------
create policy profiles_select on public.profiles
  for select to authenticated using (
    id = auth.uid() or app.is_platform_admin() or app.shares_tenant_with(id)
  );
create policy profiles_insert_own on public.profiles
  for insert to authenticated with check (id = auth.uid());
create policy profiles_update_own on public.profiles
  for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

create policy tenants_select on public.tenants
  for select to authenticated using (app.is_platform_admin() or app.is_tenant_member(id));
create policy tenants_update on public.tenants
  for update to authenticated
  using (app.has_permission(id, 'tenant.manage') and app.can_write_tenant(id))
  with check (app.has_permission(id, 'tenant.manage') and app.can_write_tenant(id));

create policy branches_select on public.branches
  for select to authenticated using (app.can_read_tenant(tenant_id));
create policy branches_insert on public.branches
  for insert to authenticated
  with check (app.has_permission(tenant_id, 'tenant.manage') and app.can_write_tenant(tenant_id));
create policy branches_update on public.branches
  for update to authenticated
  using (app.has_permission(tenant_id, 'tenant.manage') and app.can_write_tenant(tenant_id))
  with check (app.has_permission(tenant_id, 'tenant.manage') and app.can_write_tenant(tenant_id));
create policy branches_delete on public.branches
  for delete to authenticated
  using (app.has_permission(tenant_id, 'tenant.manage') and app.can_write_tenant(tenant_id));

create policy tenant_members_select on public.tenant_members
  for select to authenticated using (
    app.is_platform_admin()
    or app.is_tenant_member(tenant_id)
    or user_id = auth.uid()
    or lower(coalesce(invited_email, '')) = lower(coalesce(auth.jwt() ->> 'email', ''))
  );

create policy tenant_audit_logs_select on public.tenant_audit_logs
  for select to authenticated using (
    app.is_platform_admin()
    or (app.can_read_tenant(tenant_id) and app.has_permission(tenant_id, 'audit.view'))
  );

create policy notifications_select on public.notifications
  for select to authenticated using (user_id = auth.uid() and app.is_tenant_member(tenant_id));
create policy notifications_update on public.notifications
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

create policy attachments_select on public.attachments
  for select to authenticated using (app.can_read_tenant(tenant_id));
create policy attachments_insert on public.attachments
  for insert to authenticated with check (app.can_write_tenant(tenant_id));
create policy attachments_delete on public.attachments
  for delete to authenticated using (
    uploaded_by = auth.uid() and app.can_write_tenant(tenant_id)
  );

-- ---------------------------------------------------------------------------
-- Licensing
-- ---------------------------------------------------------------------------
create policy licenses_select on public.licenses
  for select to authenticated using (app.is_platform_admin() or app.is_tenant_member(tenant_id));

create policy license_history_select on public.license_history
  for select to authenticated using (
    app.is_platform_admin()
    or (app.can_read_tenant(tenant_id) and app.has_permission(tenant_id, 'tenant.manage'))
  );

create policy subscriptions_select on public.subscriptions
  for select to authenticated using (
    app.is_platform_admin()
    or (app.can_read_tenant(tenant_id) and app.has_permission(tenant_id, 'tenant.manage'))
  );

-- ---------------------------------------------------------------------------
-- Accounting core
-- ---------------------------------------------------------------------------
create policy chart_of_accounts_select on public.chart_of_accounts
  for select to authenticated using (app.can_read_tenant(tenant_id));
create policy chart_of_accounts_insert on public.chart_of_accounts
  for insert to authenticated with check (
    app.has_permission(tenant_id, 'accounting.manage_accounts') and app.can_write_tenant(tenant_id)
  );
create policy chart_of_accounts_update on public.chart_of_accounts
  for update to authenticated using (
    app.has_permission(tenant_id, 'accounting.manage_accounts') and app.can_write_tenant(tenant_id)
  ) with check (
    app.has_permission(tenant_id, 'accounting.manage_accounts') and app.can_write_tenant(tenant_id)
  );
create policy chart_of_accounts_delete on public.chart_of_accounts
  for delete to authenticated using (
    app.has_permission(tenant_id, 'accounting.manage_accounts') and app.can_write_tenant(tenant_id)
  );

create policy fiscal_years_select on public.fiscal_years
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_any_permission(tenant_id, array['accounting.view', 'reports.view'])
  );

create policy accounting_periods_select on public.accounting_periods
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_any_permission(tenant_id, array['accounting.view', 'reports.view'])
  );

create policy cost_centers_select on public.cost_centers
  for select to authenticated using (app.can_read_tenant(tenant_id));
create policy cost_centers_insert on public.cost_centers
  for insert to authenticated with check (
    app.has_permission(tenant_id, 'accounting.manage_accounts') and app.can_write_tenant(tenant_id)
  );
create policy cost_centers_update on public.cost_centers
  for update to authenticated using (
    app.has_permission(tenant_id, 'accounting.manage_accounts') and app.can_write_tenant(tenant_id)
  ) with check (
    app.has_permission(tenant_id, 'accounting.manage_accounts') and app.can_write_tenant(tenant_id)
  );
create policy cost_centers_delete on public.cost_centers
  for delete to authenticated using (
    app.has_permission(tenant_id, 'accounting.manage_accounts') and app.can_write_tenant(tenant_id)
  );

create policy journal_entries_select on public.journal_entries
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_any_permission(tenant_id, array['accounting.view', 'reports.view'])
  );
create policy journal_entry_lines_select on public.journal_entry_lines
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_any_permission(tenant_id, array['accounting.view', 'reports.view'])
  );

-- document_sequences intentionally has no policies (deny-all for API roles).

-- ---------------------------------------------------------------------------
-- Parties
-- ---------------------------------------------------------------------------
create policy customers_select on public.customers
  for select to authenticated using (app.can_read_tenant(tenant_id));
create policy customers_insert on public.customers
  for insert to authenticated with check (
    app.has_permission(tenant_id, 'customers.manage') and app.can_write_tenant(tenant_id)
  );
create policy customers_update on public.customers
  for update to authenticated using (
    app.has_permission(tenant_id, 'customers.manage') and app.can_write_tenant(tenant_id)
  ) with check (
    app.has_permission(tenant_id, 'customers.manage') and app.can_write_tenant(tenant_id)
  );
create policy customers_delete on public.customers
  for delete to authenticated using (
    app.has_permission(tenant_id, 'customers.manage') and app.can_write_tenant(tenant_id)
  );

create policy suppliers_select on public.suppliers
  for select to authenticated using (app.can_read_tenant(tenant_id));
create policy suppliers_insert on public.suppliers
  for insert to authenticated with check (
    app.has_permission(tenant_id, 'suppliers.manage') and app.can_write_tenant(tenant_id)
  );
create policy suppliers_update on public.suppliers
  for update to authenticated using (
    app.has_permission(tenant_id, 'suppliers.manage') and app.can_write_tenant(tenant_id)
  ) with check (
    app.has_permission(tenant_id, 'suppliers.manage') and app.can_write_tenant(tenant_id)
  );
create policy suppliers_delete on public.suppliers
  for delete to authenticated using (
    app.has_permission(tenant_id, 'suppliers.manage') and app.can_write_tenant(tenant_id)
  );

-- ---------------------------------------------------------------------------
-- Inventory
-- ---------------------------------------------------------------------------
create policy warehouses_select on public.warehouses
  for select to authenticated using (app.can_read_tenant(tenant_id));
create policy warehouses_insert on public.warehouses
  for insert to authenticated with check (
    app.has_permission(tenant_id, 'inventory.manage') and app.can_write_tenant(tenant_id)
  );
create policy warehouses_update on public.warehouses
  for update to authenticated using (
    app.has_permission(tenant_id, 'inventory.manage') and app.can_write_tenant(tenant_id)
  ) with check (
    app.has_permission(tenant_id, 'inventory.manage') and app.can_write_tenant(tenant_id)
  );
create policy warehouses_delete on public.warehouses
  for delete to authenticated using (
    app.has_permission(tenant_id, 'inventory.manage') and app.can_write_tenant(tenant_id)
  );

create policy product_categories_select on public.product_categories
  for select to authenticated using (app.can_read_tenant(tenant_id));
create policy product_categories_insert on public.product_categories
  for insert to authenticated with check (
    app.has_permission(tenant_id, 'inventory.manage') and app.can_write_tenant(tenant_id)
  );
create policy product_categories_update on public.product_categories
  for update to authenticated using (
    app.has_permission(tenant_id, 'inventory.manage') and app.can_write_tenant(tenant_id)
  ) with check (
    app.has_permission(tenant_id, 'inventory.manage') and app.can_write_tenant(tenant_id)
  );
create policy product_categories_delete on public.product_categories
  for delete to authenticated using (
    app.has_permission(tenant_id, 'inventory.manage') and app.can_write_tenant(tenant_id)
  );

create policy product_units_select on public.product_units
  for select to authenticated using (app.can_read_tenant(tenant_id));
create policy product_units_insert on public.product_units
  for insert to authenticated with check (
    app.has_permission(tenant_id, 'inventory.manage') and app.can_write_tenant(tenant_id)
  );
create policy product_units_update on public.product_units
  for update to authenticated using (
    app.has_permission(tenant_id, 'inventory.manage') and app.can_write_tenant(tenant_id)
  ) with check (
    app.has_permission(tenant_id, 'inventory.manage') and app.can_write_tenant(tenant_id)
  );
create policy product_units_delete on public.product_units
  for delete to authenticated using (
    app.has_permission(tenant_id, 'inventory.manage') and app.can_write_tenant(tenant_id)
  );

create policy products_select on public.products
  for select to authenticated using (app.can_read_tenant(tenant_id));
create policy products_insert on public.products
  for insert to authenticated with check (
    app.has_permission(tenant_id, 'inventory.manage') and app.can_write_tenant(tenant_id)
  );
create policy products_update on public.products
  for update to authenticated using (
    app.has_permission(tenant_id, 'inventory.manage') and app.can_write_tenant(tenant_id)
  ) with check (
    app.has_permission(tenant_id, 'inventory.manage') and app.can_write_tenant(tenant_id)
  );
create policy products_delete on public.products
  for delete to authenticated using (
    app.has_permission(tenant_id, 'inventory.manage') and app.can_write_tenant(tenant_id)
  );

create policy inventory_movements_select on public.inventory_movements
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_any_permission(tenant_id, array['inventory.view', 'accounting.view', 'reports.view'])
  );

create policy stock_transfers_select on public.stock_transfers
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_any_permission(tenant_id, array['inventory.view', 'inventory.transfer'])
  );
create policy stock_transfers_insert on public.stock_transfers
  for insert to authenticated with check (
    status = 'draft' and app.has_permission(tenant_id, 'inventory.transfer') and app.can_write_tenant(tenant_id)
  );
create policy stock_transfers_update on public.stock_transfers
  for update to authenticated using (
    status = 'draft' and app.has_permission(tenant_id, 'inventory.transfer') and app.can_write_tenant(tenant_id)
  ) with check (
    status = 'draft' and app.has_permission(tenant_id, 'inventory.transfer') and app.can_write_tenant(tenant_id)
  );
create policy stock_transfers_delete on public.stock_transfers
  for delete to authenticated using (
    status = 'draft' and app.has_permission(tenant_id, 'inventory.transfer') and app.can_write_tenant(tenant_id)
  );

create policy stock_transfer_items_select on public.stock_transfer_items
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_any_permission(tenant_id, array['inventory.view', 'inventory.transfer'])
  );
create policy stock_transfer_items_insert on public.stock_transfer_items
  for insert to authenticated with check (
    app.has_permission(tenant_id, 'inventory.transfer') and app.can_write_tenant(tenant_id)
    and app.stock_transfer_is_draft(transfer_id)
  );
create policy stock_transfer_items_update on public.stock_transfer_items
  for update to authenticated using (
    app.has_permission(tenant_id, 'inventory.transfer') and app.can_write_tenant(tenant_id)
    and app.stock_transfer_is_draft(transfer_id)
  ) with check (
    app.has_permission(tenant_id, 'inventory.transfer') and app.can_write_tenant(tenant_id)
    and app.stock_transfer_is_draft(transfer_id)
  );
create policy stock_transfer_items_delete on public.stock_transfer_items
  for delete to authenticated using (
    app.has_permission(tenant_id, 'inventory.transfer') and app.can_write_tenant(tenant_id)
    and app.stock_transfer_is_draft(transfer_id)
  );

create policy inventory_counts_select on public.inventory_counts
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_any_permission(tenant_id, array['inventory.view', 'inventory.adjust'])
  );
create policy inventory_counts_insert on public.inventory_counts
  for insert to authenticated with check (
    status = 'draft' and app.has_permission(tenant_id, 'inventory.adjust') and app.can_write_tenant(tenant_id)
  );
create policy inventory_counts_update on public.inventory_counts
  for update to authenticated using (
    status = 'draft' and app.has_permission(tenant_id, 'inventory.adjust') and app.can_write_tenant(tenant_id)
  ) with check (
    status = 'draft' and app.has_permission(tenant_id, 'inventory.adjust') and app.can_write_tenant(tenant_id)
  );
create policy inventory_counts_delete on public.inventory_counts
  for delete to authenticated using (
    status = 'draft' and app.has_permission(tenant_id, 'inventory.adjust') and app.can_write_tenant(tenant_id)
  );

create policy inventory_count_items_select on public.inventory_count_items
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_any_permission(tenant_id, array['inventory.view', 'inventory.adjust'])
  );
create policy inventory_count_items_insert on public.inventory_count_items
  for insert to authenticated with check (
    app.has_permission(tenant_id, 'inventory.adjust') and app.can_write_tenant(tenant_id)
    and app.inventory_count_is_draft(count_id)
  );
create policy inventory_count_items_update on public.inventory_count_items
  for update to authenticated using (
    app.has_permission(tenant_id, 'inventory.adjust') and app.can_write_tenant(tenant_id)
    and app.inventory_count_is_draft(count_id)
  ) with check (
    app.has_permission(tenant_id, 'inventory.adjust') and app.can_write_tenant(tenant_id)
    and app.inventory_count_is_draft(count_id)
  );
create policy inventory_count_items_delete on public.inventory_count_items
  for delete to authenticated using (
    app.has_permission(tenant_id, 'inventory.adjust') and app.can_write_tenant(tenant_id)
    and app.inventory_count_is_draft(count_id)
  );

-- ---------------------------------------------------------------------------
-- Sales
-- ---------------------------------------------------------------------------
create policy sales_invoices_select on public.sales_invoices
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_permission(tenant_id, 'sales.view')
  );
create policy sales_invoices_insert on public.sales_invoices
  for insert to authenticated with check (
    status = 'draft' and app.has_permission(tenant_id, 'sales.manage') and app.can_write_tenant(tenant_id)
  );
create policy sales_invoices_update on public.sales_invoices
  for update to authenticated using (
    status = 'draft' and app.has_permission(tenant_id, 'sales.manage') and app.can_write_tenant(tenant_id)
  ) with check (
    status = 'draft' and app.has_permission(tenant_id, 'sales.manage') and app.can_write_tenant(tenant_id)
  );
create policy sales_invoices_delete on public.sales_invoices
  for delete to authenticated using (
    status = 'draft' and app.has_permission(tenant_id, 'sales.manage') and app.can_write_tenant(tenant_id)
  );

create policy sales_invoice_items_select on public.sales_invoice_items
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_permission(tenant_id, 'sales.view')
  );
create policy sales_invoice_items_insert on public.sales_invoice_items
  for insert to authenticated with check (
    app.has_permission(tenant_id, 'sales.manage') and app.can_write_tenant(tenant_id)
    and app.sales_invoice_is_draft(invoice_id)
  );
create policy sales_invoice_items_update on public.sales_invoice_items
  for update to authenticated using (
    app.has_permission(tenant_id, 'sales.manage') and app.can_write_tenant(tenant_id)
    and app.sales_invoice_is_draft(invoice_id)
  ) with check (
    app.has_permission(tenant_id, 'sales.manage') and app.can_write_tenant(tenant_id)
    and app.sales_invoice_is_draft(invoice_id)
  );
create policy sales_invoice_items_delete on public.sales_invoice_items
  for delete to authenticated using (
    app.has_permission(tenant_id, 'sales.manage') and app.can_write_tenant(tenant_id)
    and app.sales_invoice_is_draft(invoice_id)
  );

create policy sales_returns_select on public.sales_returns
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_permission(tenant_id, 'sales.view')
  );
create policy sales_returns_insert on public.sales_returns
  for insert to authenticated with check (
    status = 'draft' and app.has_permission(tenant_id, 'sales.return') and app.can_write_tenant(tenant_id)
  );
create policy sales_returns_update on public.sales_returns
  for update to authenticated using (
    status = 'draft' and app.has_permission(tenant_id, 'sales.return') and app.can_write_tenant(tenant_id)
  ) with check (
    status = 'draft' and app.has_permission(tenant_id, 'sales.return') and app.can_write_tenant(tenant_id)
  );
create policy sales_returns_delete on public.sales_returns
  for delete to authenticated using (
    status = 'draft' and app.has_permission(tenant_id, 'sales.return') and app.can_write_tenant(tenant_id)
  );

create policy sales_return_items_select on public.sales_return_items
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_permission(tenant_id, 'sales.view')
  );
create policy sales_return_items_insert on public.sales_return_items
  for insert to authenticated with check (
    app.has_permission(tenant_id, 'sales.return') and app.can_write_tenant(tenant_id)
    and app.sales_return_is_draft(return_id)
  );
create policy sales_return_items_update on public.sales_return_items
  for update to authenticated using (
    app.has_permission(tenant_id, 'sales.return') and app.can_write_tenant(tenant_id)
    and app.sales_return_is_draft(return_id)
  ) with check (
    app.has_permission(tenant_id, 'sales.return') and app.can_write_tenant(tenant_id)
    and app.sales_return_is_draft(return_id)
  );
create policy sales_return_items_delete on public.sales_return_items
  for delete to authenticated using (
    app.has_permission(tenant_id, 'sales.return') and app.can_write_tenant(tenant_id)
    and app.sales_return_is_draft(return_id)
  );

-- ---------------------------------------------------------------------------
-- Purchases
-- ---------------------------------------------------------------------------
create policy purchase_invoices_select on public.purchase_invoices
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_permission(tenant_id, 'purchases.view')
  );
create policy purchase_invoices_insert on public.purchase_invoices
  for insert to authenticated with check (
    status = 'draft' and app.has_permission(tenant_id, 'purchases.manage') and app.can_write_tenant(tenant_id)
  );
create policy purchase_invoices_update on public.purchase_invoices
  for update to authenticated using (
    status = 'draft' and app.has_permission(tenant_id, 'purchases.manage') and app.can_write_tenant(tenant_id)
  ) with check (
    status = 'draft' and app.has_permission(tenant_id, 'purchases.manage') and app.can_write_tenant(tenant_id)
  );
create policy purchase_invoices_delete on public.purchase_invoices
  for delete to authenticated using (
    status = 'draft' and app.has_permission(tenant_id, 'purchases.manage') and app.can_write_tenant(tenant_id)
  );

create policy purchase_invoice_items_select on public.purchase_invoice_items
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_permission(tenant_id, 'purchases.view')
  );
create policy purchase_invoice_items_insert on public.purchase_invoice_items
  for insert to authenticated with check (
    app.has_permission(tenant_id, 'purchases.manage') and app.can_write_tenant(tenant_id)
    and app.purchase_invoice_is_draft(invoice_id)
  );
create policy purchase_invoice_items_update on public.purchase_invoice_items
  for update to authenticated using (
    app.has_permission(tenant_id, 'purchases.manage') and app.can_write_tenant(tenant_id)
    and app.purchase_invoice_is_draft(invoice_id)
  ) with check (
    app.has_permission(tenant_id, 'purchases.manage') and app.can_write_tenant(tenant_id)
    and app.purchase_invoice_is_draft(invoice_id)
  );
create policy purchase_invoice_items_delete on public.purchase_invoice_items
  for delete to authenticated using (
    app.has_permission(tenant_id, 'purchases.manage') and app.can_write_tenant(tenant_id)
    and app.purchase_invoice_is_draft(invoice_id)
  );

-- ---------------------------------------------------------------------------
-- Finance
-- ---------------------------------------------------------------------------
create policy cash_accounts_select on public.cash_accounts
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_permission(tenant_id, 'payments.view')
  );
create policy cash_accounts_insert on public.cash_accounts
  for insert to authenticated with check (
    app.has_permission(tenant_id, 'payments.manage') and app.can_write_tenant(tenant_id)
  );
create policy cash_accounts_update on public.cash_accounts
  for update to authenticated using (
    app.has_permission(tenant_id, 'payments.manage') and app.can_write_tenant(tenant_id)
  ) with check (
    app.has_permission(tenant_id, 'payments.manage') and app.can_write_tenant(tenant_id)
  );
create policy cash_accounts_delete on public.cash_accounts
  for delete to authenticated using (
    app.has_permission(tenant_id, 'payments.manage') and app.can_write_tenant(tenant_id)
  );

create policy bank_accounts_select on public.bank_accounts
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_permission(tenant_id, 'payments.view')
  );
create policy bank_accounts_insert on public.bank_accounts
  for insert to authenticated with check (
    app.has_permission(tenant_id, 'payments.manage') and app.can_write_tenant(tenant_id)
  );
create policy bank_accounts_update on public.bank_accounts
  for update to authenticated using (
    app.has_permission(tenant_id, 'payments.manage') and app.can_write_tenant(tenant_id)
  ) with check (
    app.has_permission(tenant_id, 'payments.manage') and app.can_write_tenant(tenant_id)
  );
create policy bank_accounts_delete on public.bank_accounts
  for delete to authenticated using (
    app.has_permission(tenant_id, 'payments.manage') and app.can_write_tenant(tenant_id)
  );

create policy payments_select on public.payments
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_permission(tenant_id, 'payments.view')
  );

create policy expenses_select on public.expenses
  for select to authenticated using (
    app.can_read_tenant(tenant_id)
    and app.has_any_permission(tenant_id, array['expenses.manage', 'payments.view', 'reports.view'])
  );
create policy expenses_insert on public.expenses
  for insert to authenticated with check (
    status = 'draft' and app.has_permission(tenant_id, 'expenses.manage') and app.can_write_tenant(tenant_id)
  );
create policy expenses_update on public.expenses
  for update to authenticated using (
    status = 'draft' and app.has_permission(tenant_id, 'expenses.manage') and app.can_write_tenant(tenant_id)
  ) with check (
    status = 'draft' and app.has_permission(tenant_id, 'expenses.manage') and app.can_write_tenant(tenant_id)
  );
create policy expenses_delete on public.expenses
  for delete to authenticated using (
    status = 'draft' and app.has_permission(tenant_id, 'expenses.manage') and app.can_write_tenant(tenant_id)
  );

create policy account_transfers_select on public.account_transfers
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_permission(tenant_id, 'payments.view')
  );
create policy account_transfers_insert on public.account_transfers
  for insert to authenticated with check (
    status = 'draft' and app.has_permission(tenant_id, 'payments.manage') and app.can_write_tenant(tenant_id)
  );
create policy account_transfers_update on public.account_transfers
  for update to authenticated using (
    status = 'draft' and app.has_permission(tenant_id, 'payments.manage') and app.can_write_tenant(tenant_id)
  ) with check (
    status = 'draft' and app.has_permission(tenant_id, 'payments.manage') and app.can_write_tenant(tenant_id)
  );
create policy account_transfers_delete on public.account_transfers
  for delete to authenticated using (
    status = 'draft' and app.has_permission(tenant_id, 'payments.manage') and app.can_write_tenant(tenant_id)
  );

create policy cash_closings_select on public.cash_closings
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_permission(tenant_id, 'payments.view')
  );

create policy bank_reconciliations_select on public.bank_reconciliations
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_permission(tenant_id, 'payments.view')
  );

-- ---------------------------------------------------------------------------
-- Sync bookkeeping
-- ---------------------------------------------------------------------------
create policy sync_operations_select on public.sync_operations
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_permission(tenant_id, 'sync.manage')
  );
create policy sync_metadata_select on public.sync_metadata
  for select to authenticated using (
    app.can_read_tenant(tenant_id) and app.has_permission(tenant_id, 'sync.manage')
  );

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------
revoke all on schema public from public, anon;
grant usage on schema public to authenticated, service_role;
grant usage on schema app to authenticated, service_role;

revoke all on all tables in schema public from public, anon, authenticated;
revoke all on all sequences in schema public from public, anon, authenticated;
revoke all on all routines in schema public from public, anon, authenticated;
revoke all on all routines in schema app from public, anon, authenticated;

-- Read access is table-wide; row visibility is fully decided by RLS.
grant select on all tables in schema public to authenticated;

-- Direct client writes are limited to draft documents and master data.
grant insert, update, delete on
  public.branches,
  public.customers,
  public.suppliers,
  public.warehouses,
  public.product_categories,
  public.product_units,
  public.products,
  public.chart_of_accounts,
  public.cost_centers,
  public.cash_accounts,
  public.bank_accounts,
  public.stock_transfers,
  public.stock_transfer_items,
  public.inventory_counts,
  public.inventory_count_items,
  public.sales_invoices,
  public.sales_invoice_items,
  public.sales_returns,
  public.sales_return_items,
  public.purchase_invoices,
  public.purchase_invoice_items,
  public.expenses,
  public.account_transfers
to authenticated;

-- Tenants: owners may maintain descriptive fields and settings only.
-- Status, slug, base currency and soft-delete are platform-controlled.
grant update (name, legal_name, email, phone, address, country_code, timezone, settings)
  on public.tenants to authenticated;

-- Profiles and notifications: users maintain their own rows.
grant insert, update on public.profiles to authenticated;
grant update on public.notifications to authenticated;
grant insert, delete on public.attachments to authenticated;

-- App configuration is writable by platform admins (RLS checks platform admin).
grant insert, update, delete on public.app_config to authenticated;

-- Internal helper schema: only what RLS policies and the API need.
grant execute on function
  app.has_permission(uuid, text),
  app.has_any_permission(uuid, text[]),
  app.can_read_tenant(uuid),
  app.can_write_tenant(uuid),
  app.is_tenant_member(uuid),
  app.is_platform_admin(),
  app.license_entitlements(uuid),
  app.tenant_role_key(uuid),
  app.shares_tenant_with(uuid),
  app.sales_invoice_is_draft(uuid),
  app.sales_return_is_draft(uuid),
  app.purchase_invoice_is_draft(uuid),
  app.expense_is_draft(uuid),
  app.account_transfer_is_draft(uuid),
  app.stock_transfer_is_draft(uuid),
  app.inventory_count_is_draft(uuid)
to authenticated;

-- Every public routine is a SECURITY DEFINER API endpoint with its own auth checks.
grant execute on all routines in schema public to authenticated;

-- Service role (server-side/Edge Functions) keeps full access; anon gets nothing.
grant all on all tables in schema public to service_role;
grant all on all sequences in schema public to service_role;
grant execute on all routines in schema public to service_role;
grant execute on all routines in schema app to service_role;
