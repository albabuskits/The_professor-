# THE PROFESSOR — The Professor

A production-oriented, multi-tenant accounting ecosystem:

| Part | Path | Purpose |
|------|------|---------|
| Client app | `apps/client` | Flutter app for businesses (mobile + desktop, AR/EN, light/dark, offline-first) |
| Super Admin app | `apps/super_admin` | Separate Flutter app for platform operators (tenants, genuine licensing, plans, audit) |
| Backend | `supabase/` | PostgreSQL migrations, RLS, SECURITY DEFINER RPCs, Edge Function, SQL test suite |
| Shared packages | `packages/` | Accounting engine, licensing, sync, local Drift DB, reporting, design system, auth, models |
| Docs | `docs/` | Architecture, database, accounting rules, security model, deployment |
| CI/CD | `.github/workflows/` | Backend SQL tests, Dart/Flutter analysis & tests, 6-target builds, versioned releases |

> Live status, what is verified and what is not: **see [`DEVELOPMENT_STATUS.md`](DEVELOPMENT_STATUS.md)**.

## Stack

Flutter · Dart · Material 3 · Riverpod · GoRouter · Freezed + json_serializable ·
Drift (SQLite) · Dio · Flutter Secure Storage · Flutter Local Notifications ·
Supabase (Auth, Postgres + RLS, Storage, Edge Functions, Realtime) · PostgreSQL · GitHub Actions.

## Repository layout

```
apps/
  client/                Flutter business application
  super_admin/           Flutter platform administration application
packages/
  core/                  Money (fixed-point BigInt, 4 dp), Quantity, Result, IDs, Clock
  accounting_engine/     Pure-Dart double-entry rules, tax math, posting templates, statements
  licensing/             Entitlement model, evaluator, plan-limit checks (mirrors server rules)
  synchronization/       Outbox, retry/backoff, conflict resolution, pull cursor (transport-agnostic)
  reporting/             CSV / Excel / PDF report builders
  shared_models/         Freezed domain models shared across packages
  database/              Drift local database, DAOs, outbox tables, converters
  design_system/         Tokens, light/dark Material 3 themes, AR/EN strings, RTL, components
  authentication/        Supabase auth, session, MFA helpers
supabase/
  migrations/            Ordered, idempotent SQL migrations (authoritative backend)
  functions/validate-license/  Deno Edge Function returning server-computed entitlements
  tests/                 Disposable-database SQL test suite (RLS, accounting, licensing, sync)
  seed.sql               Optional bootstrap helper (no fake business data)
docs/                    Architecture, database, accounting, security, deployment
.github/workflows/       CI (tests, builds, releases)
```

## Backend in one minute

* Every business (`tenant`) is isolated with PostgreSQL **RLS** on every table plus
  `SECURITY DEFINER` RPCs that re-check membership, permissions, licence state and plan
  limits server-side.
* Financial documents are **immutable once posted**; corrections are reversals.
  Journal entries must balance, money is `numeric(19,4)` end to end, and every document
  confirmation runs in one database transaction with an idempotency key.
* Licences are real database records with a state machine
  (`trial → active → grace → expired/suspended/cancelled`). Plans are configurable rows,
  not hardcoded client constants. The client only uses entitlements for UI hints; the
  server enforces reads and writes on every request.
* Offline devices push typed operations through `sync_push` with client-generated UUIDs
  and idempotency keys; conflicts (`STALE_WRITE`, `ID_COLLISION`, `IDEMPOTENCY_KEY_REUSED`)
  are reported with server state and **never silently overwrite** financial data.

See [`docs/architecture.md`](docs/architecture.md), [`docs/accounting.md`](docs/accounting.md),
[`docs/security.md`](docs/security.md), [`docs/database.md`](docs/database.md) and
[`docs/deployment.md`](docs/deployment.md).

## Running the backend tests locally

Requires PostgreSQL 14+ and `psql`. No Supabase instance is needed: the suite installs a
small auth/role compatibility shim (`supabase/tests/bootstrap_test.sql`).

```bash
# Unix socket cluster
PGHOST=/path/to/socket PGPORT=5432 PGUSER=postgres bash supabase/tests/run_tests.sh

# or a superuser connection URI (database is created/dropped by the script)
ADMIN_DATABASE_URL="postgresql://postgres:postgres@localhost:5432/postgres" bash supabase/tests/run_tests.sh
```

The script recreates `professor_test`, applies every migration in order and runs every
`supabase/tests/NN_*.sql` file in its own rolled-back transaction.

## Applying the backend to a Supabase project

```bash
supabase link --project-ref <project-ref>
supabase db push                 # applies supabase/migrations in order
supabase functions deploy validate-license
# create your Super Admin user in Supabase Auth, then run once as service_role/owner:
#   select public.bootstrap_platform_admin('owner@yourcompany.com', 'owner');
```

Set the Edge Function secrets if you want to restrict CORS:
`supabase secrets set ALLOWED_ORIGIN=https://your-admin-domain.example`.

## Building the Flutter apps

Flutter 3.27+ (stable channel) and Dart 3.6+ are required. Generated code
(`*.g.dart`, `*.freezed.dart`) is produced with `build_runner` and intentionally not
committed.

```bash
# packages/shared_models and packages/database use code generation
cd packages/shared_models && flutter pub get && dart run build_runner build --delete-conflicting-outputs
cd ../../packages/database && flutter pub get && dart run build_runner build --delete-conflicting-outputs

cd ../../apps/client
flutter pub get
flutter run -d linux \
  --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<anon-key>

cd ../super_admin
flutter pub get
flutter run -d macos \
  --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<anon-key>
```

Nothing is hardcoded to a fake backend: if `SUPABASE_URL` / `SUPABASE_ANON_KEY` are
missing, the app shows a configuration screen explaining how to provide them. The
client never receives a service-role key.

## Configuration required from the owner (external secrets)

The repository contains **no secrets**. To run against a real environment you must
provide, outside the repository:

| Where | What |
|-------|------|
| CI / release secrets (optional for tests) | none — analysis, unit/widget tests, SQL tests and debug builds need no app secrets |
| Dart defines for client & Super Admin | `SUPABASE_URL`, `SUPABASE_ANON_KEY` |
| Supabase project | run migrations; deploy `validate-license`; optionally `ALLOWED_ORIGIN` |
| Supabase Auth | enable email/password; enable TOTP MFA and require AAL2 for Super Admin accounts |
| Bootstrap | create the first auth user, then `select public.bootstrap_platform_admin('email', 'owner');` |
| Android release | keystore + `key.properties` + signing secrets (not in repo) |
| iOS/macOS release | Apple Developer team, certificates, provisioning profiles |
| Windows release | code-signing certificate if publishing signed installers |
| Google Drive backup (optional) | OAuth client id/secret; off by default |

## License

Proprietary — © 2026 The Professor. All rights reserved.
