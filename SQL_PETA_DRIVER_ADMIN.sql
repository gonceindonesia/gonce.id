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

-- PENGECEKAN:
-- select public.admin_list_registered_drivers_simple();
-- Harus mengembalikan daftar Driver aktif, termasuk yang OFFLINE.
