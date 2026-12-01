-- ============================================================
-- JIHAD AQUATICS - Supabase Database Schema
-- Fresh project setup. Run once in Supabase SQL Editor.
-- Includes the tables used by the current admin.html plus
-- product variants for Fish Single / Pair / Custom options.
-- ============================================================

create extension if not exists pgcrypto;

-- ---------- Common updated_at trigger ----------
create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

-- ---------- Staff profiles ----------
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text,
  full_name text,
  role text not null default 'customer'
    check (role in ('owner','admin','manager','staff','customer')),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create or replace function public.is_staff()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles p
    where p.id = auth.uid()
      and p.is_active = true
      and p.role in ('owner','admin','manager','staff')
  );
$$;

create or replace function public.is_owner()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles p
    where p.id = auth.uid()
      and p.is_active = true
      and p.role = 'owner'
  );
$$;

-- Create a customer profile automatically for new Auth users.
create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, email, full_name, role, is_active)
  values (
    new.id,
    new.email,
    coalesce(new.raw_user_meta_data->>'full_name', ''),
    'customer',
    true
  )
  on conflict (id) do update
    set email = excluded.email;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_profile on auth.users;
create trigger on_auth_user_created_profile
after insert on auth.users
for each row execute procedure public.handle_new_auth_user();

-- ---------- Categories ----------
create table if not exists public.categories (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  slug text not null unique,
  description text,
  sort_order integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- ---------- Products ----------
create table if not exists public.products (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  product_code text unique,
  category_id uuid references public.categories(id) on delete set null,
  product_type text not null default 'other'
    check (product_type in ('fish','accessory','food','plant','care','other')),
  price numeric(12,2) not null default 0 check (price >= 0),
  sale_price numeric(12,2) check (sale_price is null or sale_price >= 0),
  cost_price numeric(12,2) not null default 0 check (cost_price >= 0),
  stock_quantity integer not null default 0 check (stock_quantity >= 0),
  low_stock_limit integer not null default 5 check (low_stock_limit >= 0),
  fish_species text,
  fish_size text,
  fish_gender text,
  water_type text,
  temperature_min numeric(5,2),
  temperature_max numeric(5,2),
  description text,
  compatibility_info text,
  care_instructions text,
  is_live_fish boolean not null default false,
  is_featured boolean not null default false,
  is_active boolean not null default true,
  is_available boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint products_temperature_check
    check (temperature_min is null or temperature_max is null or temperature_min <= temperature_max)
);

-- Auto-generate JA product codes when not supplied.
create sequence if not exists public.ja_product_code_seq start 1;

create or replace function public.generate_ja_product_code()
returns text
language plpgsql
as $$
declare
  next_no bigint;
begin
  next_no := nextval('public.ja_product_code_seq');
  return 'JA-' || lpad(next_no::text, 5, '0');
end;
$$;

create or replace function public.assign_ja_product_code()
returns trigger
language plpgsql
as $$
begin
  if new.product_code is null or btrim(new.product_code) = '' then
    new.product_code := public.generate_ja_product_code();
  end if;
  return new;
end;
$$;

drop trigger if exists products_assign_code on public.products;
create trigger products_assign_code
before insert on public.products
for each row execute procedure public.assign_ja_product_code();

-- ---------- Product images ----------
create table if not exists public.product_images (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  image_url text not null,
  is_primary boolean not null default false,
  sort_order integer not null default 0,
  created_at timestamptz not null default now()
);

create index if not exists product_images_product_idx
  on public.product_images(product_id, sort_order);

-- ---------- Product variants / options ----------
-- For fish: Single, Pair, Custom pack, sex-specific stock, etc.
-- For accessories: size, weight, volume, or custom unit options.
create table if not exists public.product_variants (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  option_name text not null,
  option_value text not null,
  unit_label text,
  price numeric(12,2) not null default 0 check (price >= 0),
  sale_price numeric(12,2) check (sale_price is null or sale_price >= 0),
  cost_price numeric(12,2) not null default 0 check (cost_price >= 0),
  stock_quantity integer not null default 0 check (stock_quantity >= 0),
  fish_gender text,
  fish_size text,
  sort_order integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists product_variants_product_idx
  on public.product_variants(product_id, sort_order);

-- ---------- Customers ----------
create table if not exists public.customers (
  id uuid primary key default gen_random_uuid(),
  full_name text not null,
  phone text not null unique,
  email text,
  address text,
  district text,
  thana text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- ---------- Orders ----------
create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  order_number text not null unique,
  customer_id uuid references public.customers(id) on delete set null,
  customer_name text not null,
  customer_phone text not null,
  customer_email text,
  shipping_address text not null,
  district text,
  thana text,
  subtotal numeric(12,2) not null default 0 check (subtotal >= 0),
  discount_amount numeric(12,2) not null default 0 check (discount_amount >= 0),
  delivery_charge numeric(12,2) not null default 0 check (delivery_charge >= 0),
  total_amount numeric(12,2) not null default 0 check (total_amount >= 0),
  advance_amount numeric(12,2) not null default 0 check (advance_amount >= 0),
  due_amount numeric(12,2) not null default 0 check (due_amount >= 0),
  payment_status text not null default 'pending'
    check (payment_status in ('pending','submitted','verified','partially_paid','paid','rejected','refunded')),
  order_status text not null default 'pending'
    check (order_status in ('pending','confirmed','processing','shipped','out_for_delivery','delivered','cancelled','returned','refunded')),
  coupon_code text,
  customer_note text,
  cancellation_requested boolean not null default false,
  cancellation_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists orders_phone_idx on public.orders(customer_phone);
create index if not exists orders_created_idx on public.orders(created_at desc);

create table if not exists public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  variant_id uuid references public.product_variants(id) on delete set null,
  product_name text not null,
  product_code text,
  option_name text,
  option_value text,
  unit_price numeric(12,2) not null default 0 check (unit_price >= 0),
  quantity integer not null default 1 check (quantity > 0),
  line_total numeric(12,2) not null default 0 check (line_total >= 0),
  created_at timestamptz not null default now()
);

create table if not exists public.order_status_history (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  old_status text,
  new_status text not null,
  changed_by uuid references auth.users(id) on delete set null,
  note text,
  created_at timestamptz not null default now()
);

-- ---------- Payment submissions and settings ----------
create table if not exists public.payment_submissions (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  payment_method text not null,
  transaction_id text not null unique,
  sender_number text,
  submitted_amount numeric(12,2) not null check (submitted_amount > 0),
  screenshot_url text,
  verification_status text not null default 'pending'
    check (verification_status in ('pending','verified','rejected')),
  verified_by uuid references auth.users(id) on delete set null,
  verified_at timestamptz,
  admin_note text,
  created_at timestamptz not null default now()
);

create table if not exists public.payment_settings (
  id integer primary key default 1 check (id = 1),
  advance_percentage numeric(5,2) not null default 60 check (advance_percentage >= 0 and advance_percentage <= 100),
  due_percentage numeric(5,2) not null default 40 check (due_percentage >= 0 and due_percentage <= 100),
  payment_instructions text,
  updated_at timestamptz not null default now(),
  constraint payment_percent_total check (advance_percentage + due_percentage = 100)
);

insert into public.payment_settings (id, advance_percentage, due_percentage, payment_instructions)
values (1,60,40,'অর্ডার কনফার্মের জন্য ৬০% অগ্রিম Send Money করুন। বাকি ৪০% ডেলিভারির সময় পরিশোধ করবেন।')
on conflict (id) do nothing;

create table if not exists public.payment_methods (
  id uuid primary key default gen_random_uuid(),
  method_name text not null unique,
  account_number text,
  account_type text default 'Personal',
  is_enabled boolean not null default false,
  instructions text,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

insert into public.payment_methods (method_name, account_type, is_enabled, sort_order)
values ('bKash','Personal',false,1),('Rocket','Personal',false,2),('Nagad','Personal',false,3)
on conflict (method_name) do nothing;

-- ---------- Coupons ----------
create table if not exists public.coupons (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  discount_type text not null
    check (discount_type in ('percentage','fixed','free_delivery')),
  discount_value numeric(12,2) not null default 0 check (discount_value >= 0),
  minimum_order numeric(12,2) not null default 0 check (minimum_order >= 0),
  maximum_discount numeric(12,2) check (maximum_discount is null or maximum_discount >= 0),
  usage_limit integer check (usage_limit is null or usage_limit >= 0),
  used_count integer not null default 0 check (used_count >= 0),
  expires_at timestamptz,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- ---------- Delivery zones ----------
create table if not exists public.delivery_zones (
  id uuid primary key default gen_random_uuid(),
  zone_name text not null,
  zone_type text not null default 'outside_dhaka'
    check (zone_type in ('inside_dhaka','outside_dhaka','custom')),
  charge numeric(12,2) not null default 0 check (charge >= 0),
  live_fish_available boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- ---------- Website settings ----------
create table if not exists public.website_settings (
  id uuid primary key default gen_random_uuid(),
  setting_key text not null unique,
  setting_value text,
  is_public boolean not null default true,
  updated_at timestamptz not null default now()
);

insert into public.website_settings (setting_key, setting_value, is_public)
values
 ('store_name','JIHAD AQUATICS',true),
 ('store_email','',true),
 ('store_phone','',true),
 ('store_address','',true),
 ('live_fish_notice','লাইভ ফিশ ডেলিভারি অর্ডার কনফার্মের আগে আমাদের টিমের সঙ্গে যোগাযোগ করে নিশ্চিত করুন।',true)
on conflict (setting_key) do nothing;

-- ---------- Activity logs ----------
create table if not exists public.activity_logs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references auth.users(id) on delete set null,
  action text not null,
  entity_type text,
  entity_id text,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists activity_logs_created_idx
  on public.activity_logs(created_at desc);

-- ---------- Updated-at triggers ----------
do $$
declare
  t text;
begin
  foreach t in array array[
    'profiles','categories','products','product_variants','customers',
    'orders','payment_settings','payment_methods','coupons',
    'delivery_zones','website_settings'
  ]
  loop
    execute format('drop trigger if exists set_updated_at on public.%I', t);
    execute format(
      'create trigger set_updated_at before update on public.%I for each row execute function public.set_updated_at()',
      t
    );
  end loop;
end;
$$;

-- ---------- Row Level Security ----------
alter table public.profiles enable row level security;
alter table public.categories enable row level security;
alter table public.products enable row level security;
alter table public.product_images enable row level security;
alter table public.product_variants enable row level security;
alter table public.customers enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.order_status_history enable row level security;
alter table public.payment_submissions enable row level security;
alter table public.payment_settings enable row level security;
alter table public.payment_methods enable row level security;
alter table public.coupons enable row level security;
alter table public.delivery_zones enable row level security;
alter table public.website_settings enable row level security;
alter table public.activity_logs enable row level security;

-- Public can only read active storefront catalog data.
drop policy if exists "Public read active categories" on public.categories;
create policy "Public read active categories"
on public.categories for select to anon, authenticated
using (is_active = true or public.is_staff());

drop policy if exists "Public read active products" on public.products;
create policy "Public read active products"
on public.products for select to anon, authenticated
using ((is_active = true and is_available = true) or public.is_staff());

drop policy if exists "Public read product images" on public.product_images;
create policy "Public read product images"
on public.product_images for select to anon, authenticated
using (
  exists (
    select 1 from public.products p
    where p.id = product_images.product_id
      and p.is_active = true and p.is_available = true
  )
  or public.is_staff()
);

drop policy if exists "Public read active product variants" on public.product_variants;
create policy "Public read active product variants"
on public.product_variants for select to anon, authenticated
using (
  (is_active = true and exists (
    select 1 from public.products p
    where p.id = product_variants.product_id
      and p.is_active = true and p.is_available = true
  ))
  or public.is_staff()
);

-- Staff can manage operational data.
do $$
declare
  t text;
begin
  foreach t in array array[
    'categories','products','product_images','product_variants',
    'customers','orders','order_items','order_status_history',
    'payment_submissions','payment_settings','payment_methods',
    'coupons','delivery_zones','website_settings','activity_logs'
  ]
  loop
    execute format('drop policy if exists "Staff manage %I" on public.%I', t, t);
    execute format(
      'create policy "Staff manage %I" on public.%I for all to authenticated using (public.is_staff()) with check (public.is_staff())',
      t, t
    );
  end loop;
end;
$$;

-- Staff may read profiles; only owner can change roles/active status.
drop policy if exists "Users read own profile or staff read all" on public.profiles;
create policy "Users read own profile or staff read all"
on public.profiles for select to authenticated
using (id = auth.uid() or public.is_staff());

drop policy if exists "Owner manage profiles" on public.profiles;
create policy "Owner manage profiles"
on public.profiles for all to authenticated
using (public.is_owner())
with check (public.is_owner());

-- Public website settings: public rows are readable; staff can manage all.
drop policy if exists "Public read public website settings" on public.website_settings;
create policy "Public read public website settings"
on public.website_settings for select to anon, authenticated
using (is_public = true or public.is_staff());

-- Public may read payment instructions and enabled payment methods only.
drop policy if exists "Public read payment settings" on public.payment_settings;
create policy "Public read payment settings"
on public.payment_settings for select to anon, authenticated
using (true);

drop policy if exists "Public read enabled payment methods" on public.payment_methods;
create policy "Public read enabled payment methods"
on public.payment_methods for select to anon, authenticated
using (is_enabled = true or public.is_staff());

-- No anonymous write policies for orders/payments. Customer checkout,
-- order tracking and payment submission must be implemented through a
-- validated Edge Function/RPC, not direct unrestricted browser inserts.

-- ---------- Useful initial categories ----------
insert into public.categories (name, slug, description, sort_order)
values
 ('Live Fish','live-fish','Ornamental freshwater fish',1),
 ('Aquarium Accessories','aquarium-accessories','Filters, pumps, lights and equipment',2),
 ('Fish Food & Care','fish-food-care','Fish food and aquarium care products',3),
 ('Aquarium Plants','aquarium-plants','Aquatic plants and decorations',4)
on conflict (slug) do nothing;

-- ============================================================
-- IMPORTANT SETUP NOTES
-- 1) After creating the first Supabase Auth user, promote that
--    account to owner by running the separate SQL below, replacing
--    the UUID with the real auth.users id:
--
--    update public.profiles
--    set role = 'owner', is_active = true
--    where id = 'YOUR_AUTH_USER_UUID';
--
-- 2) Storage bucket: create a PUBLIC bucket named product-images.
--    Then add authenticated staff-only INSERT/UPDATE/DELETE policies
--    for storage.objects where bucket_id = 'product-images'.
-- 3) Keep service_role keys out of frontend code.
-- 4) Customer checkout, tracking, cancellation and payment submission
--    are not enabled by this schema alone; use a secure Edge Function.
-- ============================================================
