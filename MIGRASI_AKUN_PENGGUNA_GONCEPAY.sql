-- GONCE.ID: Akun Pengguna, Profil, Goncapay, Top Up dan Pengelolaan Admin
-- Jalankan SATU KALI setelah SETUP_SUPABASE_LENGKAP_FIX.sql.
-- Tidak menghapus data Driver atau katalog.
begin;

-- Perketat akses profil: pengguna hanya dapat membaca profil sendiri.
drop policy if exists "user_profiles_select_all" on public.user_profiles;
drop policy if exists "user_profiles_manage_own" on public.user_profiles;
drop policy if exists "user_profiles_select_own" on public.user_profiles;
create policy "user_profiles_select_own" on public.user_profiles
 for select to authenticated using (auth.uid() = id);
revoke all on public.user_profiles from anon, authenticated;
grant select on public.user_profiles to authenticated;
grant update (full_name, phone) on public.user_profiles to authenticated;

create table if not exists public.user_wallets (
 user_id uuid primary key references auth.users(id) on delete cascade,
 balance bigint not null default 0 check (balance >= 0),
 updated_at timestamptz not null default now()
);
create table if not exists public.user_wallet_transactions (
 id bigint generated always as identity primary key,
 user_id uuid not null references auth.users(id) on delete cascade,
 type text not null check (type in ('topup','admin_add','admin_subtract')),
 amount bigint not null check (amount > 0),
 balance_before bigint not null,
 balance_after bigint not null,
 note text not null default '',
 created_at timestamptz not null default now()
);
create table if not exists public.user_topup_requests (
 id bigint generated always as identity primary key,
 user_id uuid not null references auth.users(id) on delete cascade,
 amount bigint not null check (amount > 0),
 method text not null default 'Transfer Bank',
 note text not null default '',
 status text not null default 'pending' check(status in ('pending','approved','rejected')),
 admin_note text not null default '',
 created_at timestamptz not null default now(),
 reviewed_at timestamptz,
 reviewed_by uuid references auth.users(id)
);

alter table public.user_wallets enable row level security;
alter table public.user_wallet_transactions enable row level security;
alter table public.user_topup_requests enable row level security;
drop policy if exists user_wallets_read_own on public.user_wallets;
create policy user_wallets_read_own on public.user_wallets for select to authenticated using(user_id=auth.uid());
drop policy if exists user_wallet_tx_read_own on public.user_wallet_transactions;
create policy user_wallet_tx_read_own on public.user_wallet_transactions for select to authenticated using(user_id=auth.uid());
drop policy if exists user_topup_read_own on public.user_topup_requests;
create policy user_topup_read_own on public.user_topup_requests for select to authenticated using(user_id=auth.uid());
revoke all on public.user_wallets, public.user_wallet_transactions, public.user_topup_requests from anon, authenticated;
grant select on public.user_wallets, public.user_wallet_transactions, public.user_topup_requests to authenticated;

create or replace function public.gonce_create_user_wallet()
returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
begin
 insert into public.user_wallets(user_id,balance) values(new.id,0) on conflict(user_id) do nothing;
 return new;
end; $$;
drop trigger if exists on_auth_user_wallet_created on auth.users;
create trigger on_auth_user_wallet_created after insert on auth.users
 for each row execute function public.gonce_create_user_wallet();
insert into public.user_wallets(user_id,balance)
 select id,0 from auth.users on conflict(user_id) do nothing;

create or replace function public.gonce_wallet_my_summary()
returns jsonb language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare u uuid:=auth.uid(); w public.user_wallets%rowtype; p public.user_profiles%rowtype; h jsonb;
begin
 if u is null then raise exception 'Silakan masuk terlebih dahulu'; end if;
 select * into p from public.user_profiles where id=u;
 select * into w from public.user_wallets where user_id=u;
 select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at desc),'[]'::jsonb) into h
 from (select type,amount,balance_before,balance_after,note,created_at from public.user_wallet_transactions where user_id=u order by created_at desc limit 30) t;
 return jsonb_build_object('profile',jsonb_build_object('id',p.id,'email',p.email,'full_name',p.full_name,'phone',p.phone,'role',p.role),'balance',coalesce(w.balance,0),'history',h);
end; $$;

create or replace function public.gonce_wallet_request_topup(p_amount bigint,p_method text default 'Transfer Bank',p_note text default '')
returns jsonb language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare u uuid:=auth.uid(); v_id bigint;
begin
 if u is null then raise exception 'Silakan masuk terlebih dahulu'; end if;
 if p_amount is null or p_amount<10000 or p_amount>5000000 then raise exception 'Nominal Top Up harus Rp10.000 sampai Rp5.000.000'; end if;
 insert into public.user_topup_requests(user_id,amount,method,note)
 values(u,p_amount,left(coalesce(p_method,'Transfer Bank'),60),left(coalesce(p_note,''),300)) returning id into v_id;
 return jsonb_build_object('success',true,'request_id',v_id,'status','pending');
end; $$;

create or replace function public.gonce_admin_list_users()
returns jsonb language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare outdata jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.user_profiles where id=auth.uid() and role='admin') then raise exception 'Akses Admin ditolak'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'email',p.email,'full_name',p.full_name,'phone',p.phone,'role',p.role,'created_at',p.created_at,'balance',coalesce(w.balance,0)) order by p.created_at desc),'[]'::jsonb)
 into outdata from public.user_profiles p left join public.user_wallets w on w.user_id=p.id;
 return outdata;
end; $$;

create or replace function public.gonce_admin_list_topups()
returns jsonb language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare outdata jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.user_profiles where id=auth.uid() and role='admin') then raise exception 'Akses Admin ditolak'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',r.id,'user_id',r.user_id,'amount',r.amount,'method',r.method,'note',r.note,'status',r.status,'created_at',r.created_at,'full_name',p.full_name,'email',p.email,'phone',p.phone) order by r.created_at desc),'[]'::jsonb)
 into outdata from public.user_topup_requests r join public.user_profiles p on p.id=r.user_id;
 return outdata;
end; $$;

create or replace function public.gonce_admin_review_topup(p_request_id bigint,p_decision text,p_note text default '')
returns jsonb language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare r public.user_topup_requests%rowtype; w public.user_wallets%rowtype; before_amt bigint;
begin
 if auth.uid() is null or not exists(select 1 from public.user_profiles where id=auth.uid() and role='admin') then raise exception 'Akses Admin ditolak'; end if;
 if p_decision not in ('approved','rejected') then raise exception 'Keputusan tidak valid'; end if;
 select * into r from public.user_topup_requests where id=p_request_id for update;
 if not found or r.status<>'pending' then raise exception 'Permintaan tidak ditemukan atau sudah diproses'; end if;
 if p_decision='approved' then
  insert into public.user_wallets(user_id,balance) values(r.user_id,0) on conflict(user_id) do nothing;
  select * into w from public.user_wallets where user_id=r.user_id for update;
  before_amt:=w.balance;
  update public.user_wallets set balance=balance+r.amount,updated_at=now() where user_id=r.user_id;
  insert into public.user_wallet_transactions(user_id,type,amount,balance_before,balance_after,note)
  values(r.user_id,'topup',r.amount,before_amt,before_amt+r.amount,'Top Up disetujui Admin · #'||r.id);
 end if;
 update public.user_topup_requests set status=p_decision,admin_note=left(coalesce(p_note,''),300),reviewed_at=now(),reviewed_by=auth.uid() where id=r.id;
 return jsonb_build_object('success',true,'status',p_decision);
end; $$;

create or replace function public.gonce_admin_adjust_user_wallet(p_user_id uuid,p_amount bigint,p_action text,p_note text default '')
returns jsonb language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare w public.user_wallets%rowtype; before_amt bigint; after_amt bigint;
begin
 if auth.uid() is null or not exists(select 1 from public.user_profiles where id=auth.uid() and role='admin') then raise exception 'Akses Admin ditolak'; end if;
 if p_amount is null or p_amount<=0 or p_amount>100000000 then raise exception 'Nominal tidak valid'; end if;
 if p_action not in ('add','subtract') then raise exception 'Aksi tidak valid'; end if;
 insert into public.user_wallets(user_id,balance) values(p_user_id,0) on conflict(user_id) do nothing;
 select * into w from public.user_wallets where user_id=p_user_id for update;
 before_amt:=w.balance; after_amt:=case when p_action='add' then before_amt+p_amount else before_amt-p_amount end;
 if after_amt<0 then raise exception 'Saldo tidak mencukupi untuk pengurangan'; end if;
 update public.user_wallets set balance=after_amt,updated_at=now() where user_id=p_user_id;
 insert into public.user_wallet_transactions(user_id,type,amount,balance_before,balance_after,note)
 values(p_user_id,case when p_action='add' then 'admin_add' else 'admin_subtract' end,p_amount,before_amt,after_amt,left(coalesce(p_note,''),300));
 return jsonb_build_object('success',true,'balance',after_amt);
end; $$;

revoke all on function public.gonce_wallet_my_summary() from public;
revoke all on function public.gonce_wallet_request_topup(bigint,text,text) from public;
revoke all on function public.gonce_admin_list_users() from public;
revoke all on function public.gonce_admin_list_topups() from public;
revoke all on function public.gonce_admin_review_topup(bigint,text,text) from public;
revoke all on function public.gonce_admin_adjust_user_wallet(uuid,bigint,text,text) from public;
grant execute on function public.gonce_wallet_my_summary() to authenticated;
grant execute on function public.gonce_wallet_request_topup(bigint,text,text) to authenticated;
grant execute on function public.gonce_admin_list_users() to authenticated;
grant execute on function public.gonce_admin_list_topups() to authenticated;
grant execute on function public.gonce_admin_review_topup(bigint,text,text) to authenticated;
grant execute on function public.gonce_admin_adjust_user_wallet(uuid,bigint,text,text) to authenticated;
commit;
