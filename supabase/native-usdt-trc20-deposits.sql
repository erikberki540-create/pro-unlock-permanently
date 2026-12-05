-- Wallet and native USDT TRC20 deposits for PRO UNLOCK PERMANENTLY
-- This migration is also applied to Supabase project zqjrbakzgdcxskmwrkre.
-- Customers can only create/read their own requests. Only a trusted server
-- using the Supabase service role may confirm a deposit and credit a wallet.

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
  transaction_type text not null,
  note text,
  created_at timestamptz not null default now()
);
alter table public.wallet_transactions drop constraint if exists wallet_transactions_transaction_type_check;
alter table public.wallet_transactions add constraint wallet_transactions_transaction_type_check check (transaction_type in ('order_debit','admin_credit','deposit_credit'));
create index if not exists wallet_transactions_user_created_idx on public.wallet_transactions(user_id, created_at desc);
alter table public.wallets enable row level security;
alter table public.wallet_transactions enable row level security;
drop policy if exists "pro_unlock_wallet_read_own_or_admin" on public.wallets;
create policy "pro_unlock_wallet_read_own_or_admin" on public.wallets for select to authenticated using (user_id = auth.uid() or (auth.jwt() -> 'app_metadata' ->> 'role') = 'admin');
drop policy if exists "pro_unlock_wallet_transactions_read_own_or_admin" on public.wallet_transactions;
create policy "pro_unlock_wallet_transactions_read_own_or_admin" on public.wallet_transactions for select to authenticated using (user_id = auth.uid() or (auth.jwt() -> 'app_metadata' ->> 'role') = 'admin');
revoke all on public.wallets from anon, authenticated;
revoke all on public.wallet_transactions from anon, authenticated;
grant select on public.wallets to authenticated;
grant select on public.wallet_transactions to authenticated;

create sequence if not exists public.usdt_deposit_micro_sequence minvalue 1 maxvalue 999 cycle;
create table if not exists public.usdt_deposit_settings (
  id boolean primary key default true check (id),
  wallet_address text,
  updated_at timestamptz not null default now()
);
insert into public.usdt_deposit_settings(id) values (true) on conflict (id) do nothing;
alter table public.usdt_deposit_settings enable row level security;
revoke all on public.usdt_deposit_settings from anon, authenticated;

create table if not exists public.usdt_deposits (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  requested_usd numeric(12,2) not null check (requested_usd between 5 and 5000),
  expected_usdt numeric(20,6) not null unique,
  destination_address text not null,
  status text not null default 'pending' check (status in ('pending','confirmed','expired')),
  txid text unique,
  confirmed_amount numeric(20,6),
  expires_at timestamptz not null default (now() + interval '2 hours'),
  confirmed_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists usdt_deposits_user_created_idx on public.usdt_deposits(user_id, created_at desc);
create index if not exists usdt_deposits_pending_idx on public.usdt_deposits(status, expires_at);
alter table public.usdt_deposits enable row level security;
drop policy if exists "usdt_deposits_read_own_or_admin" on public.usdt_deposits;
create policy "usdt_deposits_read_own_or_admin" on public.usdt_deposits for select to authenticated using (user_id = auth.uid() or (auth.jwt() -> 'app_metadata' ->> 'role') = 'admin');
revoke all on public.usdt_deposits from anon, authenticated;
grant select on public.usdt_deposits to authenticated;

create or replace function public.set_usdt_deposit_address(p_wallet_address text)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  if (auth.jwt() -> 'app_metadata' ->> 'role') is distinct from 'admin' then raise exception 'ADMIN_ONLY'; end if;
  if p_wallet_address !~ '^T[1-9A-HJ-NP-Za-km-z]{33}$' then raise exception 'INVALID_TRON_ADDRESS'; end if;
  update public.usdt_deposit_settings set wallet_address = p_wallet_address, updated_at = now() where id = true;
end;
$$;

create or replace function public.create_usdt_deposit(p_usd_amount numeric(12,2))
returns table(deposit_id uuid, requested_usd numeric(12,2), expected_usdt numeric(20,6), destination_address text, expires_at timestamptz)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_user_id uuid := auth.uid(); v_address text; v_expected numeric(20,6); v_deposit_id uuid; v_suffix integer;
begin
  if v_user_id is null then raise exception 'AUTH_REQUIRED'; end if;
  if p_usd_amount is null or p_usd_amount < 5 or p_usd_amount > 5000 or round(p_usd_amount,2) <> p_usd_amount then raise exception 'INVALID_DEPOSIT_AMOUNT'; end if;
  select wallet_address into v_address from public.usdt_deposit_settings where id = true;
  if v_address is null then raise exception 'DEPOSIT_WALLET_NOT_CONFIGURED'; end if;
  loop
    v_suffix := nextval('public.usdt_deposit_micro_sequence');
    v_expected := p_usd_amount + (v_suffix::numeric / 1000000);
    exit when not exists (select 1 from public.usdt_deposits d where d.expected_usdt = v_expected);
  end loop;
  insert into public.usdt_deposits(user_id, requested_usd, expected_usdt, destination_address)
  values (v_user_id, p_usd_amount, v_expected, v_address)
  returning id, usdt_deposits.expires_at into v_deposit_id, expires_at;
  deposit_id := v_deposit_id; requested_usd := p_usd_amount; expected_usdt := v_expected; destination_address := v_address;
  return next;
end;
$$;

create or replace function public.confirm_usdt_deposit(p_deposit_id uuid, p_txid text, p_confirmed_amount numeric(20,6))
returns boolean language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_deposit public.usdt_deposits%rowtype;
begin
  if auth.role() <> 'service_role' then raise exception 'SERVICE_ROLE_ONLY'; end if;
  if p_txid is null or length(p_txid) < 20 or p_confirmed_amount is null then raise exception 'INVALID_CHAIN_PAYMENT'; end if;
  select * into v_deposit from public.usdt_deposits where id = p_deposit_id for update;
  if not found or v_deposit.status <> 'pending' or v_deposit.expires_at < now() or p_confirmed_amount <> v_deposit.expected_usdt then return false; end if;
  update public.usdt_deposits set status='confirmed', txid=p_txid, confirmed_amount=p_confirmed_amount, confirmed_at=now() where id=p_deposit_id;
  insert into public.wallets(user_id) values (v_deposit.user_id) on conflict (user_id) do nothing;
  update public.wallets set balance=balance+v_deposit.requested_usd, updated_at=now() where user_id=v_deposit.user_id;
  insert into public.wallet_transactions(user_id,amount,transaction_type,note) values (v_deposit.user_id,v_deposit.requested_usd,'deposit_credit','USDT TRC20 deposit · '||p_txid);
  return true;
exception when unique_violation then return false;
end;
$$;

revoke all on function public.set_usdt_deposit_address(text) from public, anon;
revoke all on function public.create_usdt_deposit(numeric) from public, anon;
revoke all on function public.confirm_usdt_deposit(uuid,text,numeric) from public, anon, authenticated;
grant execute on function public.set_usdt_deposit_address(text) to authenticated;
grant execute on function public.create_usdt_deposit(numeric) to authenticated;
grant execute on function public.confirm_usdt_deposit(uuid,text,numeric) to service_role;
