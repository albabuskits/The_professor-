# Security model

## 1. Tenancy and authorization

Every write is authorized **inside PostgreSQL**, never only in the UI.

```
authenticated JWT → PostgREST → public RPC (SECURITY DEFINER)
                                     │
                                     ├─ auth.uid() must be non-null
                                     ├─ app.is_tenant_member(tenant_id) / status active
                                     ├─ app.require_permission(tenant_id, '<perm>')
                                     ├─ app.license_entitlements(tenant) → access_mode = 'full'
                                     ├─ plan limits (users/branches/warehouses/devices)
                                     └─ app.<domain>_internal(...) in the same transaction
```

* Roles and permissions are rows (`roles`, `permissions`, `role_permissions`);
  the `owner` role holds `'*'`. Role checks never trust a client-supplied role.
* A tenant member can only act in tenants where `tenant_members.user_id =
  auth.uid()` and `status = 'active'`.
* Last active owner protection: demoting or suspending the final owner raises
  `55000`. Platform owners cannot demote themselves if they are the last active
  platform owner.
* Cross-tenant references are rejected by composite/foreign keys and explicit
  `app.assert_tenant_*` checks (`23503`/`22023`). Tests assert a tenant cannot
  see or attach another tenant's rows (including ID-collision attempts via sync).

## 2. Licensing as an access control, not a UI flag

`app.license_entitlements(tenant_id)` computes the effective status from real
licence rows: trial (auto 14 days on registration), active, grace, expired,
suspended, cancelled. Access modes: `full`, `read_only` (config
`expired_license_access_mode`, default `read_only`), `blocked` (suspended /
cancelled / deleted tenant).

* `app.can_write_tenant(tenant_id)` requires `full` access. RLS write policies
  and every mutating RPC check it.
* `app.can_read_tenant(tenant_id)` allows `full` and `read_only`.
* Beta/grace logic is driven by `expires_at` and `grace_until` timestamps.
* Plan limits and feature lists come from `subscription_plans` rows, so plans
  are configurable via Super Admin without shipping a new app.
* The client fetches entitlements (`public.get_my_entitlements` or the
  `validate-license` Edge Function) purely to render accurate UI. Editing the
  local database or Dart memory cannot grant access because the database
  re-evaluates on every request.

## 3. Platform administration (Super Admin)

* Separate Flutter app (`apps/super_admin`) and separate route tree; it never
  exposes business posting screens.
* `platform_admins` rows hold a platform role (`owner`, `admin`, `billing`,
  `support`). Bootstrap is possible only via the service-role-only
  `public.bootstrap_platform_admin(...)` (run from SQL/seed), never via API.
* Platform RPCs check: authenticated, row exists and `is_active`, allowed role
  for the action, and **AAL2** (TOTP MFA) when `security.require_admin_mfa` is
  `true` (default). An `aal1` admin session is rejected (`42501`).
* Role matrix:
  * `owner`: everything, including managing platform admins.
  * `admin`: tenant lifecycle, licences, plans, audit view; cannot create
    owners or demote the last owner.
  * `billing`: licences and plans (issue/renew/change/suspend/cancel/update),
    tenant list/detail; cannot suspend/delete tenants or manage admins.
  * `support`: tenant list/detail, suspend/resume tenants, suspend licences;
    cannot issue licences, change plans, cancel licences or delete tenants.
* Every platform mutation writes `admin_audit_logs` (before/after JSON,
  admin id, action, target, metadata). Tenant actions also write tenant audit
  logs. Append-only trigger on both audit tables.

## 4. Secrets and configuration

| Secret | Where it lives | Never |
|--------|----------------|-------|
| Supabase URL / anon key | build-time `--dart-define` / CI variables | — |
| Supabase `service_role` key | server-side jobs / Supabase secrets only | in the repo, in Flutter apps, in logs |
| Android keystore, Apple certs, Windows signing | CI secrets / store accounts | in the repo |
| OAuth client secrets (Google Drive backup, optional) | server/CI secrets | in the repo |

The repo contains **no** secrets. `.env.example` documents variable names only.
See `DEVELOPMENT_STATUS.md` for what the owner must configure externally.

## 5. Supabase platform controls

* Auth: email/password enabled; email confirmation should be enabled in
  production; TOTP MFA enrolled for every Super Admin; AAL2 enforced in DB.
* Storage: `tenant-assets` is a **private** bucket; object policies require the
  first path segment to equal the tenant id and membership + write permission
  (delete also allows object owner or `tenant.manage`).
* Edge Function `validate-license` uses the caller's JWT (never a service
  key) so RLS and the RPC enforce membership; it sets `Cache-Control:
  no-store`, CORS origin configurable via `ALLOWED_ORIGIN`.
* Realtime (optional) publishes operational tables; subscribers still receive
  only rows allowed by RLS.
* Database backups / PITR are a Supabase project setting, not code.

## 6. Audit and traceability

`tenant_audit_logs` records actor, action, entity type/id, before/after JSON,
IP/user-agent where supplied, and timestamp. Audited actions include
registration, settings changes, member invitations/acceptance/updates,
document confirmations, payments, returns, journal postings/reversals, period
closes/reopens, licence checks-blocked writes and sync conflicts/rejections.
`admin_audit_logs` mirrors this for platform actions.

## 7. Financial integrity

* Posted journals and confirmed documents are immutable (triggers raise
  `55000`); corrections go through reversals/returns with their own audit trail.
* `journal_entries.total_debit = total_credit` CHECK + line trigger; tests
  verify every posted entry balances.
* All money is `numeric(19,4)` and Dart `Money` fixed-point; no floats in the
  financial path.
* Idempotency keys prevent double posting on retries, both for direct RPCs and
  for `sync_push`.

## 8. Known boundaries (honest scope)

* Tax rules, e-invoicing formats and statutory reports are configurable data;
  the software does not claim certification for any tax authority.
* Local device security (screen lock, OS keystore) is delegated to
  `flutter_secure_storage`; a compromised unlocked device can read its own
  cached data. Offline data for a tenant is limited to what that user could
  read online.
* Row-level security is only as strong as the Supabase project configuration:
  keep `service_role` server-side, enable leaked-password protection, and
  require MFA for platform admins.
