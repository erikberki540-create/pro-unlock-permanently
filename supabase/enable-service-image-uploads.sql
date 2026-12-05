-- PRO UNLOCK PERMANENTLY: enable admin image uploads
-- Run this once in Supabase Dashboard -> SQL Editor -> New query -> Run.
-- This policy applies only to the existing service-images bucket.
-- It does not expose a service_role key and does not change public site code.

drop policy if exists "pro_unlock_admin_upload_service_images" on storage.objects;

create policy "pro_unlock_admin_upload_service_images"
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'service-images'
  and (auth.jwt() -> 'app_metadata' ->> 'role') = 'admin'
);
