-- GONCE.ID - PERBAIKAN FINAL STATUS ONLINE/OFFLINE DAN GPS DRIVER
-- Jalankan SATU KALI di Supabase > SQL Editor. Aman dijalankan ulang.
begin;

alter table public.drivers
  add column if not exists is_online boolean not null default false,
  add column if not exists latitude double precision,
  add column if not exists longitude double precision,
  add column if not exists location_updated_at timestamptz;

-- Driver menulis status dan GPS melalui RPC tervalidasi PIN.
-- SECURITY DEFINER diperlukan karena akses langsung ke tabel drivers ditutup oleh RLS.
create or replace function public.driver_sync_online_location(
  p_driver_code text,
  p_driver_pin text,
  p_is_online boolean,
  p_latitude double precision default null,
  p_longitude double precision default null
) returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  d public.drivers%rowtype;
  v_online boolean;
  v_lat double precision;
  v_lon double precision;
begin
  if p_driver_code is null or p_driver_pin is null then
    raise exception 'ID Driver dan PIN wajib diisi';
  end if;

  select * into d
  from public.drivers
  where upper(driver_code) = upper(trim(p_driver_code))
    and is_active = true
  limit 1;

  if not found or d.pin_hash is null or d.pin_hash <> crypt(p_driver_pin, d.pin_hash) then
    raise exception 'Autentikasi Driver gagal';
  end if;

  if p_latitude is not null and (p_latitude < -90 or p_latitude > 90) then
    raise exception 'Latitude tidak valid';
  end if;
  if p_longitude is not null and (p_longitude < -180 or p_longitude > 180) then
    raise exception 'Longitude tidak valid';
  end if;

  v_online := coalesce(p_is_online, false);
  -- Saat baru beralih Offline -> Online, jangan memakai titik GPS lama.
  -- Titik baru baru muncul setelah browser memperoleh koordinat terbaru.
  v_lat := case
    when p_latitude is not null then p_latitude
    when v_online and coalesce(d.is_online, false) then d.latitude
    when not v_online then d.latitude
    else null
  end;
  v_lon := case
    when p_longitude is not null then p_longitude
    when v_online and coalesce(d.is_online, false) then d.longitude
    when not v_online then d.longitude
    else null
  end;

  update public.drivers
  set is_online = v_online,
      latitude = v_lat,
      longitude = v_lon,
      location_updated_at = now()
  where id = d.id;

  return jsonb_build_object(
    'success', true, 'driver_id', d.id, 'driver_code', d.driver_code,
    'is_online', v_online, 'latitude', v_lat, 'longitude', v_lon,
    'updated_at', now()
  );
end;
$$;

-- Admin membaca SEMUA Driver aktif. Online dianggap aktif hanya bila GPS
-- diperbarui dalam 2 menit terakhir; browser/app yang tertutup tidak akan
-- terus terlihat Online selamanya.
create or replace function public.admin_list_registered_drivers_simple()
returns jsonb
language sql
security definer
set search_path = public, pg_temp
as $$
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'driver_id', d.id,
        'driver_code', d.driver_code,
        'full_name', d.full_name,
        'is_online', (
          coalesce(d.is_online, false)
          and d.location_updated_at is not null
          and d.location_updated_at >= now() - interval '2 minutes'
        ),
        'latitude', d.latitude,
        'longitude', d.longitude,
        'updated_at', d.location_updated_at
      )
      order by (
        coalesce(d.is_online, false)
        and d.location_updated_at is not null
        and d.location_updated_at >= now() - interval '2 minutes'
      ) desc, d.full_name asc
    ),
    '[]'::jsonb
  )
  from public.drivers d
  where d.is_active = true;
$$;

revoke all on function public.driver_sync_online_location(text,text,boolean,double precision,double precision) from public;
revoke all on function public.admin_list_registered_drivers_simple() from public;
grant execute on function public.driver_sync_online_location(text,text,boolean,double precision,double precision) to anon, authenticated;
grant execute on function public.admin_list_registered_drivers_simple() to anon, authenticated;

commit;



-- Pastikan driver_login mengembalikan status Online & koordinat terbaru
-- agar Dashboard Driver sinkron dengan database saat dibuka ulang.

-- Login Driver: nomor WhatsApp terdaftar ATAU kode GNC + PIN
create or replace function public.driver_login(
  p_driver_code text,
  p_driver_pin text,
  p_login_phone text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  d public.drivers%rowtype;
  v_online boolean;
  v_phone text;
  v_code text;
  v_digits text;
begin
  if p_driver_pin is null or length(trim(p_driver_pin)) = 0 then
    raise exception 'PIN Driver wajib diisi';
  end if;

  v_code := upper(trim(coalesce(p_driver_code, '')));
  v_phone := trim(coalesce(p_login_phone, p_driver_code, ''));
  -- normalisasi digit saja untuk pencocokan nomor
  v_digits := regexp_replace(v_phone, '[^0-9]', '', 'g');
  if v_digits like '0%' then
    v_digits := '62' || substr(v_digits, 2);
  elsif v_digits like '8%' and length(v_digits) >= 9 then
    v_digits := '62' || v_digits;
  end if;

  select * into d
  from public.drivers
  where is_active = true
    and (
      (v_code <> '' and upper(driver_code) = v_code)
      or (
        v_digits <> ''
        and length(v_digits) >= 10
        and (
          regexp_replace(phone, '[^0-9]', '', 'g') = v_digits
          or regexp_replace(phone, '[^0-9]', '', 'g') = ('0' || substr(v_digits, 3))
          or regexp_replace(phone, '[^0-9]', '', 'g') = substr(v_digits, 3)
        )
      )
    )
  limit 1;

  if not found or d.pin_hash is null
     or d.pin_hash <> crypt(p_driver_pin, d.pin_hash) then
    raise exception 'Nomor WhatsApp / ID Driver atau PIN salah, atau PIN belum dibuat Admin';
  end if;

  v_online := coalesce(d.is_online, false)
    and d.location_updated_at is not null
    and d.location_updated_at >= now() - interval '2 minutes';

  return jsonb_build_object(
    'driver_id', d.id,
    'driver_code', d.driver_code,
    'full_name', d.full_name,
    'phone', d.phone,
    'vehicle_type', d.vehicle_type,
    'area', d.area,
    'balance', d.balance,
    'is_online', v_online,
    'latitude', d.latitude,
    'longitude', d.longitude,
    'location_updated_at', d.location_updated_at
  );
end;
$$;

revoke all on function public.driver_login(text, text) from public;
revoke all on function public.driver_login(text, text, text) from public;
grant execute on function public.driver_login(text, text) to anon, authenticated;
grant execute on function public.driver_login(text, text, text) to anon, authenticated;

-- PENGECEKAN:
-- select public.admin_list_registered_drivers_simple();
-- Harus mengembalikan daftar Driver aktif, termasuk yang OFFLINE.


-- Ubah PIN Driver (driver harus tahu PIN lama)
create or replace function public.driver_change_pin(
  p_driver_code text,
  p_old_pin text,
  p_new_pin text
) returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  d public.drivers%rowtype;
begin
  if p_new_pin is null or p_new_pin !~ '^[0-9]{6,12}$' then
    raise exception 'PIN baru harus 6 sampai 12 digit angka';
  end if;
  if p_old_pin is null or p_new_pin = p_old_pin then
    raise exception 'PIN baru harus berbeda dari PIN lama';
  end if;

  select * into d from public.drivers
  where upper(driver_code) = upper(trim(p_driver_code)) and is_active = true
  limit 1;

  if not found or d.pin_hash is null
     or d.pin_hash <> crypt(p_old_pin, d.pin_hash) then
    raise exception 'PIN lama salah atau akun Driver tidak ditemukan';
  end if;

  update public.drivers
  set pin_hash = crypt(p_new_pin, gen_salt('bf'))
  where id = d.id;

  return jsonb_build_object('success', true, 'driver_code', d.driver_code);
end;
$$;

revoke all on function public.driver_change_pin(text, text, text) from public;
grant execute on function public.driver_change_pin(text, text, text) to anon, authenticated;

-- Ubah PIN Mitra Food (partner harus tahu PIN lama)
create or replace function public.food_partner_change_pin(
  p_phone text,
  p_old_pin text,
  p_new_pin text
) returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  a public.food_partner_applications%rowtype;
  v_digits text;
begin
  if p_new_pin is null or p_new_pin !~ '^[0-9]{6,12}$' then
    raise exception 'PIN baru harus 6 sampai 12 digit angka';
  end if;
  if p_old_pin is null or p_new_pin = p_old_pin then
    raise exception 'PIN baru harus berbeda dari PIN lama';
  end if;

  v_digits := regexp_replace(coalesce(p_phone, ''), '\D', '', 'g');

  select * into a from public.food_partner_applications x
  where x.status = 'approved'
    and regexp_replace(coalesce(x.phone, ''), '\D', '', 'g') = v_digits
  order by x.reviewed_at desc nulls last
  limit 1;

  if not found or a.partner_pin_hash is null
     or crypt(coalesce(p_old_pin, ''), a.partner_pin_hash) <> a.partner_pin_hash then
    raise exception 'PIN lama salah atau akun Mitra Food tidak ditemukan';
  end if;

  update public.food_partner_applications
  set partner_pin_hash = crypt(p_new_pin, gen_salt('bf'))
  where id = a.id;

  return jsonb_build_object('success', true, 'application_id', a.id, 'phone', a.phone);
end;
$$;

revoke all on function public.food_partner_change_pin(text, text, text) from public;
grant execute on function public.food_partner_change_pin(text, text, text) to anon, authenticated;

