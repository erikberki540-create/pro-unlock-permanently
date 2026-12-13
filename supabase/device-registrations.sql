-- PRO UNLOCK PERMANENTLY: customer device registration records
-- Safe, auditable registration only. This does NOT unlock devices or bypass
-- Apple Activation Lock. Any service fulfillment must use an authorized provider.
-- Run in Supabase SQL Editor after the existing orders table migration.

create table if not exists public.device_registrations (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  order_id uuid references public.orders(id) on delete set null,
  identifier_type text not null check (identifier_type in ('imei', 'serial')),
  device_identifier text not null check (length(trim(device_identifier)) between 5 and 64),
  device_model text,
  ownership_confirmed boolean not null default false,
  status text not null default 'pending'
    check (status in ('pending', 'verified', 'rejected', 'completed')),
  admin_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint device_registrations_ownership_required
    check (ownership_confirmed = true)
);

create unique index if not exists device_registrations_user_identifier_unique
  on public.device_registrations (user_id, lower(trim(device_identifier)));

create index if not exists device_registrations_identifier_lookup
  on public.device_registrations (lower(trim(device_identifier)));

create index if not exists device_registrations_created_at
  on public.device_registrations (created_at desc);

alter table public.device_registrations enable row level security;

drop policy if exists "pro_unlock_customer_read_own_devices" on public.device_registrations;
create policy "pro_unlock_customer_read_own_devices"
  on public.device_registrations for select to authenticated
  using (user_id = auth.uid());

drop policy if exists "pro_unlock_customer_register_own_devices" on public.device_registrations;
create policy "pro_unlock_customer_register_own_devices"
  on public.device_registrations for insert to authenticated
  with check (
    user_id = auth.uid()
    and ownership_confirmed = true
    and status = 'pending'
    and admin_note is null
  );

drop policy if exists "pro_unlock_admin_read_all_devices" on public.device_registrations;
create policy "pro_unlock_admin_read_all_devices"
  on public.device_registrations for select to authenticated
  using ((auth.jwt() -> 'app_metadata' ->> 'role') = 'admin');

drop policy if exists "pro_unlock_admin_update_devices" on public.device_registrations;
create policy "pro_unlock_admin_update_devices"
  on public.device_registrations for update to authenticated
  using ((auth.jwt() -> 'app_metadata' ->> 'role') = 'admin')
  with check ((auth.jwt() -> 'app_metadata' ->> 'role') = 'admin');

create or replace function public.pro_unlock_set_device_registration_updated_at()
returns trigger language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists pro_unlock_device_registration_updated_at on public.device_registrations;
create trigger pro_unlock_device_registration_updated_at
  before update on public.device_registrations
  for each row execute function public.pro_unlock_set_device_registration_updated_at();

comment on table public.device_registrations is
  'Customer-submitted device identifiers for legitimate, authorized service requests. Does not perform device unlocking or Activation Lock bypass.';
