#!/usr/bin/env bash
# Runs the full backend test suite against a disposable PostgreSQL database.
#
# Local usage (unix-socket cluster):
#   PGHOST=/path/to/socket PGPORT=5432 PGUSER=postgres supabase/tests/run_tests.sh
# Or with a connection URI for a maintenance database (the user must be able to
# create/drop databases, e.g. the postgres superuser in CI):
#   ADMIN_DATABASE_URL="postgresql://postgres:postgres@localhost:5432/postgres" supabase/tests/run_tests.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DB_NAME="${TEST_DB_NAME:-professor_test}"
export PGOPTIONS="${PGOPTIONS:-} -c client_min_messages=warning"

if [[ -n "${ADMIN_DATABASE_URL:-}" ]]; then
  ADMIN=(psql "$ADMIN_DATABASE_URL" -v ON_ERROR_STOP=1 -q)
  RUN=(psql "$ADMIN_DATABASE_URL" -v ON_ERROR_STOP=1 -q -t -A)
else
  : "${PGHOST:?Set PGHOST or ADMIN_DATABASE_URL}"
  : "${PGPORT:=5432}"
  : "${PGUSER:=postgres}"
  export PGHOST PGPORT PGUSER
  ADMIN=(psql -d postgres -v ON_ERROR_STOP=1 -q)
  RUN=(psql -v ON_ERROR_STOP=1 -q -t -A)
fi

run_on_db() {
  local db="$1"; shift
  if [[ -n "${ADMIN_DATABASE_URL:-}" ]]; then
    psql "${ADMIN_DATABASE_URL%/*}/$db" -v ON_ERROR_STOP=1 -q -t -A "$@"
  else
    psql -d "$db" -v ON_ERROR_STOP=1 -q -t -A "$@"
  fi
}

echo "› Resetting database $DB_NAME"
"${ADMIN[@]}" -c "drop database if exists \"$DB_NAME\";" -c "create database \"$DB_NAME\";"

echo "› Applying Supabase compatibility shim"
run_on_db "$DB_NAME" -f "$ROOT/supabase/tests/bootstrap_test.sql" > /dev/null

echo "› Applying migrations"
for f in "$ROOT"/supabase/migrations/*.sql; do
  echo "   - $(basename "$f")"
  run_on_db "$DB_NAME" -f "$f" > /dev/null
done

run_on_db "$DB_NAME" -f "$ROOT/supabase/tests/helpers.sql" > /dev/null

status=0
ERR_LOG="$(mktemp)"
trap 'rm -f "$ERR_LOG"' EXIT
for f in "$ROOT"/supabase/tests/[0-9][0-9]_*.sql; do
  name="$(basename "$f")"
  if run_on_db "$DB_NAME" -f "$f" > /dev/null 2>"$ERR_LOG"; then
    echo "PASS  $name"
  else
    echo "FAIL  $name"
    cat "$ERR_LOG"
    status=1
  fi
done

if [[ $status -eq 0 ]]; then
  echo "All backend tests passed."
fi
exit $status
