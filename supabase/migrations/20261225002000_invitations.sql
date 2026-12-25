-- The Professor — 0020: invitations visible to the invited account
--
-- A pending invitation row is readable by the invitee through RLS, but the
-- tenant name and role are hidden until membership is active. This SECURITY
-- DEFINER endpoint returns only the caller's own pending invitations (matched
-- by the verified email claim in the JWT), so the app can show which business
-- is inviting them without exposing any other tenant data.

create or replace function public.get_my_invitations()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_email text := lower(coalesce(auth.jwt() ->> 'email', ''));
begin
  if v_uid is null then
    raise exception 'authentication required' using errcode = '28000';
  end if;

  return coalesce((
    select jsonb_agg(
      jsonb_build_object(
        'member_id', tm.id,
        'tenant_id', tm.tenant_id,
        'tenant_name', t.name,
        'tenant_slug', t.slug,
        'tenant_status', t.status,
        'role_key', r.key,
        'role_name', r.name,
        'role_name_ar', r.name_ar,
        'invited_email', tm.invited_email,
        'created_at', tm.created_at
      ) order by tm.created_at desc
    )
    from public.tenant_members tm
    join public.tenants t on t.id = tm.tenant_id
    join public.roles r on r.id = tm.role_id
    where tm.status = 'invited'
      and tm.user_id is null
      and tm.invited_email is not null
      and v_email <> ''
      and lower(tm.invited_email) = v_email
      and t.deleted_at is null
  ), '[]'::jsonb);
end;
$$;

revoke all on function public.get_my_invitations() from public, anon;
grant execute on function public.get_my_invitations() to authenticated, service_role;

comment on function public.get_my_invitations() is
  'Lists pending team invitations addressed to the authenticated user''s email.';
