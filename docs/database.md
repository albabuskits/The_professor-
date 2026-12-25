# Database

PostgreSQL 14+ (developed and tested against PostgreSQL 18). Supabase projects
already provide the `auth`, `storage`, `realtime` schemas and the `anon`,
`authenticated`, `service_role` roles; plain PostgreSQL gets a small test shim
(`supabase/tests/bootstrap_test.sql`).

## Schemas

| Schema | Purpose | Exposed |
|--------|---------|---------|
| `public` | tables + thin SECURITY DEFINER wrapper RPCs | yes (PostgREST) |
| `app` | internal business logic, permission checks, posting engine, template helpers | no |
| `tests` | SQL test helpers only (created by the test suite, not migrations) | no |

`app` is not exposed through PostgREST. Its functions are `SECURITY DEFINER`,
`SET search_path = ''`, and granted only to the roles that need them inside
`public` wrappers. `0016_rls_and_grants.sql` revokes default `PUBLIC` execute
on everything in `app` and grants explicit privileges.

## Migration index

| File | Contents |
|------|----------|
| `0001_schemas` | schemas, enums (`user_role`…), `app.set_updated_at()` (uses `clock_timestamp()` so optimistic versions are distinct within a transaction), generic helpers |
| `0002_core_tenancy` | tenants, members, roles, permissions, role_permissions, plans, licenses + history, config, audit logs, admin audit logs, platform admins, notifications, idempotency keys |
| `0003_licensing_and_access` | entitlement evaluation (`app.license_entitlements`), access mode + effective status, permission checks, `get_my_entitlements`, trial helpers |
| `0004_accounting` | chart of accounts, groups, fiscal years, periods, journal entries + lines, posting engine, reversals, periods, draft posting, immutability triggers |
| `0005_parties_inventory` | customers, suppliers, product categories, units, products, warehouses, inventory items, movements, adjustments, transfers, counts |
| `0006_sales` | sales invoices + items, payments, sales returns + items, numbering, totals triggers |
| `0007_purchases_finance` | purchase invoices + items, expenses, cash accounts (banks/cash), transfers, cash closings, bank reconciliations |
| `0008_sales_purchase_functions` | confirm sales/purchase invoices, returns, payments (customer/supplier), COGS, stock movements, idempotency |
| `0009_finance_functions` | confirm expense, account transfer, cash closing, bank reconciliation, inventory adjustments/transfers/counts, WAC helper |
| `0010_registration_team` | `register_tenant`, invite/accept/update member, update tenant/settings, `check_plan_limit`, audit helpers |
| `0011_sync` | `sync_operations`, `sync_metadata`, `sync_push`, `sync_pull`, operation dispatcher and most handlers (customer/supplier/product upsert, sales/purchase confirm, expense, transfer, journal post) |
| `0012_sync_handlers` | payment sync handler, payload hashing, dispatcher wrappers |
| `0013_admin` | platform admin RPCs: dashboard, tenants list/detail/update/suspend/activate/soft-delete, plans list/upsert, licences list/issue/extend/suspend/reactivate/renew/change plan/update/cancel, admin management, audit log query |
| `0014_reporting` | trial balance, P&L, balance sheet, cash flow, party statement, dashboard (JSON returns for the apps) |
| `0015_defaults` | permissions, system roles + role permissions, plans, role templates, account templates, seed defaults; no fake tenant data |
| `0016_rls_and_grants` | enable RLS on every public table, tenant isolation + permission policies, immutable-doc policies, function execute grants |
| `0017_inventory_gl` | inventory value adjustments in the GL: `post_inventory_value_entry`, updated `adjust_stock` / `complete_inventory_count` |
| `0018_storage_realtime` | optional Supabase storage bucket `tenant-assets` + tenant-prefix policies and realtime publication members (guarded, no-op on plain PostgreSQL) |
| `0019_bootstrap_admin` | service-role-only `bootstrap_platform_admin(email, role, force)` and audit logging |

Migrations are append-only on shared databases. The test suite drops and
recreates its database on every run, so it always validates the full chain.

## RLS and grants model

* Every tenant-owned table has RLS enabled with policies that call
  `app.is_tenant_member`, `app.can_read_tenant`, `app.can_write_tenant` and the
  relevant `app.has_permission`. Reads are allowed for active members while the
  licence grants `full` or `read_only`; blocked licences return zero rows via RLS
  and explicit `42501` from RPCs.
* Platform admins can read tenant rows needed for support through dedicated
  `SELECT` policies (`app.is_platform_admin()`), but cannot bypass tenant write
  RPC rules.
* `authenticated` receives table privileges only where RLS applies. Direct
  INSERT/UPDATE/DELETE grants exist only for master data and drafts; document
  tables with `status <> 'draft'` are hidden by policies + triggers.
* `anon` has no privileges on application tables or RPCs (only public read of
  reference data needed before sign-in, e.g. plan listing for marketing, if
  enabled). Tests verify `anon` is denied.
* `service_role` bypasses RLS as in every Supabase project; it is used only by
  server-side jobs/Edge Functions and never shipped in the Flutter apps.

## Sync tables

`public.sync_operations` is the server-side ledger of pushed operations keyed by
`(tenant_id, idempotency_key)` with a SHA-256 payload hash, status
(`applied`/`conflict`/`rejected`), result and error. `public.sync_metadata`
stores each device's last pull cursor. Both are tenant-isolated by RLS.

`sync_push` is an atomic-per-operation loop: each operation runs in its own
sub-transaction (`BEGIN … EXCEPTION`), so one invalid operation never rolls
back the rest of the batch. Handlers return JSON results or SQLSTATEs which map
to stable sync error codes.

## Local Drift mirror

`packages/database` defines Drift tables mirroring read models (customers,
suppliers, products, warehouses, invoices + lines, payments, accounts, journal
entries + lines, movements), an `outbox` table, `sync_state` and
`app_preferences`. Server-generated identifiers remain UUIDs and money columns
are stored as integer minor units (4 dp) or strings to avoid floating point.
