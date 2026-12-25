-- The Professor — optional seed / bootstrap helper
--
-- Runs after migrations on `supabase db reset` (or manually with psql). It never
-- contains secrets and never creates fake business data for production.
--
-- 1) Plans, permissions, system roles, app_config defaults and chart templates
--    are already inserted by migration 20261225001500_defaults.sql.
--
-- 2) Platform administrators CANNOT be created through the public API by design.
--    To bootstrap the first Super Admin after creating their auth user (via the
--    Supabase dashboard or sign-up), run one of the following:
--
--      -- local psql / SQL editor:
--      select public.bootstrap_platform_admin('owner@yourcompany.com', 'owner');
--
--      -- or with the service role from a trusted server:
--      select public.bootstrap_platform_admin('owner@yourcompany.com', 'owner');
--
--    or run the statements below with the email substituted. The helper is
--    executable only by the service_role / database owner and refuses to run
--    once an active owner already exists unless p_force is true.
--
-- 3) Demo data is intentionally NOT seeded. Use the Flutter client's
--    "Create a business" flow (public.register_tenant) to exercise the real
--    self-service onboarding path.

do $$
begin
  if current_setting('app.bootstrap_admin_email', true) is not null
     and length(btrim(current_setting('app.bootstrap_admin_email', true))) > 0 then
    perform public.bootstrap_platform_admin(current_setting('app.bootstrap_admin_email'), 'owner');
    raise notice 'Bootstrapped platform owner for %', current_setting('app.bootstrap_admin_email');
  else
    raise notice 'No app.bootstrap_admin_email set; skipping platform admin bootstrap (see seed.sql header).';
  end if;
end
$$;
