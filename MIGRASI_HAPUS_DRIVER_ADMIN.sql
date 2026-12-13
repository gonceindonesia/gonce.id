-- GONCE.ID - Fitur Hapus Driver dari Admin
-- Jalankan setelah SETUP_DRIVER_ADMIN.sql dan MIGRASI_DASHBOARD_DRIVER.sql.
-- Penghapusan hanya diizinkan jika Driver berstatus OFFLINE.
-- Data pesanan lama dipertahankan; driver_id pada pesanan dilepas.
begin;

create or replace function public.admin_list_driver_applications(p_admin_pin text)
returns jsonb
language plpgsql
security definer
set search_path=public,private,extensions,pg_temp
as $$
declare v_result jsonb;
begin
 if not public._gonce_check_driver_admin_pin(p_admin_pin) then
   raise exception 'PIN Admin salah';
 end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'id',a.id,
  'full_name',a.full_name,
  'phone',a.phone,
  'address',a.address,
  'vehicle_type',a.vehicle_type,
  'area',a.area,
  'vehicle_info',a.vehicle_info,
  'note',a.note,
  'status',a.status,
  'rejection_reason',a.rejection_reason,
  'driver_id',d.id,
  'driver_code',d.driver_code,
  'balance',d.balance,
  'is_online',coalesce(d.is_online,false)
 ) order by a.created_at desc),'[]'::jsonb)
 into v_result
 from public.driver_applications a
 left join public.drivers d on d.application_id=a.id;
 return v_result;
end;
$$;

create or replace function public.admin_delete_driver_application(
 p_admin_pin text,
 p_application_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path=public,private,extensions,pg_temp
as $$
declare
 a public.driver_applications%rowtype;
 d public.drivers%rowtype;
begin
 if not public._gonce_check_driver_admin_pin(p_admin_pin) then
   raise exception 'PIN Admin salah';
 end if;

 select * into a
 from public.driver_applications
 where id=p_application_id
 for update;

 if not found then
   raise exception 'Data pendaftaran Driver tidak ditemukan';
 end if;

 if a.driver_id is not null then
   select * into d
   from public.drivers
   where id=a.driver_id
   for update;

   if found then
     if coalesce(d.is_online,false) then
       raise exception 'Driver masih ONLINE. Minta Driver Offline terlebih dahulu';
     end if;

     -- Pertahankan pesanan lama, tetapi lepaskan relasi ke akun yang dihapus.
     update public.orders
       set driver_id=null
       where driver_id=d.id;

     -- Hapus riwayat saldo dan akun Driver.
     delete from public.driver_wallet_transactions
       where driver_id=d.id;
     delete from public.drivers
       where id=d.id;
   end if;
 end if;

 -- Hapus juga data pendaftaran agar tidak menumpuk di daftar Admin.
 delete from public.driver_applications
 where id=a.id;

 return jsonb_build_object(
   'success',true,
   'application_id',p_application_id,
   'deleted_driver_id',a.driver_id,
   'message','Data Driver dihapus; riwayat pesanan tetap dipertahankan'
 );
end;
$$;

revoke all on function public.admin_list_driver_applications(text) from public;
revoke all on function public.admin_delete_driver_application(text,uuid) from public;
grant execute on function public.admin_list_driver_applications(text) to anon,authenticated;
grant execute on function public.admin_delete_driver_application(text,uuid) to anon,authenticated;

notify pgrst, 'reload schema';
commit;
