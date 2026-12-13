-- PRO UNLOCK PERMANENTLY: customer-visible order replies and rejected status
-- Run once in Supabase Dashboard -> SQL Editor.
alter table public.orders add column if not exists reply text;

alter table public.orders drop constraint if exists orders_status_check;
alter table public.orders
  add constraint orders_status_check
  check (status in ('pending','processing','completed','cancelled','rejected'));

comment on column public.orders.reply is
  'Administrator-provided service result or message visible to the order owner.';
