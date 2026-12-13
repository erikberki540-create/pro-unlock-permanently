-- Add UnlockTool Restore service to the secure checkout catalogue.
-- Run this once in Supabase Dashboard -> SQL Editor for project zqjrbakzgdcxskmwrkre.
-- Checkout uses this database row as the authoritative service name and price.

insert into public.services (name, description, price, active)
select
  'UnlockTool Restore Failed Backup File Supported',
  'BYPASS service. Instant delivery. Enter the device serial number. Only submit devices you own or are authorized to manage.',
  15.00,
  true
where not exists (
  select 1
  from public.services
  where lower(trim(name)) = lower(trim('UnlockTool Restore Failed Backup File Supported'))
);

-- Keep the existing service active and its checkout price synchronized at USD 15.00.
update public.services
set price = 15.00,
    active = true,
    description = 'BYPASS service. Instant delivery. Enter the device serial number. Only submit devices you own or are authorized to manage.'
where lower(trim(name)) = lower(trim('UnlockTool Restore Failed Backup File Supported'));
