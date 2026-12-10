-- GONCE.ID - Pendaftaran Driver, persetujuan Admin, dan buku saldo.
-- Jalankan setelah SETUP_SUPABASE_LENGKAP_FIX.sql.
-- WAJIB: ganti nilai PIN awal di bawah sebelum menjalankan SQL ini.
begin;
create extension if not exists pgcrypto;
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
create table if not exists private.admin_driver_secret (
  id boolean primary key default true check (id),
  pin_hash text not null
);
-- GANTI PIN INI dengan PIN rahasia milik Admin (minimal 8 karakter), lalu jalankan SQL.
insert into private.admin_driver_secret(id,pin_hash)
values(true, crypt('GANTI_PIN_ADMIN_SEBELUM_DEPLOY', gen_salt('bf')))
on conflict(id) do update set pin_hash=excluded.pin_hash;

create table if not exists public.driver_applications (
 id uuid primary key default gen_random_uuid(),
 full_name text not null,
 phone text not null,
 address text not null,
 vehicle_type text not null,
 area text not null,
 vehicle_info text,
 note text,
 status text not null default 'pending' check(status in ('pending','approved','rejected')),
 rejection_reason text,
 driver_id uuid,
 created_at timestamptz not null default now(),
 reviewed_at timestamptz
);
create table if not exists public.drivers (
 id uuid primary key default gen_random_uuid(),
 application_id uuid not null unique references public.driver_applications(id),
 driver_code text unique not null,
 full_name text not null,
 phone text not null,
 vehicle_type text not null,
 area text not null,
 balance numeric(14,2) not null default 0 check(balance >= 0),
 is_active boolean not null default true,
 created_at timestamptz not null default now()
);
create sequence if not exists public.driver_code_seq start with 1 increment by 1;
create table if not exists public.driver_wallet_transactions (
 id uuid primary key default gen_random_uuid(),
 driver_id uuid not null references public.drivers(id),
 action text not null check(action in ('add','subtract')),
 amount numeric(14,2) not null check(amount > 0),
 balance_before numeric(14,2) not null,
 balance_after numeric(14,2) not null,
 note text,
 created_at timestamptz not null default now()
);
alter table public.driver_applications enable row level security;
alter table public.drivers enable row level security;
alter table public.driver_wallet_transactions enable row level security;
drop policy if exists driver_applications_public_submit on public.driver_applications;
create policy driver_applications_public_submit on public.driver_applications for insert to anon, authenticated with check(status='pending' and driver_id is null);
-- Tidak ada policy SELECT/UPDATE/DELETE publik untuk tabel Driver.
revoke all on public.driver_applications, public.drivers, public.driver_wallet_transactions from anon, authenticated;
grant insert on public.driver_applications to anon, authenticated;
grant usage on schema public to anon, authenticated;

create or replace function public._gonce_check_driver_admin_pin(p_pin text)
returns boolean language plpgsql security definer set search_path=public,private,extensions,pg_temp as $$
declare v_hash text;
begin
 select pin_hash into v_hash from private.admin_driver_secret where id=true;
 if v_hash is null or p_pin is null then return false; end if;
 return v_hash = crypt(p_pin,v_hash);
end; $$;
revoke all on function public._gonce_check_driver_admin_pin(text) from public,anon,authenticated;

create or replace function public.admin_list_driver_applications(p_admin_pin text)
returns jsonb language plpgsql security definer set search_path=public,private,extensions,pg_temp as $$
declare v_result jsonb;
begin
 if not public._gonce_check_driver_admin_pin(p_admin_pin) then raise exception 'PIN Admin salah'; end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'id',a.id,'full_name',a.full_name,'phone',a.phone,'address',a.address,'vehicle_type',a.vehicle_type,
  'area',a.area,'vehicle_info',a.vehicle_info,'note',a.note,'status',a.status,'rejection_reason',a.rejection_reason,
  'driver_id',d.id,'driver_code',d.driver_code,'balance',d.balance
 ) order by a.created_at desc),'[]'::jsonb) into v_result
 from public.driver_applications a left join public.drivers d on d.application_id=a.id;
 return v_result;
end; $$;

create or replace function public.admin_review_driver_application(p_admin_pin text,p_application_id uuid,p_decision text,p_rejection_reason text default '',p_initial_balance numeric default 0)
returns jsonb language plpgsql security definer set search_path=public,private,extensions,pg_temp as $$
declare a public.driver_applications%rowtype; d public.drivers%rowtype; v_code text; v_count bigint;
begin
 if not public._gonce_check_driver_admin_pin(p_admin_pin) then raise exception 'PIN Admin salah'; end if;
 if p_decision not in ('approved','rejected') then raise exception 'Keputusan tidak valid'; end if;
 if coalesce(p_initial_balance,0)<0 then raise exception 'Saldo awal tidak valid'; end if;
 select * into a from public.driver_applications where id=p_application_id for update;
 if not found then raise exception 'Pendaftaran tidak ditemukan'; end if;
 if a.status<>'pending' then raise exception 'Pendaftaran sudah diproses'; end if;
 if p_decision='rejected' then
  update public.driver_applications set status='rejected',rejection_reason=left(coalesce(p_rejection_reason,''),300),reviewed_at=now() where id=a.id;
  return jsonb_build_object('status','rejected');
 end if;
 v_count=nextval('public.driver_code_seq');
 v_code='GNC-'||lpad(v_count::text,6,'0');
 insert into public.drivers(application_id,driver_code,full_name,phone,vehicle_type,area,balance)
 values(a.id,v_code,a.full_name,a.phone,a.vehicle_type,a.area,coalesce(p_initial_balance,0)) returning * into d;
 update public.driver_applications set status='approved',driver_id=d.id,reviewed_at=now() where id=a.id;
 if coalesce(p_initial_balance,0)>0 then
  insert into public.driver_wallet_transactions(driver_id,action,amount,balance_before,balance_after,note)
  values(d.id,'add',p_initial_balance,0,p_initial_balance,'Saldo awal aktivasi Driver');
 end if;
 return jsonb_build_object('status','approved','driver_id',d.id,'driver_code',d.driver_code,'balance',d.balance);
end; $$;

create or replace function public.admin_adjust_driver_balance(p_admin_pin text,p_driver_id uuid,p_amount numeric,p_action text,p_note text default '')
returns jsonb language plpgsql security definer set search_path=public,private,extensions,pg_temp as $$
declare d public.drivers%rowtype; v_after numeric;
begin
 if not public._gonce_check_driver_admin_pin(p_admin_pin) then raise exception 'PIN Admin salah'; end if;
 if p_action not in ('add','subtract') or p_amount is null or p_amount<=0 then raise exception 'Nominal atau jenis transaksi tidak valid'; end if;
 select * into d from public.drivers where id=p_driver_id for update;
 if not found then raise exception 'Driver tidak ditemukan'; end if;
 v_after=case when p_action='add' then d.balance+p_amount else d.balance-p_amount end;
 if v_after<0 then raise exception 'Saldo tidak mencukupi'; end if;
 update public.drivers set balance=v_after where id=d.id;
 insert into public.driver_wallet_transactions(driver_id,action,amount,balance_before,balance_after,note)
 values(d.id,p_action,p_amount,d.balance,v_after,left(coalesce(p_note,''),300));
 return jsonb_build_object('balance',v_after,'balance_before',d.balance,'action',p_action);
end; $$;

create or replace function public.admin_driver_wallet_history(p_admin_pin text,p_driver_id uuid)
returns jsonb language plpgsql security definer set search_path=public,private,extensions,pg_temp as $$
declare v_result jsonb;
begin
 if not public._gonce_check_driver_admin_pin(p_admin_pin) then raise exception 'PIN Admin salah'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('action',action,'amount',amount,'balance_before',balance_before,'balance_after',balance_after,'note',note,'created_at',created_at) order by created_at desc),'[]'::jsonb)
 into v_result from public.driver_wallet_transactions where driver_id=p_driver_id;
 return v_result;
end; $$;

grant execute on function public.admin_list_driver_applications(text) to anon,authenticated;
grant execute on function public.admin_review_driver_application(text,uuid,text,text,numeric) to anon,authenticated;
grant execute on function public.admin_adjust_driver_balance(text,uuid,numeric,text,text) to anon,authenticated;
grant execute on function public.admin_driver_wallet_history(text,uuid) to anon,authenticated;
commit;
