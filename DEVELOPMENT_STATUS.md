# Development status

_Last updated: 2026-12-26_

## Current phase

**Phase 1 — Backend foundation (complete & verified locally) → Phase 2 — Dart/Flutter packages and apps (in progress)**

## Completed

### Backend (`supabase/`)
- 20 ordered migrations (`0001`–`0020`) covering schemas, tenancy, RLS, licensing,
  double-entry accounting engine, sales, purchases, inventory (WAC, movements,
  adjustments, transfers, counts), finance (expenses, account transfers, cash
  closing, bank reconciliation), registration/team, offline sync (`sync_push` /
  `sync_pull` + handlers), Super Admin RPCs, reporting RPCs, defaults/templates,
  grants/RLS hardening, inventory GL posting, optional Storage/Realtime
  integration, and service-role bootstrap of the first platform admin.
- SQL behaviour test suite (`supabase/tests/run_tests.sh` + 5 suites):
  - `01_registration_rls_licensing.sql` — registration seed data, tenant
    isolation, invitations, trial limits, licence grace/expiry/suspension, RLS.
  - `02_accounting_engine.sql` — balanced entries, idempotency, validation,
    cross-tenant guards, numbering, immutability, reversals, period locks.
  - `03_sales_purchase_inventory_finance.sql` — purchase → payment → sale
    (tax/discount/COGS) → split/partial payments → return → avg cost → expense
    → transfer → cash closing → bank reconciliation → stock transfer/negative
    stock → adjustments/counts → trial balance, P&L, balance sheet, dashboard,
    party statements.
  - `04_admin.sql` — platform admin authorization, MFA/AAL2, tenant lifecycle,
    licence lifecycle, configurable plans, admin management, last-owner
    protection, soft delete, audit logs, bootstrap helper.
  - `05_sync_and_team.sql` — offline batch push (11 op types with client UUIDs),
    duplicate replay, idempotency-key reuse conflict, stale-write conflict with
    `server_state`, rebase retry, missing base version, validation/unknown
    rejections, cross-tenant ID-collision guard, role permission gates, expired
    licence read-only rejection, incremental pull, invite/accept/update member,
    last-owner protection, settings merge and audit logs.
- **Local result:** all 5 suites pass against PostgreSQL 18.7 on a fresh
  `professor_test` database (`All backend tests passed.`).
- `supabase/functions/validate-license/index.ts` — Deno Edge Function using the
  caller JWT and `public.get_my_entitlements`.
- `supabase/seed.sql`, `.env.example`, `.gitignore`, `README.md`, `docs/`.

### Dart pure packages (CI-verified)
- `core`, `accounting_engine`, `licensing`, `synchronization`, `reporting`,
  `shared_models`, `database` — green in the "Dart packages" workflow
  (`flutter test` + `dart analyze` per package; database uses codegen).

### Flutter packages (CI-verified)
- `design_system` (themes, Material 3 widgets, bilingual l10n, design tokens),
  `authentication` (Supabase auth, secure storage, MFA TOTP, tenant service,
  error mapping), `database` (Drift schema, outbox store, pull cursor store,
  server mirror) — green in the "Flutter packages" workflow.

### Super Admin app (`apps/super_admin`)
- Implemented: platform login, session state machine with MFA/AAL2 step-up
  (enroll/verify TOTP), responsive shell (sidebar on wide, bottom nav on
  mobile), platform dashboard, tenant list/detail with search/status filters,
  tenant status actions, licence issue/extend/renew/change-plan/edit/suspend/
  reactivate/cancel, configurable plan CRUD (`admin_upsert_plan`), platform
  admin management, audit log browsing, language/theme persistence.
- CI: `flutter analyze` and `flutter test` green
  (`Flutter apps` workflow, `super_admin` matrix entries).

### Client app (`apps/client`) — implemented (CI-verified)
- Build-time Supabase config gate, Supabase client/auth providers, Drift
  database + outbox + pull cursor providers, `SupabaseSyncGateway` for
  `sync_push`/`sync_pull`, `SyncEngine`/`SyncPuller` wiring,
  `SyncController` (push loop + incremental pull with mirror apply).
- Full bilingual (AR/EN) + light/dark Material 3 app (mobile bottom nav and
  desktop sidebar): premium auth (login, register, password reset),
  tenant chooser / onboarding / pending invitations, dashboard, POS with cart
  and checkout, sales invoices (create, confirm, void, payment, search,
  filters, CSV clipboard export), purchases, customers/suppliers with
  statement dialog, inventory (products, warehouses, stock levels, movements,
  adjustments), finance (chart of accounts, expenses, account transfers),
  accounting (journal entries, posting, reversal, chart of accounts,
  accounting periods close/reopen), reports (trial balance, P&L, balance
  sheet, general ledger, party statement), team (members, roles, invites,
  suspend/activate), offline sync center (outbox, retry/resolve conflicts,
  discard, full refresh), settings (business profile, language/theme,
  subscription/licence, account switch/sign-out) and in-app update prompt.
- All mutations queue through the offline outbox with idempotency keys;
  permission-aware actions and licence read-only/blocked banners.
- CI: `flutter analyze` and `flutter test` green
  (`Flutter apps` workflow, `client` matrix).

## In progress

- Iterative polish of the client app based on device feedback.

## Outstanding

- External owner configuration (not code): Supabase project URL/anon key,
  applying migrations, Edge Function deployment, first platform admin bootstrap,
  auth/MFA settings, release signing credentials, optional Google Drive
  encrypted backup.
- Client app follow-ups: PDF/Excel export, OS push notifications beyond
  in-app banners, deeper device-level offline field testing.

## Tests

| Suite | Result | Where verified |
|-------|--------|----------------|
| SQL backend (5 suites) | PASS | Local PostgreSQL 18.7 (2026-12-25) |
| Dart / Flutter package tests | PASS | "Dart packages" / "Flutter packages" workflows |
| Super Admin app analyze/test | PASS | "Flutter apps" workflow (`super_admin` matrix) |
| Client sync slice tests | PASS | "Flutter apps" workflow (`client` matrix) |
| Release APKs (Android) | PASS | "Android Build" workflow (2 apps, manual dispatch) |
| Client app analyze/test | PASS | "Flutter apps" workflow (`client` matrix, 2026-12-26) |

## Latest build

- Backend SQL tests: green (local PostgreSQL 18.7).
- Dart packages workflow: green.
- Flutter packages workflow: green (design_system, authentication, database).
- Flutter apps workflow: super_admin and client analyze/test green
  (run `51939355734`, 2026-12-26).
- Android release workflow (`.github/workflows/release.yml`, Android-only, no
  auto-publishing): builds both release APKs with the INTERNET permission
  injected into the generated manifest; artifacts are uploaded manually to
  GitHub release `v0.1.0` (`professor_client_v0.1.0_android.apk`,
  `professor_super_admin_v0.1.0_android.apk`).

## How to run

```bash
PGHOST="$HOME/pgrun" PGPORT=54329 PGUSER=postgres bash supabase/tests/run_tests.sh
```

Flutter apps require `--dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...`.
