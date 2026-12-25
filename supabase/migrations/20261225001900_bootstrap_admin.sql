-- The Professor — 0019: one-time platform owner bootstrap (service role only)
--
-- Creating a Super Admin is deliberately impossible through the public API.
-- The first platform owner is bootstrapped by the database owner / service_role
-- from the Supabase SQL editor, a migration job, or seed.sql. Regular
-- authenticated clients have no EXECUTE privilege on this function.

create or replace function public.bootstrap_platform_admin(
  p_email text,
  p_role public.admin_role default 'owner',
  p_force boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid;
  v_existing public.platform_admins;
  v_previous jsonb;
  v_owners integer;
  v_row public.platform_admins;
begin
  select u.id into v_user
  from auth.users u
  where lower(u.email) = lower(btrim(coalesce(p_email, '')))
  limit 1;
  if v_user is null then
    raise exception 'no user account found for that email; sign the user up first' using errcode = 'P0002';
  end if;

  select count(*) into v_owners
  from public.platform_admins pa
  where pa.role = 'owner' and pa.is_active;

  select * into v_existing from public.platform_admins pa where pa.user_id = v_user for update;

  if v_owners > 0 and not coalesce(p_force, false) then
    raise exception 'an active platform owner already exists; use admin_set_platform_admin from an existing owner session'
      using errcode = '55000';
  end if;

  if found then
    v_previous := to_jsonb(v_existing);
    update public.platform_admins
      set role = p_role, is_active = true
      where user_id = v_user
      returning * into v_row;
  else
    insert into public.platform_admins (user_id, role, is_active, created_by)
    values (v_user, p_role, true, null)
    returning * into v_row;
  end if;

  insert into public.admin_audit_logs (
    admin_user_id, action, target_type, target_id, previous_state, new_state, metadata
  ) values (
    null, 'platform_admin.bootstrapped', 'platform_admin', v_user::text, v_previous, to_jsonb(v_row),
    jsonb_build_object('email', p_email, 'role', p_role, 'forced', coalesce(p_force, false),
                       'via', 'bootstrap_platform_admin')
  );

  return to_jsonb(v_row);
end;
$$;

revoke all on function public.bootstrap_platform_admin(text, public.admin_role, boolean) from public, anon, authenticated;
grant execute on function public.bootstrap_platform_admin(text, public.admin_role, boolean) to service_role;
