-- PRO UNLOCK PERMANENTLY: customer-owned device registration and paid-service authorization
-- Apply once in Supabase Dashboard -> SQL Editor. This uses the existing Supabase Auth project.
-- It does NOT remove or bypass Apple Activation Lock. It only controls access to this site's own services.

create table if not exists public.registered_devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  imei text,
  serial_number text,
  model text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint registered_devices_identifier_required check (
    (imei is not null and imei <> '') or
    (serial_number is not null and serial_number <> '')
  ),
  constraint registered_devices_imei_format check (imei is null or imei ~ '^[0-9]{15}$'),
  constraint registered_devices_serial_format check (serial_number is null or serial_number ~ '^[A-Za-z0-9-]{6,64}$')
);

create unique index if not exists registered_devices_imei_unique
  on public.registered_devices (imei) where imei is not null;
create unique index if not exists registered_devices_serial_unique
  on public.registered_devices (upper(serial_number)) where serial_number is not null;
create index if not exists registered_devices_user_created_idx
  on public.registered_devices (user_id, created_at desc);

create table if not exists public.device_registration_events (
  id bigint generated always as identity primary key,
  device_id uuid not null references public.registered_devices(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  event_type text not null check (event_type in ('registered')),
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists device_registration_events_device_created_idx
  on public.device_registration_events (device_id, created_at desc);

alter table public.registered_devices enable row level security;
alter table public.device_registration_events enable row level security;

drop policy if exists "registered_devices_select_own" on public.registered_devices;
create policy "registered_devices_select_own"
  on public.registered_devices for select to authenticated
  using (user_id = auth.uid());

drop policy if exists "registered_devices_insert_own" on public.registered_devices;
create policy "registered_devices_insert_own"
  on public.registered_devices for insert to authenticated
  with check (user_id = auth.uid());

drop policy if exists "device_registration_events_select_own" on public.device_registration_events;
create policy "device_registration_events_select_own"
  on public.device_registration_events for select to authenticated
  using (user_id = auth.uid());

drop policy if exists "device_registration_events_insert_own" on public.device_registration_events;
create policy "device_registration_events_insert_own"
  on public.device_registration_events for insert to authenticated
  with check (
    user_id = auth.uid()
    and exists (
      select 1 from public.registered_devices d
      where d.id = device_id and d.user_id = auth.uid()
    )
  );

revoke all on public.registered_devices from anon;
revoke all on public.device_registration_events from anon;
grant select, insert on public.registered_devices to authenticated;
grant select, insert on public.device_registration_events to authenticated;
