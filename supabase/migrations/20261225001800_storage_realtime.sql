-- The Professor — 0018: optional Supabase Storage + Realtime integration
--
-- Everything here is guarded so the migration also applies cleanly to a plain
-- PostgreSQL database (used by the local/CI test suite) where the Supabase
-- `storage` schema and `supabase_realtime` publication do not exist.

do $storage$
begin
  if not exists (select 1 from information_schema.schemata where schema_name = 'storage') then
    raise notice 'storage schema not present; skipping storage bucket and policies';
    return;
  end if;

  -- Private bucket for tenant files (logos, attachments, generated PDFs).
  insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
  values (
    'tenant-assets', 'tenant-assets', false, 10485760,
    array['image/png', 'image/jpeg', 'image/webp', 'application/pdf', 'text/csv',
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet']
  )
  on conflict (id) do update
    set public = excluded.public,
        file_size_limit = excluded.file_size_limit,
        allowed_mime_types = excluded.allowed_mime_types;

  -- Object paths must start with the tenant id: <tenant_id>/<...>
  execute $p$
    drop policy if exists "tenant_assets_select" on storage.objects;
    create policy "tenant_assets_select" on storage.objects
      for select to authenticated
      using (
        bucket_id = 'tenant-assets'
        and exists (
          select 1 from public.tenants t
          where t.id::text = (storage.foldername(name))[1]
            and app.can_read_tenant(t.id)
        )
      );
  $p$;

  execute $p$
    drop policy if exists "tenant_assets_insert" on storage.objects;
    create policy "tenant_assets_insert" on storage.objects
      for insert to authenticated
      with check (
        bucket_id = 'tenant-assets'
        and exists (
          select 1 from public.tenants t
          where t.id::text = (storage.foldername(name))[1]
            and app.can_write_tenant(t.id)
        )
      );
  $p$;

  execute $p$
    drop policy if exists "tenant_assets_update" on storage.objects;
    create policy "tenant_assets_update" on storage.objects
      for update to authenticated
      using (
        bucket_id = 'tenant-assets'
        and exists (
          select 1 from public.tenants t
          where t.id::text = (storage.foldername(name))[1]
            and app.can_write_tenant(t.id)
        )
      )
      with check (
        bucket_id = 'tenant-assets'
        and exists (
          select 1 from public.tenants t
          where t.id::text = (storage.foldername(name))[1]
            and app.can_write_tenant(t.id)
        )
      );
  $p$;

  execute $p$
    drop policy if exists "tenant_assets_delete" on storage.objects;
    create policy "tenant_assets_delete" on storage.objects
      for delete to authenticated
      using (
        bucket_id = 'tenant-assets'
        and exists (
          select 1 from public.tenants t
          where t.id::text = (storage.foldername(name))[1]
            and app.can_write_tenant(t.id)
            and (owner = auth.uid() or app.has_permission(t.id, 'tenant.manage'))
        )
      );
  $p$;

  raise notice 'storage bucket tenant-assets and tenant-scoped policies installed';
end
$storage$;

-- Realtime: let authorised clients subscribe to operational tables. Realtime
-- enforces the same RLS policies as normal queries, so tenant isolation holds.
do $realtime$
declare
  v_table text;
begin
  if not exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    raise notice 'supabase_realtime publication not present; skipping realtime tables';
    return;
  end if;

  foreach v_table in array array[
    'notifications', 'sales_invoices', 'purchase_invoices', 'inventory_movements',
    'payments', 'expenses', 'licenses', 'tenant_members', 'sales_returns'
  ] loop
    begin
      execute format('alter publication supabase_realtime add table public.%I', v_table);
    exception
      when duplicate_object then
        null; -- already part of the publication
    end;
  end loop;
end
$realtime$;
