# Development status

_Last updated: 2026-12-25_

## Current phase

**Phase 1 — Backend foundation (complete & verified locally) → Phase 2 — Dart/Flutter apps**

## Completed

### Backend (`supabase/`)
- 19 ordered migrations (`0001`–`0019`) covering schemas, tenancy, RLS, licensing,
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

## In progress

- GitHub Actions workflows (backend SQL tests, Dart packages, Flutter packages,
  client & Super Admin builds, release).
- Dart pure packages: `core`, `accounting_engine`, `licensing`, `synchronization`,
  `reporting`, `shared_models`, `database`.

## Outstanding

- Flutter `design_system`, `authentication`, `apps/client`, `apps/super_admin`.
- Push to GitHub, trigger Actions and fix any failures from real logs.
- External owner configuration (not code): Supabase project URL/anon key,
  applying migrations, Edge Function deployment, first platform admin bootstrap,
  auth/MFA settings, release signing credentials.

## Tests

| Suite | Result | Where verified |
|-------|--------|----------------|
| SQL backend (5 suites) | PASS | Local PostgreSQL 18.7 (2026-12-25) |
| Dart / Flutter package tests | Not run yet | Pending package implementation + CI |
| App builds (6 targets) | Not built yet | Pending Flutter SDK availability (Linux ARM64 GLIBC unavailable locally) |

## Latest build

No Flutter builds have been executed yet. Local environment lacks a runnable
Flutter SDK; builds will be executed on GitHub Actions runners.

## How to run

```bash
PGHOST="$HOME/pgrun" PGPORT=54329 PGUSER=postgres bash supabase/tests/run_tests.sh
```
