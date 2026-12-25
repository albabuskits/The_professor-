# Architecture

## 1. System overview

```
┌────────────────────────────┐      ┌────────────────────────────┐
│  apps/client (Flutter)     │      │  apps/super_admin (Flutter)│
│  Riverpod · GoRouter       │      │  separate app, separate auth│
│  Drift local DB + outbox   │      │  platform RPCs only        │
└─────────────┬──────────────┘      └─────────────┬──────────────┘
              │ HTTPS (supabase_flutter / Dio)     │
              ▼                                    ▼
┌─────────────────────────────────────────────────────────────────────┐
│                        Supabase (per project)                        │
│  Auth (JWT, TOTP MFA)   PostgREST (RLS enforced)   Edge Functions    │
│  Storage (private buckets, tenant-prefixed paths)  Realtime          │
│                                                                      │
│  PostgreSQL                                                          │
│   public schema  — tables + RPC wrappers granted to authenticated   │
│   app schema     — SECURITY DEFINER internals (not exposed)         │
│   RLS policies   — tenant isolation + permission + licence gate     │
└─────────────────────────────────────────────────────────────────────┘
```

Both apps share the same Supabase project but are built and shipped separately.
The Super Admin app never reuses the business-session UI; platform RPCs require a
row in `platform_admins`, an allowed role for the action, and (by default) an
`aal2` JWT claim after TOTP MFA.

## 2. Packages

| Package | Kind | Responsibility |
|---------|------|----------------|
| `core` | pure Dart | `Money` / `Quantity` / `Rate` fixed-point arithmetic (BigInt, scale 4), IDs, `Result`, clock, date helpers |
| `accounting_engine` | pure Dart | Chart template, tax & line calculators, posting templates (invoice, COGS, payment, return, expense, transfer), ledger projections, trial balance / P&L / balance sheet / cash-flow, period guard, in-memory ledger |
| `licensing` | pure Dart | Entitlement snapshot, effective status and access mode evaluation, limit checks (users, branches, warehouses, devices), feature flags |
| `synchronization` | pure Dart | Outbox state machine, retry/backoff policy, batch push engine, conflict modelling, incremental pull cursor |
| `reporting` | pure Dart | CSV, Excel, PDF builders for invoices, statements and financial reports |
| `shared_models` | Freezed | Strongly typed domain/DTO models shared between apps and packages |
| `database` | Flutter/Drift | Local SQLite schema mirroring server read models, outbox, sync state, preferences, converters |
| `design_system` | Flutter | Tokens, light/dark Material 3 themes, Cairo font assets, AR/EN localization, RTL/LTR helpers, reusable widgets and states |
| `authentication` | Flutter | Supabase client bootstrap, session stream, sign-in/up, MFA enrolment/challenge, secure session persistence |
| `apps/client` | Flutter | Business application |
| `apps/super_admin` | Flutter | Platform administration application |

Packages are standalone (no Dart pub workspace) so each resolves against the
Flutter/Dart SDK cleanly. Pure-Dart packages do not depend on Flutter.

## 3. Data access rules

1. **Reads**: RLS-protected tables are readable by active tenant members according
   to `app.can_read_tenant()` (full, read-only grace/expired, or blocked). The
   offline app reads from Drift and refreshes with `sync_pull` + Supabase queries.
2. **Direct writes**: only master data and `draft` documents (RLS `WITH CHECK`s
   require `app.can_write_tenant()` and the relevant `*.manage` permission). Drafts
   can be edited freely. Once confirmed, triggers reject updates/deletes and RLS
   no longer exposes the row.
3. **Posting / business operations**: confirmations, payments, returns, expenses,
   cash closing, reconciliation, team management, settings, sync and all platform
   operations go through `SECURITY DEFINER` RPCs. Each re-checks auth, permission
   and licence state; nothing trusts the client.
4. **Money**: `numeric(19,4)` in PostgreSQL, `Money` (BigInt scaled by 10,000) in
   Dart. No floating point for money or quantities anywhere.

## 4. Offline-first flow (client)

```
UI action → repository
   ├─ read path:  Drift stream (instant)  ◄── sync_pull / refresh (background)
   └─ write path: optimistic local write + outbox row (idempotency key, payload)
                       │
                       ▼ (connectivity regained / manual / periodic)
             sync_push(tenant, [ops], device)
                       │ per-operation result: applied | duplicate | conflict | rejected
                       ▼
           applied   → mark outbox done, store server result
           conflict  → keep local row flagged, show server_state, require user decision
           rejected  → surface error (validation / permission / licence), keep for retry after fix
```

* Documents are **never silently overwritten**: server-side optimistic concurrency
  (`expected_updated_at`) returns `STALE_WRITE` with `server_state`.
* Each operation carries a stable `idempotency_key`; retries after a lost response
  return `duplicate` with the original result instead of posting twice.
* Confirm operations are atomic on the server (document + ledger + stock + audit).

## 5. Error model

| Layer | Convention |
|-------|------------|
| SQL RPCs | `RAISE EXCEPTION` with SQLSTATE: `22023`/`23514` validation, `42501` permission/licence, `28000` unauthenticated, `P0002` not found, `55000` invalid state/immutability, `23505` duplicate/idempotency conflict, `P0001` plan limit |
| Sync | Maps SQLSTATE to stable codes: `VALIDATION_FAILED`, `PERMISSION_DENIED`, `LICENSE_RESTRICTED`, `NOT_FOUND`, `INVALID_STATE`, `BUSINESS_RULE_VIOLATION`, `DUPLICATE`, plus `STALE_WRITE`, `MISSING_BASE_VERSION`, `ID_COLLISION`, `IDEMPOTENCY_KEY_REUSED`, `UNKNOWN_OPERATION` |
| Dart | `Result<T>` for pure logic; typed exceptions mapped to localized messages in the UI |

## 6. CI/CD

* `backend.yml` — real PostgreSQL service; runs every migration, then the SQL
  behaviour suite (registration/RLS/licensing, accounting engine, trading cycle,
  Super Admin/licensing, sync/team).
* `dart_packages.yml` — analyze + test each pure-Dart package.
* `flutter_packages.yml` — analyze + test design system, database, authentication.
* `client.yml` / `super_admin.yml` — analyze, test, then build six targets
  (Android, iOS, Windows, Linux, macOS, and web as an extra smoke target) and upload
  artifacts.
* `release.yml` — on version tags, downloads the built artifacts and publishes a
  versioned GitHub Release. Signing keys are optional external secrets; debug
  artifacts are produced without them.

A workflow is only reported as passing in `DEVELOPMENT_STATUS.md` after it has
actually completed successfully in GitHub Actions.
