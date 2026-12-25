# Deployment & operations

## 1. What the owner must provide (external, non-repo)

| Item | Why | Where |
|------|-----|-------|
| Supabase project (URL + anon key) | Backend for both apps | Pass to builds as `SUPABASE_URL`, `SUPABASE_ANON_KEY` (`--dart-define`) or repository variables `SUPABASE_URL` / `SUPABASE_ANON_KEY` |
| Apply migrations | Create schema/RLS/RPCs | `supabase link` + `supabase db push`, or run SQL files in order |
| Deploy `validate-license` | Optional server-side licence check | `supabase functions deploy validate-license` |
| First platform admin | Bootstrap Super Admin | Sign up user in Supabase Auth, then run `select public.bootstrap_platform_admin('owner@example.com', 'owner');` as `service_role` / SQL editor |
| TOTP MFA | Required for Super Admin (AAL2) | Supabase Auth → MFA → enable TOTP; enforce for admin users |
| Android release keystore | Signed AAB/APK | CI secrets or local `key.properties` |
| Apple Developer team / certs / profiles | iOS + macOS release | CI secrets / Xcode accounts |
| Windows code-signing cert | Signed installer (optional) | CI secrets |
| Google Drive OAuth (optional) | Encrypted off-device backup | CI/server config; feature off when absent |

No secrets belong in the repository. CI can run analysis, unit/widget tests, SQL
tests and unsigned/debug builds without any owner secrets. Release jobs are only
meaningful once signing secrets and Supabase variables are configured.

## 2. Supabase setup

```bash
# one-time
supabase login
supabase link --project-ref <ref>
supabase db push                  # migrations 0001..0019

# optional Edge Function
supabase functions deploy validate-license
supabase secrets set ALLOWED_ORIGIN=https://admin.your-domain.example

# create platform owner (after signing the user up in Auth)
psql "$SUPABASE_DB_URL" -c "select public.bootstrap_platform_admin('owner@example.com','owner');"
```

`supabase/seed.sql` is a no-op unless `app.bootstrap_admin_email` is set; it
never creates fake tenants or business data.

### Auth settings

* Email provider on; confirm email in production.
* TOTP MFA enabled; Super Admin accounts enrol TOTP; `security.require_admin_mfa`
  stays `true` (default) so AAL2 is enforced.
* Set the redirect URLs for mobile deep links if password recovery / email
  confirmation is used.

### Storage / Realtime

Migration 0018 creates the private bucket `tenant-assets` and policies when the
`storage` schema exists, and adds selected tables to `supabase_realtime` when
the publication exists. It is a no-op on plain PostgreSQL.

## 3. Builds

### Backend tests

```bash
ADMIN_DATABASE_URL="postgresql://postgres:postgres@localhost:5432/postgres" \
  bash supabase/tests/run_tests.sh
# or with an already-running cluster and socket:
PGHOST=/path/to/socket PGPORT=5432 PGUSER=postgres bash supabase/tests/run_tests.sh
```

The script creates `professor_test` (override with `TEST_DB_NAME`), installs
`bootstrap_test.sql`, applies every migration, then runs each
`supabase/tests/NN_*.sql` inside a rolled-back transaction. CI runs it against a
real PostgreSQL service.

### Flutter apps

```bash
flutter pub get
flutter run -d <device> \
  --dart-define=SUPABASE_URL=https://<ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<anon-key>
```

If the defines are missing the apps show a configuration screen with
instructions instead of crashing or using fake data.

Generated code: `packages/shared_models` and `packages/database` use
`build_runner` (`dart run build_runner build --delete-conflicting-outputs`); CI
runs generation before analyze/test/build. Build outputs (`*.g.dart`,
`*.freezed.dart`) are produced in CI and locally, not committed.

### Platforms

Flutter targets configured for both apps: Android, iOS, Windows, Linux, macOS
(web is generated as an additional smoke target for CI). Platform folders are
created with `flutter create --platforms=...` and committed.

## 4. CI/CD (GitHub Actions)

| Workflow | Trigger | What it does |
|----------|---------|--------------|
| `backend.yml` | push / PR | PostgreSQL service; applies migrations; runs SQL behavior suite |
| `dart_packages.yml` | push / PR | For each pure-Dart package: `dart pub get`, analyze, test |
| `flutter_packages.yml` | push / PR | design_system, database (build_runner + sqlite tests), authentication |
| `client.yml` | push / PR | analyze, test, build matrix (Android, iOS, Windows, Linux, macOS, web), artifacts |
| `super_admin.yml` | push / PR | same for the Super Admin app |
| `release.yml` | tag `v*` | downloads build artifacts from the matching run and creates a versioned GitHub Release |

Workflows never print secrets. Build matrices use debug/unsigned builds unless
signing secrets are configured, so they succeed without owner secrets.

## 5. Release checklist

1. Backend SQL suite green on `main`.
2. Dart/Flutter analyze + tests green.
3. All six platform builds green for both apps.
4. Tag `vX.Y.Z` → `release.yml` publishes artifacts.
5. Production Supabase project has migrations applied, MFA enforced for admins,
   first platform admin bootstrapped, Edge Function deployed.
6. Mobile/desktop packages signed with store credentials (external).

## 6. Backup and recovery

* Database: use Supabase backups / PITR; verify restore procedures externally.
* Tenant data export: reports (CSV/Excel/PDF) and SQL-level exports.
* Optional Google Drive backup: encrypted client-side before upload; off by
  default and requires owner-provided OAuth configuration.
