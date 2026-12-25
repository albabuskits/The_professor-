-- The Professor — 0002: identity, tenants, roles, permissions, audit

create type public.tenant_status as enum ('pending', 'active', 'suspended', 'cancelled');
create type public.member_status as enum ('invited', 'active', 'suspended', 'removed');
create type public.admin_role as enum ('owner', 'admin', 'support', 'billing');

-- ---------------------------------------------------------------------------
-- Platform configuration
-- ---------------------------------------------------------------------------
create table public.app_config (
  key text primary key,
  value jsonb not null,
  description text,
  updated_by uuid references auth.users (id) on delete set null,
  updated_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Profiles (1:1 with auth.users)
-- ---------------------------------------------------------------------------
create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  email text,
  full_name text not null default '',
  phone text,
  avatar_url text,
  locale text not null default 'ar' check (locale in ('ar', 'en')),
  preferred_theme text not null default 'system' check (preferred_theme in ('system', 'light', 'dark')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create trigger profiles_set_updated_at
  before update on public.profiles
  for each row execute function app.set_updated_at();

-- Automatically create a profile when a user signs up.
create or replace function app.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, email, full_name)
  values (
    new.id,
    new.email,
    coalesce(nullif(new.raw_user_meta_data ->> 'full_name', ''), split_part(coalesce(new.email, ''), '@', 1))
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function app.handle_new_user();

-- ---------------------------------------------------------------------------
-- Platform administrators (Super Admin application only)
-- ---------------------------------------------------------------------------
create table public.platform_admins (
  user_id uuid primary key references auth.users (id) on delete cascade,
  role public.admin_role not null default 'admin',
  is_active boolean not null default true,
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create trigger platform_admins_set_updated_at
  before update on public.platform_admins
  for each row execute function app.set_updated_at();

-- ---------------------------------------------------------------------------
-- Tenants
-- ---------------------------------------------------------------------------
create table public.tenants (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 1 and 200),
  slug text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  legal_name text,
  email text,
  phone text,
  address text,
  country_code text not null default 'YE' check (country_code ~ '^[A-Z]{2}$'),
  base_currency text not null default 'YER' check (base_currency ~ '^[A-Z]{3}$'),
  timezone text not null default 'Asia/Aden',
  status public.tenant_status not null default 'active',
  settings jsonb not null default '{}'::jsonb,
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  suspended_at timestamptz,
  suspension_reason text,
  deleted_at timestamptz
);

create index tenants_status_idx on public.tenants (status);
create index tenants_created_at_idx on public.tenants (created_at desc);

create trigger tenants_set_updated_at
  before update on public.tenants
  for each row execute function app.set_updated_at();

-- ---------------------------------------------------------------------------
-- Branches
-- ---------------------------------------------------------------------------
create table public.branches (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  code text not null,
  name text not null,
  address text,
  phone text,
  is_default boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, code)
);

create unique index branches_one_default_per_tenant
  on public.branches (tenant_id) where is_default;

create trigger branches_set_updated_at
  before update on public.branches
  for each row execute function app.set_updated_at();

-- ---------------------------------------------------------------------------
-- RBAC: permissions, roles (system + optional tenant-specific), mapping
-- ---------------------------------------------------------------------------
create table public.permissions (
  key text primary key,
  category text not null,
  description text not null default ''
);

create table public.roles (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid references public.tenants (id) on delete cascade,
  key text not null,
  name text not null,
  name_ar text not null default '',
  description text not null default '',
  is_system boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index roles_system_key_unique on public.roles (key) where tenant_id is null;
create unique index roles_tenant_key_unique on public.roles (tenant_id, key) where tenant_id is not null;

create trigger roles_set_updated_at
  before update on public.roles
  for each row execute function app.set_updated_at();

create table public.role_permissions (
  role_id uuid not null references public.roles (id) on delete cascade,
  permission_key text not null references public.permissions (key) on delete cascade,
  primary key (role_id, permission_key)
);

-- ---------------------------------------------------------------------------
-- Tenant membership
-- ---------------------------------------------------------------------------
create table public.tenant_members (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  user_id uuid references auth.users (id) on delete cascade,
  role_id uuid not null references public.roles (id) on delete restrict,
  branch_id uuid references public.branches (id) on delete set null,
  status public.member_status not null default 'active',
  invited_email text,
  invited_by uuid references auth.users (id) on delete set null,
  joined_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, user_id)
);

create index tenant_members_user_idx on public.tenant_members (user_id);
create index tenant_members_tenant_idx on public.tenant_members (tenant_id);
create index tenant_members_email_idx on public.tenant_members (tenant_id, lower(invited_email));

create trigger tenant_members_set_updated_at
  before update on public.tenant_members
  for each row execute function app.set_updated_at();

-- ---------------------------------------------------------------------------
-- Audit logs (append-only)
-- ---------------------------------------------------------------------------
create table public.tenant_audit_logs (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  user_id uuid references auth.users (id) on delete set null,
  action text not null,
  entity_type text,
  entity_id text,
  previous_state jsonb,
  new_state jsonb,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index tenant_audit_logs_tenant_idx on public.tenant_audit_logs (tenant_id, created_at desc);
create index tenant_audit_logs_entity_idx on public.tenant_audit_logs (tenant_id, entity_type, entity_id);

create trigger tenant_audit_logs_append_only
  before update or delete on public.tenant_audit_logs
  for each row execute function app.prevent_mutation();

create table public.admin_audit_logs (
  id uuid primary key default gen_random_uuid(),
  admin_user_id uuid references auth.users (id) on delete set null,
  action text not null,
  tenant_id uuid references public.tenants (id) on delete set null,
  target_type text,
  target_id text,
  previous_state jsonb,
  new_state jsonb,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index admin_audit_logs_created_idx on public.admin_audit_logs (created_at desc);
create index admin_audit_logs_tenant_idx on public.admin_audit_logs (tenant_id, created_at desc);

create trigger admin_audit_logs_append_only
  before update or delete on public.admin_audit_logs
  for each row execute function app.prevent_mutation();

-- ---------------------------------------------------------------------------
-- Notifications and attachments
-- ---------------------------------------------------------------------------
create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  title text not null,
  body text not null default '',
  kind text not null default 'info' check (kind in ('info', 'warning', 'success', 'error')),
  entity_type text,
  entity_id text,
  read_at timestamptz,
  created_at timestamptz not null default now()
);

create index notifications_user_idx on public.notifications (user_id, created_at desc);

create table public.attachments (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  entity_type text not null,
  entity_id text not null,
  file_name text not null,
  storage_path text not null,
  content_type text,
  size_bytes bigint check (size_bytes is null or size_bytes >= 0),
  uploaded_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now()
);

create index attachments_entity_idx on public.attachments (tenant_id, entity_type, entity_id);

-- ---------------------------------------------------------------------------
-- Helper: read a platform config value
-- ---------------------------------------------------------------------------
create or replace function app.config_value(p_key text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select value from public.app_config where key = p_key;
$$;

-- Ensure profile exists for the current user (also used by tests / legacy users).
create or replace function app.ensure_profile()
returns public.profiles
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile public.profiles;
  v_user auth.users;
begin
  if auth.uid() is null then
    raise exception 'authentication required' using errcode = '28000';
  end if;
  select * into v_profile from public.profiles where id = auth.uid();
  if found then
    return v_profile;
  end if;
  select * into v_user from auth.users where id = auth.uid();
  if not found then
    raise exception 'user not found' using errcode = '28000';
  end if;
  insert into public.profiles (id, email, full_name)
  values (v_user.id, v_user.email, coalesce(nullif(v_user.raw_user_meta_data ->> 'full_name', ''), split_part(coalesce(v_user.email, ''), '@', 1)))
  on conflict (id) do update set email = excluded.email
  returning * into v_profile;
  return v_profile;
end;
$$;
