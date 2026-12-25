-- Test helpers (test database only; the tests schema is never created in production)

create schema if not exists tests;

grant usage on schema tests to public;

create or replace function tests.eq(p_actual text, p_expected text, p_label text)
returns void
language plpgsql
as $$
begin
  if p_actual is distinct from p_expected then
    raise exception 'ASSERT FAILED [%]: expected <%>, got <%>', p_label, coalesce(p_expected, '<null>'), coalesce(p_actual, '<null>');
  end if;
end;
$$;

create or replace function tests.ok(p_condition boolean, p_label text)
returns void
language plpgsql
as $$
begin
  if p_condition is not true then
    raise exception 'ASSERT FAILED [%]: condition is not true', p_label;
  end if;
end;
$$;

create or replace function tests.throws(p_sql text, p_state text, p_label text)
returns void
language plpgsql
as $$
begin
  begin
    execute p_sql;
  exception when others then
    if sqlerrm like 'ASSERT FAILED%' then
      raise;
    end if;
    if p_state is not null and sqlstate <> p_state then
      raise exception 'ASSERT FAILED [%]: expected SQLSTATE <%>, got <%> (%)', p_label, p_state, sqlstate, sqlerrm;
    end if;
    return;
  end;
  raise exception 'ASSERT FAILED [%]: expected an exception (SQLSTATE %) but the statement succeeded', p_label, coalesce(p_state, 'any');
end;
$$;

create or replace function tests.create_user(p_email text, p_full_name text default null)
returns uuid
language plpgsql
as $$
declare
  v_id uuid := gen_random_uuid();
begin
  insert into auth.users (id, email, raw_user_meta_data, email_confirmed_at)
  values (v_id, p_email, jsonb_build_object('full_name', coalesce(p_full_name, split_part(p_email, '@', 1))), now());
  return v_id;
end;
$$;

create or replace function tests.login(p_user uuid, p_aal text default 'aal1', p_email text default null)
returns void
language plpgsql
as $$
begin
  reset role;
  set local role authenticated;
  perform set_config('request.jwt.claims', json_build_object(
    'sub', p_user::text, 'role', 'authenticated', 'aal', p_aal,
    'email', coalesce(p_email, (select u.email from auth.users u where u.id = p_user))
  )::text, true);
  perform set_config('request.jwt.claim.sub', p_user::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
end;
$$;

create or replace function tests.anon()
returns void
language plpgsql
as $$
begin
  reset role;
  set local role anon;
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  perform set_config('request.jwt.claim.sub', '', true);
end;
$$;

create or replace function tests.as_postgres()
returns void
language plpgsql
as $$
begin
  reset role;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
end;
$$;

create or replace function tests.eq(p_actual bigint, p_expected bigint, p_label text)
returns void
language plpgsql
as $$
begin
  if p_actual is distinct from p_expected then
    raise exception 'ASSERT FAILED [%]: expected <%>, got <%>', p_label, coalesce(p_expected::text, '<null>'), coalesce(p_actual::text, '<null>');
  end if;
end;
$$;

create or replace function tests.stock_on_hand(p_tenant uuid, p_product uuid, p_warehouse uuid)
returns numeric
language sql
security definer
set search_path = ''
as $$
  select coalesce(sum(m.quantity), 0)::numeric(19, 4)
  from public.inventory_movements m
  where m.tenant_id = p_tenant and m.product_id = p_product and m.warehouse_id = p_warehouse;
$$;

grant execute on all functions in schema tests to public;

-- The suite prints notices for each passed section; failures abort with a non-zero exit.
