-- The Professor — 0001: schemas and shared helpers
-- Internal (non API-exposed) schema for security-definer helpers and triggers.

create schema if not exists app;

revoke all on schema app from public;

comment on schema app is
  'Internal helper functions for The Professor. Not exposed through the API.';

-- Generic updated_at trigger.
create or replace function app.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  -- clock_timestamp() (not transaction-scoped now()) keeps optimistic-concurrency
  -- versions distinct even when a row is updated more than once in one transaction.
  new.updated_at = clock_timestamp();
  return new;
end;
$$;

-- Append-only guard for audit tables.
create or replace function app.prevent_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'Table % is append-only; % is not allowed', tg_table_name, tg_op
    using errcode = '55000';
end;
$$;
