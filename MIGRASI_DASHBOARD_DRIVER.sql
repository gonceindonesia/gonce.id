-- GONCE.ID: migrasi Dashboard Driver + PIN Driver
-- Jalankan SETELAH SETUP_DRIVER_ADMIN.sql.
begin;
alter table public.drivers add column if not exists pin_hash text;

create or replace function public.admin_set_driver_pin(
 p_admin_pin text, p_driver_id uuid, p_driver_pin text
) returns jsonb
language plpgsql security definer
set search_path=public,private,extensions,pg_temp as $$
begin
 if not public._gonce_check_driver_admin_pin(p_admin_pin) then raise exception 'PIN Admin salah'; end if;
 if p_driver_pin is null or length(p_driver_pin)<6 or length(p_driver_pin)>12 or p_driver_pin !~ '^[0-9]+$' then
   raise exception 'PIN Driver harus 6 sampai 12 digit angka';
 end if;
 update public.drivers set pin_hash=crypt(p_driver_pin,gen_salt('bf'))
 where id=p_driver_id and is_active=true;
 if not found then raise exception 'Driver aktif tidak ditemukan'; end if;
 return jsonb_build_object('success',true);
end; $$;

create or replace function public.driver_login(p_driver_code text,p_driver_pin text)
returns jsonb language plpgsql security definer
set search_path=public,extensions,pg_temp as $$
declare d public.drivers%rowtype;
begin
 select * into d from public.drivers
 where upper(driver_code)=upper(trim(p_driver_code)) and is_active=true;
 if not found or d.pin_hash is null or p_driver_pin is null
    or d.pin_hash<>crypt(p_driver_pin,d.pin_hash) then
   raise exception 'ID Driver atau PIN salah, atau PIN belum dibuat Admin';
 end if;
 return jsonb_build_object(
  'driver_id',d.id,'driver_code',d.driver_code,'full_name',d.full_name,
  'phone',d.phone,'vehicle_type',d.vehicle_type,'area',d.area,'balance',d.balance
 );
end; $$;

create or replace function public.driver_wallet_history(p_driver_code text,p_driver_pin text)
returns jsonb language plpgsql security definer
set search_path=public,extensions,pg_temp as $$
declare d public.drivers%rowtype; v_result jsonb;
begin
 select * into d from public.drivers
 where upper(driver_code)=upper(trim(p_driver_code)) and is_active=true;
 if not found or d.pin_hash is null or p_driver_pin is null
    or d.pin_hash<>crypt(p_driver_pin,d.pin_hash) then
   raise exception 'Autentikasi Driver gagal';
 end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'action',action,'amount',amount,'balance_before',balance_before,
  'balance_after',balance_after,'note',note,'created_at',created_at
 ) order by created_at desc),'[]'::jsonb)
 into v_result from public.driver_wallet_transactions where driver_id=d.id;
 return v_result;
end; $$;

revoke all on function public.admin_set_driver_pin(text,uuid,text) from public;
revoke all on function public.driver_login(text,text) from public;
revoke all on function public.driver_wallet_history(text,text) from public;
grant execute on function public.admin_set_driver_pin(text,uuid,text) to anon,authenticated;
grant execute on function public.driver_login(text,text) to anon,authenticated;
grant execute on function public.driver_wallet_history(text,text) to anon,authenticated;
commit;


-- Tambahan GPS Live Driver, Status Online/Offline, & Order Online Radius 1 km
begin;
alter table public.drivers
  add column if not exists is_online boolean not null default false,
  add column if not exists latitude double precision,
  add column if not exists longitude double precision,
  add column if not exists location_updated_at timestamptz;

alter table public.orders
  add column if not exists driver_id uuid references public.drivers(id),
  add column if not exists driver_code text,
  add column if not exists driver_name text,
  add column if not exists driver_distance_km numeric(10,3);

create or replace function public.driver_sync_online_location(
  p_driver_code text,
  p_driver_pin text,
  p_is_online boolean,
  p_latitude double precision default null,
  p_longitude double precision default null
) returns jsonb
language plpgsql security definer
set search_path = public, extensions, pg_temp as $$
declare
  d public.drivers%rowtype;
begin
  select * into d from public.drivers
  where upper(driver_code) = upper(trim(p_driver_code)) and is_active = true;

  if not found or d.pin_hash is null or p_driver_pin is null
     or d.pin_hash <> crypt(p_driver_pin, d.pin_hash) then
    raise exception 'Autentikasi Driver gagal';
  end if;

  update public.drivers
  set is_online = coalesce(p_is_online, false),
      latitude = coalesce(p_latitude, latitude),
      longitude = coalesce(p_longitude, longitude),
      location_updated_at = now()
  where id = d.id;

  return jsonb_build_object(
    'success', true,
    'driver_id', d.id,
    'driver_code', d.driver_code,
    'is_online', coalesce(p_is_online, false),
    'latitude', coalesce(p_latitude, d.latitude),
    'longitude', coalesce(p_longitude, d.longitude)
  );
end;
$$;

grant execute on function public.driver_sync_online_location(text, text, boolean, double precision, double precision) to anon, authenticated;
commit;


-- RPC daftar lengkap seluruh Driver terdaftar untuk Peta Admin
begin;
alter table public.drivers
  add column if not exists is_online boolean not null default false,
  add column if not exists latitude double precision,
  add column if not exists longitude double precision,
  add column if not exists location_updated_at timestamptz;

create or replace function public.admin_list_registered_drivers_simple()
returns jsonb
language sql
security definer
set search_path = public, pg_temp
as $$
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'driver_id', id,
        'driver_code', driver_code,
        'full_name', full_name,
        'is_online', coalesce(is_online, false),
        'latitude', latitude,
        'longitude', longitude,
        'updated_at', location_updated_at
      )
      order by coalesce(is_online, false) desc, full_name asc
    ),
    '[]'::jsonb
  )
  from public.drivers
  where is_active = true;
$$;

grant execute on function public.admin_list_registered_drivers_simple() to anon, authenticated;
grant select, insert, update on table public.app_settings to anon, authenticated;
commit;
