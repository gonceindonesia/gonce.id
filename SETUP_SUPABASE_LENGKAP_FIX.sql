-- GONCE: SETUP DATABASE LENGKAP + RLS TABEL & STORAGE + GONFOOD
-- Memperbaiki error:
-- 1. new row violates row-level security policy for table "stores"
-- 2. new row violates row-level security policy for table "app_settings"
-- 3. Gagal unggah gambar / poster menu ke Supabase Storage
-- Jalankan SATU KALI di Supabase > SQL Editor > New query.

begin;

create extension if not exists pgcrypto;

-- A. TABEL DASAR
create table if not exists public.stores (
  id uuid primary key default gen_random_uuid(),
  name text not null default '',
  whatsapp text not null default '',
  address text not null default '',
  image_url text,
  food_banner_url text,
  food_poster_urls text[] not null default '{}'::text[],
  description text,
  store_type text not null default 'mitra',
  latitude double precision,
  longitude double precision,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.products (
  id uuid primary key default gen_random_uuid(),
  store_id uuid references public.stores(id) on delete cascade,
  name text not null default '',
  price numeric(14,2) not null default 0,
  stock integer not null default 0,
  image_url text,
  category text,
  is_featured boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.categories (
  id uuid primary key default gen_random_uuid(),
  name text not null default '',
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.app_settings (
  key text primary key,
  value text not null default '',
  updated_at timestamptz not null default now()
);

create table if not exists public.banners (
  slot integer primary key,
  image_url text not null,
  updated_at timestamptz not null default now()
);

create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  store_id uuid references public.stores(id),
  customer_name text not null default '',
  customer_address text,
  total numeric(14,2) not null default 0,
  delivery_fee numeric(14,2) not null default 0,
  status text not null default 'baru',
  order_note text,
  customer_latitude double precision,
  customer_longitude double precision,
  delivery_distance_km numeric(10,2),
  order_source text not null default 'catalog',
  created_at timestamptz not null default now()
);

create table if not exists public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid references public.orders(id) on delete cascade,
  product_id uuid references public.products(id),
  product_name text not null default '',
  quantity integer not null default 1,
  unit_price numeric(14,2) not null default 0,
  subtotal numeric(14,2) not null default 0
);

-- B. PASTIKAN SEMUA KOLOM TERSEDIA PADA DATABASE LAMA
alter table public.stores
  add column if not exists name text not null default '',
  add column if not exists whatsapp text not null default '',
  add column if not exists address text not null default '',
  add column if not exists image_url text,
  add column if not exists food_banner_url text,
  add column if not exists food_poster_urls text[] not null default '{}'::text[],
  add column if not exists description text,
  add column if not exists store_type text not null default 'mitra',
  add column if not exists latitude double precision,
  add column if not exists longitude double precision,
  add column if not exists is_active boolean not null default true,
  add column if not exists created_at timestamptz not null default now();

alter table public.products
  add column if not exists store_id uuid,
  add column if not exists name text not null default '',
  add column if not exists price numeric(14,2) not null default 0,
  add column if not exists stock integer not null default 0,
  add column if not exists image_url text,
  add column if not exists category text,
  add column if not exists is_featured boolean not null default false,
  add column if not exists is_active boolean not null default true,
  add column if not exists created_at timestamptz not null default now();

alter table public.categories
  add column if not exists name text not null default '',
  add column if not exists is_active boolean not null default true,
  add column if not exists created_at timestamptz not null default now();

alter table public.app_settings
  add column if not exists value text not null default '',
  add column if not exists updated_at timestamptz not null default now();

alter table public.banners
  add column if not exists image_url text,
  add column if not exists updated_at timestamptz not null default now();

alter table public.orders
  add column if not exists store_id uuid,
  add column if not exists customer_name text not null default '',
  add column if not exists customer_address text,
  add column if not exists total numeric(14,2) not null default 0,
  add column if not exists delivery_fee numeric(14,2) not null default 0,
  add column if not exists status text not null default 'baru',
  add column if not exists order_note text,
  add column if not exists customer_latitude double precision,
  add column if not exists customer_longitude double precision,
  add column if not exists delivery_distance_km numeric(10,2),
  add column if not exists order_source text not null default 'catalog',
  add column if not exists created_at timestamptz not null default now();

alter table public.order_items
  add column if not exists order_id uuid,
  add column if not exists product_id uuid,
  add column if not exists product_name text not null default '',
  add column if not exists quantity integer not null default 1,
  add column if not exists unit_price numeric(14,2) not null default 0,
  add column if not exists subtotal numeric(14,2) not null default 0;

-- C. AKTIFKAN RLS & PASANG POLICY UNTUK SEMUA TABEL (SELECT, INSERT, UPDATE, DELETE)
alter table public.stores enable row level security;
alter table public.app_settings enable row level security;
alter table public.products enable row level security;
alter table public.categories enable row level security;
alter table public.banners enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;

-- Pastikan role aplikasi dapat membaca toko dari halaman publik.
grant select on table public.stores to anon, authenticated;

drop policy if exists "stores_all_access" on public.stores;
create policy "stores_all_access" on public.stores
  for all to anon, authenticated
  using (true)
  with check (true);

drop policy if exists "app_settings_all_access" on public.app_settings;
create policy "app_settings_all_access" on public.app_settings
  for all to anon, authenticated
  using (true)
  with check (true);

drop policy if exists "products_all_access" on public.products;
create policy "products_all_access" on public.products
  for all to anon, authenticated
  using (true)
  with check (true);

drop policy if exists "categories_all_access" on public.categories;
create policy "categories_all_access" on public.categories
  for all to anon, authenticated
  using (true)
  with check (true);

drop policy if exists "banners_all_access" on public.banners;
create policy "banners_all_access" on public.banners
  for all to anon, authenticated
  using (true)
  with check (true);

drop policy if exists "orders_all_access" on public.orders;
create policy "orders_all_access" on public.orders
  for all to anon, authenticated
  using (true)
  with check (true);

drop policy if exists "order_items_all_access" on public.order_items;
create policy "order_items_all_access" on public.order_items
  for all to anon, authenticated
  using (true)
  with check (true);

-- D. INDEX PENCARIAN
create index if not exists idx_stores_type_active on public.stores(store_type, is_active);
create index if not exists idx_stores_active_created on public.stores(is_active, created_at desc);
create index if not exists idx_products_store_id on public.products(store_id);
create index if not exists idx_orders_created on public.orders(created_at desc);
create index if not exists idx_order_items_order_id on public.order_items(order_id);

-- E. STORAGE BUCKET POSTER & GAMBAR (JPEG, PNG, WEBP)
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'gonce-food-posters',
  'gonce-food-posters',
  true,
  15728640,
  array['image/jpeg','image/png','image/webp']
)
on conflict (id) do update set
  public = excluded.public,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Gonce food posters public access" on storage.objects;
create policy "Gonce food posters public access" on storage.objects
  for all to anon, authenticated
  using (bucket_id = 'gonce-food-posters')
  with check (bucket_id = 'gonce-food-posters');

-- F. RPC SIMPAN PESANAN GONFOOD BERBASIS POSTER
create or replace function public.create_food_poster_order(
  p_store_id uuid,
  p_customer_name text,
  p_customer_address text,
  p_customer_latitude double precision,
  p_customer_longitude double precision,
  p_order_note text,
  p_delivery_fee numeric,
  p_delivery_distance_km numeric
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_order_id uuid;
  v_fee numeric(14,2) := greatest(0, coalesce(p_delivery_fee, 0));
  v_distance numeric(10,2) := greatest(0, coalesce(p_delivery_distance_km, 0));
begin
  if p_store_id is null then raise exception 'Mitra Food wajib dipilih'; end if;
  if nullif(trim(coalesce(p_customer_name, '')), '') is null then raise exception 'Nama pemesan wajib diisi'; end if;
  if nullif(trim(coalesce(p_customer_address, '')), '') is null then raise exception 'Alamat pengantaran wajib diisi'; end if;
  if nullif(trim(coalesce(p_order_note, '')), '') is null then raise exception 'Catatan pesanan wajib diisi'; end if;
  if p_customer_latitude is null or p_customer_longitude is null
     or p_customer_latitude not between -90 and 90
     or p_customer_longitude not between -180 and 180 then
    raise exception 'Lokasi GPS pengantaran wajib valid';
  end if;
  if p_delivery_fee is null or p_delivery_fee < 0
     or p_delivery_distance_km is null or p_delivery_distance_km < 0 then
    raise exception 'Tarif atau jarak pengantaran tidak valid';
  end if;
  if not exists (
    select 1 from public.stores
    where id = p_store_id and is_active = true and store_type = 'food'
  ) then
    raise exception 'Mitra Food tidak ditemukan atau tidak aktif';
  end if;

  insert into public.orders
    (store_id, customer_name, customer_address, total, delivery_fee, status,
     order_note, customer_latitude, customer_longitude, delivery_distance_km, order_source)
  values
    (p_store_id, trim(p_customer_name), trim(p_customer_address), v_fee, v_fee,
     'menunggu_konfirmasi', trim(p_order_note), p_customer_latitude,
     p_customer_longitude, v_distance, 'food_poster')
  returning id into v_order_id;

  return jsonb_build_object(
    'success', true,
    'order_id', v_order_id,
    'delivery_fee', v_fee,
    'delivery_distance_km', v_distance,
    'status', 'menunggu_konfirmasi'
  );
end;
$function$;

revoke all on function public.create_food_poster_order(
  uuid, text, text, double precision, double precision, text, numeric, numeric
) from public;
grant execute on function public.create_food_poster_order(
  uuid, text, text, double precision, double precision, text, numeric, numeric
) to anon, authenticated;


-- D. NORMALISASI JENIS MITRA FOOD LAMA
-- Hanya label yang jelas merujuk ke Food yang dinormalisasi; toko katalog umum tidak diubah.
update public.stores
set store_type = 'food'
where lower(trim(coalesce(store_type,''))) in
  ('food','mitra food','gonfood','gon food','gonfood mitra','food mitra');


-- G. TABEL PROFIL PENGGUNA & ADMIN TERHUBUNG KE SUPABASE AUTH
create table if not exists public.user_profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null default '',
  full_name text not null default '',
  phone text not null default '',
  role text not null default 'user',
  created_at timestamptz not null default now()
);

alter table public.user_profiles enable row level security;

drop policy if exists "user_profiles_select_all" on public.user_profiles;
create policy "user_profiles_select_all" on public.user_profiles
  for select to anon, authenticated
  using (true);

drop policy if exists "user_profiles_manage_own" on public.user_profiles;
create policy "user_profiles_manage_own" on public.user_profiles
  for all to authenticated
  using (auth.uid() = id)
  with check (auth.uid() = id);

create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  insert into public.user_profiles (id, email, full_name, phone, role)
  values (
    new.id,
    coalesce(new.email, ''),
    coalesce(new.raw_user_meta_data->>'full_name', split_part(coalesce(new.email, 'Pengguna'), '@', 1)),
    coalesce(new.raw_user_meta_data->>'phone', ''),
    'user'
  )
  on conflict (id) do update set
    email = excluded.email;
  return new;
end;
$function$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_auth_user();



-- H. STORAGE KHUSUS BANNER UTAMA BERANDA GONCE
-- Gambar disimpan sebagai file publik, bukan Base64 besar di tabel database.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'gonce-home-banners',
  'gonce-home-banners',
  true,
  15728640,
  array['image/jpeg','image/png','image/webp']
)
on conflict (id) do update set
  public = excluded.public,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Gonce home banners public access" on storage.objects;
create policy "Gonce home banners public access" on storage.objects
  for all to anon, authenticated
  using (bucket_id = 'gonce-home-banners')
  with check (bucket_id = 'gonce-home-banners');

grant select, insert, update, delete on table public.app_settings to anon, authenticated;

commit;
