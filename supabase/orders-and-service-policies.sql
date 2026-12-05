-- PRO UNLOCK: service permissions and customer orders
-- Run once in Supabase Dashboard -> SQL Editor.
-- This migration does not expose a service_role key in the browser.

alter table public.services enable row level security;

drop policy if exists "pro_unlock_public_active_services" on public.services;
create policy "pro_unlock_public_active_services"
on public.services for select
to anon, authenticated
using (active = true);

drop policy if exists "pro_unlock_admin_all_services" on public.services;
create policy "pro_unlock_admin_all_services"
on public.services for select
to authenticated
using ((auth.jwt() -> 'app_metadata' ->> 'role') = 'admin');

drop policy if exists "pro_unlock_admin_insert_services" on public.services;
create policy "pro_unlock_admin_insert_services"
on public.services for insert
to authenticated
with check ((auth.jwt() -> 'app_metadata' ->> 'role') = 'admin');

drop policy if exists "pro_unlock_admin_update_services" on public.services;
create policy "pro_unlock_admin_update_services"
on public.services for update
to authenticated
using ((auth.jwt() -> 'app_metadata' ->> 'role') = 'admin')
with check ((auth.jwt() -> 'app_metadata' ->> 'role') = 'admin');

drop policy if exists "pro_unlock_admin_delete_services" on public.services;
create policy "pro_unlock_admin_delete_services"
on public.services for delete
to authenticated
using ((auth.jwt() -> 'app_metadata' ->> 'role') = 'admin');

create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  service_id text,
  service_name text not null,
  service_price numeric(10,2) not null default 0 check (service_price >= 0),
  device_identifier text not null,
  device_model text,
  notes text,
  status text not null default 'pending'
    check (status in ('pending','processing','completed','cancelled')),
  created_at timestamptz not null default now()
);

alter table public.orders enable row level security;

drop policy if exists "pro_unlock_customer_insert_own_orders" on public.orders;
create policy "pro_unlock_customer_insert_own_orders"
on public.orders for insert
to authenticated
with check (user_id = auth.uid() and status = 'pending');

drop policy if exists "pro_unlock_customer_read_own_orders" on public.orders;
create policy "pro_unlock_customer_read_own_orders"
on public.orders for select
to authenticated
using (user_id = auth.uid());

drop policy if exists "pro_unlock_admin_read_all_orders" on public.orders;
create policy "pro_unlock_admin_read_all_orders"
on public.orders for select
to authenticated
using ((auth.jwt() -> 'app_metadata' ->> 'role') = 'admin');

drop policy if exists "pro_unlock_admin_update_orders" on public.orders;
create policy "pro_unlock_admin_update_orders"
on public.orders for update
to authenticated
using ((auth.jwt() -> 'app_metadata' ->> 'role') = 'admin')
with check ((auth.jwt() -> 'app_metadata' ->> 'role') = 'admin');

-- Add the requested first service only if it is not already present.
insert into public.services (name, description, price, active, image_url)
select
  'BestActivator 7.00',
  'A12+, XR, XS, XS Max | iOS 18.7. To 27.2 | Only outgoing calls supported | Windows Tool',
  3,
  true,
  'https://zqjrbakzgdcxskmwrkre.supabase.co/storage/v1/object/public/service-images/fbba0bca-fc9d-437a-87c9-5682350b93bf.png'
where not exists (
  select 1 from public.services where lower(name) = lower('BestActivator 7.00')
);

-- Allow only authenticated admins to upload images to the existing service-images bucket.
-- Storage has its own RLS policies; permissions on public.services do not grant file uploads.
drop policy if exists "pro_unlock_admin_upload_service_images" on storage.objects;
create policy "pro_unlock_admin_upload_service_images"
on storage.objects for insert
to authenticated
with check (
  bucket_id = 'service-images'
  and (auth.jwt() -> 'app_metadata' ->> 'role') = 'admin'
);
