-- PRO UNLOCK PERMANENTLY: secure customer wallet and server-priced orders
-- Run once in Supabase Dashboard -> SQL Editor.

create table if not exists public.wallets (
  user_id uuid primary key references auth.users(id) on delete cascade,
  balance numeric(12,2) not null default 0 check (balance >= 0),
  updated_at timestamptz not null default now()
);
create table if not exists public.wallet_transactions (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  order_id uuid references public.orders(id) on delete set null,
  amount numeric(12,2) not null check (amount <> 0),
  transaction_type text not null check (transaction_type in ('order_debit','admin_credit')),
  note text,
  created_at timestamptz not null default now()
);
create index if not exists wallet_transactions_user_created_idx on public.wallet_transactions(user_id, created_at desc);
alter table public.wallets enable row level security;
alter table public.wallet_transactions enable row level security;
drop policy if exists "pro_unlock_wallet_read_own_or_admin" on public.wallets;
create policy "pro_unlock_wallet_read_own_or_admin" on public.wallets for select to authenticated
using (user_id = auth.uid() or (auth.jwt() -> 'app_metadata' ->> 'role') = 'admin');
drop policy if exists "pro_unlock_wallet_transactions_read_own_or_admin" on public.wallet_transactions;
create policy "pro_unlock_wallet_transactions_read_own_or_admin" on public.wallet_transactions for select to authenticated
using (user_id = auth.uid() or (auth.jwt() -> 'app_metadata' ->> 'role') = 'admin');
revoke all on public.wallets from anon, authenticated;
revoke all on public.wallet_transactions from anon, authenticated;
grant select on public.wallets to authenticated;
grant select on public.wallet_transactions to authenticated;

alter table public.services enable row level security;
drop policy if exists "pro_unlock_admin_update_services" on public.services;
create policy "pro_unlock_admin_update_services" on public.services for update to authenticated
using ((auth.jwt() -> 'app_metadata' ->> 'role') = 'admin')
with check ((auth.jwt() -> 'app_metadata' ->> 'role') = 'admin');

create or replace function public.pro_unlock_guard_order_insert()
returns trigger language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  if current_setting('app.pro_unlock_order_rpc', true) is distinct from 'true' then
    raise exception 'ORDER_MUST_USE_SECURE_CHECKOUT';
  end if;
  return new;
end;
$$;
drop trigger if exists pro_unlock_guard_order_insert on public.orders;
create trigger pro_unlock_guard_order_insert before insert on public.orders
for each row execute function public.pro_unlock_guard_order_insert();

create or replace function public.get_my_wallet_balance()
returns numeric(12,2) language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_user_id uuid := auth.uid(); v_balance numeric(12,2);
begin
  if v_user_id is null then raise exception 'AUTH_REQUIRED'; end if;
  insert into public.wallets(user_id) values (v_user_id) on conflict (user_id) do nothing;
  select balance into v_balance from public.wallets where user_id = v_user_id;
  return v_balance;
end;
$$;

create or replace function public.place_order_with_wallet(
  p_service_id text, p_device_identifier text, p_device_model text default null, p_notes text default null
)
returns uuid language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_user_id uuid := auth.uid();
  v_service_id text; v_service_name text; v_price numeric(12,2);
  v_balance numeric(12,2); v_order_id uuid;
begin
  if v_user_id is null then raise exception 'AUTH_REQUIRED'; end if;
  if nullif(trim(p_device_identifier), '') is null then raise exception 'DEVICE_IDENTIFIER_REQUIRED'; end if;
  select id::text, name, price into v_service_id, v_service_name, v_price
    from public.services where id::text = p_service_id and active = true for share;
  if not found then raise exception 'SERVICE_NOT_AVAILABLE'; end if;
  if v_price is null or v_price < 0 then raise exception 'INVALID_SERVICE_PRICE'; end if;
  insert into public.wallets(user_id) values (v_user_id) on conflict (user_id) do nothing;
  select balance into v_balance from public.wallets where user_id = v_user_id for update;
  if v_balance < v_price then raise exception 'INSUFFICIENT_BALANCE'; end if;
  perform set_config('app.pro_unlock_order_rpc', 'true', true);
  insert into public.orders(user_id, service_id, service_name, service_price, device_identifier, device_model, notes, status)
  values (v_user_id, v_service_id, v_service_name, v_price, trim(p_device_identifier),
          nullif(trim(p_device_model), ''), nullif(trim(p_notes), ''), 'pending')
  returning id into v_order_id;
  update public.wallets set balance = balance - v_price, updated_at = now() where user_id = v_user_id;
  if v_price > 0 then
    insert into public.wallet_transactions(user_id, order_id, amount, transaction_type, note)
    values (v_user_id, v_order_id, -v_price, 'order_debit', 'Service order: ' || v_service_name);
  end if;
  return v_order_id;
end;
$$;

create or replace function public.admin_adjust_wallet(p_user_id uuid, p_amount numeric(12,2), p_note text default null)
returns numeric(12,2) language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_balance numeric(12,2);
begin
  if (auth.jwt() -> 'app_metadata' ->> 'role') is distinct from 'admin' then raise exception 'ADMIN_ONLY'; end if;
  if p_user_id is null or p_amount is null or p_amount <= 0 then raise exception 'INVALID_CREDIT_AMOUNT'; end if;
  insert into public.wallets(user_id) values (p_user_id) on conflict (user_id) do nothing;
  select balance into v_balance from public.wallets where user_id = p_user_id for update;
  update public.wallets set balance = balance + p_amount, updated_at = now()
   where user_id = p_user_id returning balance into v_balance;
  insert into public.wallet_transactions(user_id, amount, transaction_type, note)
  values (p_user_id, p_amount, 'admin_credit', coalesce(nullif(trim(p_note), ''), 'Administrator credit'));
  return v_balance;
end;
$$;

revoke all on function public.get_my_wallet_balance() from public, anon;
revoke all on function public.place_order_with_wallet(text, text, text, text) from public, anon;
revoke all on function public.admin_adjust_wallet(uuid, numeric, text) from public, anon;
grant execute on function public.get_my_wallet_balance() to authenticated;
grant execute on function public.place_order_with_wallet(text, text, text, text) to authenticated;
grant execute on function public.admin_adjust_wallet(uuid, numeric, text) to authenticated;
