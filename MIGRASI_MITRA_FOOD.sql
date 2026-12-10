-- GONCE.ID - Mitra Food bertahap + Dashboard Mitra + WhatsApp Admin
-- Jalankan SATU KALI di Supabase SQL Editor setelah SETUP_DRIVER_ADMIN.sql.
-- Pendaftaran awal hanya Nama + WhatsApp. Admin menyetujui dan membuat PIN.
-- Setelah login, Mitra melengkapi profil toko; toko baru aktif setelah data disimpan.
begin;
create extension if not exists pgcrypto with schema extensions;

create table if not exists public.food_partner_applications (
 id uuid primary key default gen_random_uuid(),
 applicant_name text not null default '',
 phone text not null,
 username text not null default '',
 owner_name text,
 store_name text,
 address text,
 area text not null default '',
 business_type text not null default '',
 description text not null default '',
 logo_url text,
 food_banner_url text,
 food_poster_urls text[] not null default '{}'::text[],
 latitude double precision,
 longitude double precision,
 status text not null default 'pending' check(status in ('pending','approved','rejected')),
 rejection_reason text not null default '',
 store_id uuid references public.stores(id) on delete set null,
 partner_pin_hash text,
 created_at timestamptz not null default now(),
 reviewed_at timestamptz
);

-- Kompatibilitas dengan tabel pendaftaran dari versi ZIP Mitra Food sebelumnya.
alter table public.food_partner_applications
 add column if not exists applicant_name text not null default '',
 add column if not exists partner_pin_hash text,
 add column if not exists username text not null default '',
 add column if not exists owner_name text,
 add column if not exists store_name text,
 add column if not exists phone text,
 add column if not exists address text,
 add column if not exists area text not null default '',
 add column if not exists business_type text not null default '',
 add column if not exists description text not null default '',
 add column if not exists logo_url text,
 add column if not exists food_banner_url text,
 add column if not exists food_poster_urls text[] not null default '{}'::text[],
 add column if not exists latitude double precision,
 add column if not exists longitude double precision,
 add column if not exists status text not null default 'pending',
 add column if not exists rejection_reason text not null default '',
 add column if not exists store_id uuid references public.stores(id) on delete set null,
 add column if not exists created_at timestamptz not null default now(),
 add column if not exists reviewed_at timestamptz;

-- Form pendaftaran lama berisi banyak field NOT NULL. Jadikan nullable agar
-- pendaftaran tahap pertama hanya perlu nama dan nomor WhatsApp.
alter table public.food_partner_applications alter column owner_name drop not null;
alter table public.food_partner_applications alter column store_name drop not null;
alter table public.food_partner_applications alter column address drop not null;
alter table public.food_partner_applications alter column phone set not null;

alter table public.stores
 add column if not exists owner_username text,
 add column if not exists owner_name text,
 add column if not exists business_type text,
 add column if not exists business_area text,
 add column if not exists food_banner_url text,
 add column if not exists food_poster_urls text[] not null default '{}'::text[],
 add column if not exists latitude double precision,
 add column if not exists longitude double precision,
 add column if not exists store_type text not null default 'mitra',
 add column if not exists is_active boolean not null default true;

create index if not exists food_partner_applications_status_idx on public.food_partner_applications(status,created_at desc);
create index if not exists food_partner_applications_phone_idx on public.food_partner_applications(phone);

alter table public.food_partner_applications enable row level security;
drop policy if exists food_partner_public_submit on public.food_partner_applications;
create policy food_partner_public_submit on public.food_partner_applications
 for insert to anon,authenticated with check(status='pending' and store_id is null and reviewed_at is null and partner_pin_hash is null);
revoke all on public.food_partner_applications from anon,authenticated;
grant insert on public.food_partner_applications to anon,authenticated;

-- Bucket gambar untuk logo/banner/poster. File hanya boleh ditambahkan di folder food-partners/.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('gonce-food-posters','gonce-food-posters',true,15728640,array['image/jpeg','image/png','image/webp'])
on conflict(id) do update set public=true,file_size_limit=15728640,allowed_mime_types=array['image/jpeg','image/png','image/webp'];
drop policy if exists gonce_food_partner_upload on storage.objects;
create policy gonce_food_partner_upload on storage.objects for insert to anon,authenticated
 with check(bucket_id='gonce-food-posters' and (storage.foldername(name))[1]='food-partners');

-- Nomor WhatsApp Admin sebagai tujuan tunggal pesanan Mitra Food.
create table if not exists public.gonce_food_order_settings(
 id integer primary key default 1 check(id=1),
 whatsapp text not null default '',
 updated_at timestamptz not null default now()
);
insert into public.gonce_food_order_settings(id,whatsapp) values(1,'') on conflict(id) do nothing;
alter table public.gonce_food_order_settings enable row level security;
revoke all on public.gonce_food_order_settings from anon,authenticated;

create or replace function public.gonce_get_food_order_whatsapp()
returns text language sql stable security definer set search_path=public,pg_temp as $$
 select coalesce((select whatsapp from public.gonce_food_order_settings where id=1),'');
$$;
revoke all on function public.gonce_get_food_order_whatsapp() from public;
grant execute on function public.gonce_get_food_order_whatsapp() to anon,authenticated;

create or replace function public.admin_set_food_order_whatsapp(p_admin_pin text,p_phone text)
returns text language plpgsql security definer set search_path=public,private,extensions,pg_temp as $$
begin
 if not public._gonce_check_driver_admin_pin(p_admin_pin) then raise exception 'PIN Admin salah'; end if;
 if length(regexp_replace(coalesce(p_phone,''),'\D','','g')) < 9 then raise exception 'Nomor WhatsApp tidak valid'; end if;
 insert into public.gonce_food_order_settings(id,whatsapp,updated_at) values(1,trim(p_phone),now())
 on conflict(id) do update set whatsapp=excluded.whatsapp,updated_at=now();
 return trim(p_phone);
end; $$;
revoke all on function public.admin_set_food_order_whatsapp(text,text) from public;
grant execute on function public.admin_set_food_order_whatsapp(text,text) to anon,authenticated;

create or replace function public.admin_list_food_partner_applications(p_admin_pin text)
returns jsonb language plpgsql security definer set search_path=public,private,extensions,pg_temp as $$
declare v_result jsonb;
begin
 if not public._gonce_check_driver_admin_pin(p_admin_pin) then raise exception 'PIN Admin salah'; end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'id',a.id,'applicant_name',coalesce(nullif(a.applicant_name,''),a.owner_name,''),
  'phone',a.phone,'status',a.status,'rejection_reason',a.rejection_reason,
  'store_id',a.store_id,'store_name',a.store_name,'created_at',a.created_at
 ) order by a.created_at desc),'[]'::jsonb) into v_result
 from public.food_partner_applications a;
 return v_result;
end; $$;

create or replace function public.admin_review_food_partner_application(
 p_admin_pin text,p_application_id uuid,p_decision text,p_rejection_reason text default '',p_initial_pin text default ''
) returns jsonb language plpgsql security definer set search_path=public,private,extensions,pg_temp as $$
declare a public.food_partner_applications%rowtype;
begin
 if not public._gonce_check_driver_admin_pin(p_admin_pin) then raise exception 'PIN Admin salah'; end if;
 if p_decision not in ('approved','rejected') then raise exception 'Keputusan tidak valid'; end if;
 select * into a from public.food_partner_applications where id=p_application_id for update;
 if not found then raise exception 'Pendaftaran tidak ditemukan'; end if;
 if a.status<>'pending' then raise exception 'Pendaftaran sudah diproses'; end if;
 if p_decision='approved' then
  if coalesce(p_initial_pin,'') !~ '^[0-9]{6,12}$' then raise exception 'PIN awal harus 6-12 angka'; end if;
  update public.food_partner_applications set status='approved',partner_pin_hash=crypt(p_initial_pin,gen_salt('bf')),
   reviewed_at=now(),rejection_reason='' where id=a.id;
 else
  update public.food_partner_applications set status='rejected',rejection_reason=left(coalesce(p_rejection_reason,''),300),reviewed_at=now() where id=a.id;
 end if;
 return jsonb_build_object('status',p_decision,'application_id',a.id);
end; $$;

create or replace function public.food_partner_login(p_phone text,p_pin text)
returns jsonb language plpgsql security definer set search_path=public,extensions,pg_temp as $$
declare a public.food_partner_applications%rowtype; s public.stores%rowtype;
begin
 select * into a from public.food_partner_applications x
 where regexp_replace(coalesce(x.phone,''),'\D','','g')=regexp_replace(coalesce(p_phone,''),'\D','','g')
 and x.status='approved' order by x.reviewed_at desc nulls last limit 1;
 if not found or a.partner_pin_hash is null or crypt(coalesce(p_pin,''),a.partner_pin_hash)<>a.partner_pin_hash then
  raise exception 'Nomor WhatsApp atau PIN salah, atau pendaftaran belum disetujui';
 end if;
 if a.store_id is not null then select * into s from public.stores where id=a.store_id; end if;
 return jsonb_build_object(
  'application_id',a.id,'applicant_name',a.applicant_name,'phone',a.phone,'store_id',a.store_id,
  'owner_name',coalesce(s.owner_name,a.owner_name,''),'store_name',coalesce(s.name,a.store_name,''),
  'address',coalesce(s.address,a.address,''),'business_type',coalesce(s.business_type,a.business_type,''),
  'business_area',coalesce(s.business_area,a.area,''),'description',coalesce(s.description,a.description,''),
  'latitude',s.latitude,'longitude',s.longitude,'image_url',s.image_url,
  'food_banner_url',s.food_banner_url,'food_poster_urls',coalesce(s.food_poster_urls,'{}'::text[])
 );
end; $$;

create or replace function public.food_partner_update_profile(
 p_phone text,p_pin text,p_owner_name text,p_store_name text,p_address text,
 p_business_type text,p_business_area text,p_description text,p_latitude double precision,p_longitude double precision,
 p_image_url text,p_food_banner_url text,p_food_poster_urls text[]
) returns jsonb language plpgsql security definer set search_path=public,extensions,pg_temp as $$
declare a public.food_partner_applications%rowtype; v_store_id uuid;
begin
 select * into a from public.food_partner_applications x
 where regexp_replace(coalesce(x.phone,''),'\D','','g')=regexp_replace(coalesce(p_phone,''),'\D','','g')
 and x.status='approved' order by x.reviewed_at desc nulls last limit 1 for update;
 if not found or a.partner_pin_hash is null or crypt(coalesce(p_pin,''),a.partner_pin_hash)<>a.partner_pin_hash then raise exception 'Sesi Mitra Food tidak valid'; end if;
 if nullif(trim(p_owner_name),'') is null or nullif(trim(p_store_name),'') is null or nullif(trim(p_address),'') is null then raise exception 'Nama pemilik, nama toko, dan alamat wajib diisi'; end if;
 if (p_latitude is null)<>(p_longitude is null) then raise exception 'Latitude dan longitude harus diisi berpasangan'; end if;
 if p_latitude is not null and (p_latitude not between -90 and 90 or p_longitude not between -180 and 180) then raise exception 'Koordinat tidak valid'; end if;
 if coalesce(array_length(p_food_poster_urls,1),0)>10 then raise exception 'Maksimal 10 poster'; end if;
 if a.store_id is null then
  insert into public.stores(name,whatsapp,address,image_url,food_banner_url,food_poster_urls,description,store_type,latitude,longitude,is_active,owner_username,owner_name,business_type,business_area)
  values(trim(p_store_name),a.phone,trim(p_address),p_image_url,p_food_banner_url,coalesce(p_food_poster_urls,'{}'::text[]),coalesce(p_description,''),'food',p_latitude,p_longitude,true,a.applicant_name,trim(p_owner_name),coalesce(p_business_type,''),coalesce(p_business_area,''))
  returning id into v_store_id;
  update public.food_partner_applications set store_id=v_store_id where id=a.id;
 else
  v_store_id:=a.store_id;
  update public.stores set name=trim(p_store_name),whatsapp=a.phone,address=trim(p_address),image_url=p_image_url,
   food_banner_url=p_food_banner_url,food_poster_urls=coalesce(p_food_poster_urls,'{}'::text[]),description=coalesce(p_description,''),
   store_type='food',latitude=p_latitude,longitude=p_longitude,is_active=true,owner_username=a.applicant_name,
   owner_name=trim(p_owner_name),business_type=coalesce(p_business_type,''),business_area=coalesce(p_business_area,'') where id=v_store_id;
 end if;
 update public.food_partner_applications set owner_name=trim(p_owner_name),store_name=trim(p_store_name),address=trim(p_address),
  business_type=coalesce(p_business_type,''),area=coalesce(p_business_area,''),description=coalesce(p_description,''),
  logo_url=p_image_url,food_banner_url=p_food_banner_url,food_poster_urls=coalesce(p_food_poster_urls,'{}'::text[]),latitude=p_latitude,longitude=p_longitude where id=a.id;
 return jsonb_build_object('application_id',a.id,'applicant_name',a.applicant_name,'phone',a.phone,'store_id',v_store_id,
  'owner_name',trim(p_owner_name),'store_name',trim(p_store_name),'address',trim(p_address),'business_type',coalesce(p_business_type,''),
  'business_area',coalesce(p_business_area,''),'description',coalesce(p_description,''),'latitude',p_latitude,'longitude',p_longitude,
  'image_url',p_image_url,'food_banner_url',p_food_banner_url,'food_poster_urls',coalesce(p_food_poster_urls,'{}'::text[]));
end; $$;

revoke all on function public.admin_list_food_partner_applications(text) from public;
revoke all on function public.admin_review_food_partner_application(text,uuid,text,text,text) from public;
revoke all on function public.food_partner_login(text,text) from public;
revoke all on function public.food_partner_update_profile(text,text,text,text,text,text,text,text,double precision,double precision,text,text,text[]) from public;
grant execute on function public.admin_list_food_partner_applications(text) to anon,authenticated;
grant execute on function public.admin_review_food_partner_application(text,uuid,text,text,text) to anon,authenticated;
grant execute on function public.food_partner_login(text,text) to anon,authenticated;
grant execute on function public.food_partner_update_profile(text,text,text,text,text,text,text,text,double precision,double precision,text,text,text[]) to anon,authenticated;
commit;
