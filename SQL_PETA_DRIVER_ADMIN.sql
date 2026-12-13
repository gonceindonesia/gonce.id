-- FIX: Hapus driver_login lama yang bikin ambigu
drop function if exists public.driver_login(text, text);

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

revoke all on function public.driver_login(text, text, text) from public;
grant execute on function public.driver_login(text, text, text) to anon, authenticated;
