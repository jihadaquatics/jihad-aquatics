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

-- JIHAD AQUATICS additive upgrade
-- Run on the existing project AFTER backing up the database.
-- This migration does not drop existing product/order/customer tables or data.

create extension if not exists pgcrypto;

-- Product media and independent fish gender inventory.
alter table public.products
  add column if not exists thumbnail_url text,
  add column if not exists product_videos jsonb not null default '[]'::jsonb;

alter table public.orders
  add column if not exists division text,
  add column if not exists cancellation_review_status text not null default 'none',
  add column if not exists cancellation_review_note text,
  add column if not exists stock_restored_at timestamptz,
  add column if not exists delivery_fish_count integer not null default 0;

alter table public.order_items
  add column if not exists fish_gender text;

alter table public.coupons
  add column if not exists starts_at timestamptz,
  add column if not exists replacement_code text,
  add column if not exists retired_at timestamptz,
  add column if not exists rule_snapshot jsonb;

create table if not exists public.delivery_settings (
  id integer primary key default 1 check (id = 1),
  inside_first_fish_1_2 numeric(10,2) not null default 70 check (inside_first_fish_1_2 >= 0),
  outside_first_fish_1_2 numeric(10,2) not null default 120 check (outside_first_fish_1_2 >= 0),
  inside_each_extra_fish numeric(10,2) not null default 7.5 check (inside_each_extra_fish >= 0),
  outside_each_extra_fish numeric(10,2) not null default 10 check (outside_each_extra_fish >= 0),
  updated_at timestamptz not null default now()
);
insert into public.delivery_settings(id) values (1) on conflict (id) do nothing;

create table if not exists public.coupon_redemptions (
  id uuid primary key default gen_random_uuid(),
  coupon_id uuid,
  old_code text not null,
  new_code text not null,
  order_id uuid not null references public.orders(id) on delete restrict,
  discount_amount numeric(12,2) not null default 0 check (discount_amount >= 0),
  redeemed_at timestamptz not null default now(),
  redeemed_by_phone text
);
create index if not exists coupon_redemptions_order_idx on public.coupon_redemptions(order_id);
create index if not exists coupon_redemptions_code_idx on public.coupon_redemptions(old_code, redeemed_at desc);

-- Single source of truth for delivery calculation.
create or replace function public.calculate_fish_delivery(p_fish_count integer, p_district text)
returns numeric
language plpgsql
stable
security definer
set search_path = public
as $$
declare s public.delivery_settings%rowtype; v_inside boolean;
begin
  if coalesce(p_fish_count,0) <= 0 then return 0; end if;
  select * into s from public.delivery_settings where id=1;
  v_inside := lower(trim(coalesce(p_district,''))) = 'dhaka';
  if v_inside then
    return s.inside_first_fish_1_2 + greatest(0,p_fish_count-2)*s.inside_each_extra_fish;
  end if;
  return s.outside_first_fish_1_2 + greatest(0,p_fish_count-2)*s.outside_each_extra_fish;
end;
$$;

-- Public checkout is invoked only by the create-order Edge Function using service_role.
-- Variant stock is locked and deducted in the same transaction as the order and payment record.
-- Public customer order lookup by order number + phone.
create or replace function public.get_customer_order(p_order_number text,p_phone text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_order public.orders%rowtype; v_phone text:=regexp_replace(coalesce(p_phone,''),'[[:space:]-]','','g');
begin
 select * into v_order from public.orders where order_number=upper(trim(p_order_number)) and customer_phone=v_phone;
 if not found then raise exception 'ORDER_NOT_FOUND'; end if;
 return jsonb_build_object('success',true,'order',to_jsonb(v_order)||jsonb_build_object(
   'items',(select coalesce(jsonb_agg(to_jsonb(i) order by i.created_at),'[]'::jsonb) from public.order_items i where i.order_id=v_order.id),
   'history',(select coalesce(jsonb_agg(to_jsonb(h) order by h.created_at),'[]'::jsonb) from public.order_status_history h where h.order_id=v_order.id),
   'can_cancel',(v_order.created_at+interval '4 hours'>now() and v_order.order_status not in ('delivered','cancelled','returned','refunded'))));
end; $$;

create or replace function public.request_order_cancellation(p_order_number text,p_phone text,p_note text default null)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_order public.orders%rowtype; v_phone text:=regexp_replace(coalesce(p_phone,''),'[[:space:]-]','','g');
begin
 select * into v_order from public.orders where order_number=upper(trim(p_order_number)) and customer_phone=v_phone for update;
 if not found then raise exception 'ORDER_NOT_FOUND'; end if;
 if v_order.created_at+interval '4 hours'<now() or v_order.order_status in ('delivered','cancelled','returned','refunded') then raise exception 'CANCELLATION_WINDOW_CLOSED'; end if;
 if v_order.cancellation_requested then return jsonb_build_object('success',true,'message','Cancellation request already submitted.'); end if;
 update public.orders set cancellation_requested=true,cancellation_note=left(coalesce(p_note,''),500),cancellation_review_status='pending',updated_at=now() where id=v_order.id;
 insert into public.order_status_history(order_id,old_status,new_status,note) values(v_order.id,v_order.order_status,v_order.order_status,'Customer requested cancellation within the 4-hour window.');
 return jsonb_build_object('success',true,'message','Cancellation request submitted for admin review.');
end; $$;

create or replace function public.review_order_cancellation(p_order_id uuid,p_approve boolean,p_note text default null)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_order public.orders%rowtype; v_item record;
begin
 if not public.is_staff() then raise exception 'NOT_AUTHORIZED'; end if;
 select * into v_order from public.orders where id=p_order_id for update;
 if not found then raise exception 'ORDER_NOT_FOUND'; end if;
 if not v_order.cancellation_requested then raise exception 'NO_CANCELLATION_REQUEST'; end if;
 if p_approve then
   if v_order.order_status='delivered' then raise exception 'DELIVERED_ORDER_CANNOT_BE_RESTORED'; end if;
   if v_order.stock_restored_at is null then
     for v_item in select * from public.order_items where order_id=v_order.id loop
       if v_item.variant_id is not null then
         update public.product_variants set stock_quantity=stock_quantity+v_item.quantity,updated_at=now() where id=v_item.variant_id;
       elsif v_item.product_id is not null then
         update public.products set stock_quantity=stock_quantity+v_item.quantity,updated_at=now() where id=v_item.product_id;
       end if;
     end loop;
   end if;
   update public.orders set order_status='cancelled',cancellation_requested=false,cancellation_review_status='approved',cancellation_review_note=left(coalesce(p_note,''),500),stock_restored_at=coalesce(stock_restored_at,now()),updated_at=now() where id=v_order.id;
   insert into public.order_status_history(order_id,old_status,new_status,changed_by,note) values(v_order.id,v_order.order_status,'cancelled',auth.uid(),coalesce(p_note,'Cancellation approved; stock restored once.'));
 else
   update public.orders set cancellation_requested=false,cancellation_review_status='rejected',cancellation_review_note=left(coalesce(p_note,''),500),updated_at=now() where id=v_order.id;
   insert into public.order_status_history(order_id,old_status,new_status,changed_by,note) values(v_order.id,v_order.order_status,v_order.order_status,auth.uid(),coalesce(p_note,'Cancellation request rejected.'));
 end if;
 return jsonb_build_object('success',true,'order_id',v_order.id,'approved',p_approve);
end; $$;

-- Staff-only coupon redemption history and delivery settings; public reads only active delivery rates.
alter table public.delivery_settings enable row level security;
alter table public.coupon_redemptions enable row level security;
drop policy if exists "Public read delivery settings" on public.delivery_settings;
create policy "Public read delivery settings" on public.delivery_settings for select to anon,authenticated using (true);
drop policy if exists "Staff manage delivery settings" on public.delivery_settings;
create policy "Staff manage delivery settings" on public.delivery_settings for all to authenticated using (public.is_staff()) with check (public.is_staff());
drop policy if exists "Staff read coupon redemption history" on public.coupon_redemptions;
create policy "Staff read coupon redemption history" on public.coupon_redemptions for select to authenticated using (public.is_staff());

grant execute on function public.calculate_fish_delivery(integer,text) to anon,authenticated,service_role;
grant execute on function public.get_customer_order(text,text) to anon,authenticated,service_role;
grant execute on function public.request_order_cancellation(text,text,text) to anon,authenticated,service_role;
grant execute on function public.review_order_cancellation(uuid,boolean,text) to authenticated,service_role;

-- Public product image bucket and dedicated product video bucket.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('product-images','product-images',true,5242880,array['image/jpeg','image/png','image/webp'])
on conflict(id) do update set public=true,file_size_limit=5242880,allowed_mime_types=array['image/jpeg','image/png','image/webp'];
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('product-media','product-media',true,52428800,array['video/mp4','video/webm','video/ogg'])
on conflict(id) do update set public=true,file_size_limit=52428800,allowed_mime_types=array['video/mp4','video/webm','video/ogg'];
drop policy if exists "Staff upload product media" on storage.objects;
create policy "Staff upload product media" on storage.objects for insert to authenticated with check (bucket_id='product-media' and public.is_staff());
drop policy if exists "Staff update product media" on storage.objects;
create policy "Staff update product media" on storage.objects for update to authenticated using (bucket_id='product-media' and public.is_staff()) with check (bucket_id='product-media' and public.is_staff());
drop policy if exists "Staff delete product media" on storage.objects;
create policy "Staff delete product media" on storage.objects for delete to authenticated using (bucket_id='product-media' and public.is_staff());

-- Existing storage bucket product-images: ensure staff can manage image uploads.
drop policy if exists "Staff upload product images" on storage.objects;
create policy "Staff upload product images" on storage.objects for insert to authenticated with check (bucket_id='product-images' and public.is_staff());
drop policy if exists "Staff update product images" on storage.objects;
create policy "Staff update product images" on storage.objects for update to authenticated using (bucket_id='product-images' and public.is_staff()) with check (bucket_id='product-images' and public.is_staff());
drop policy if exists "Staff delete product images" on storage.objects;
create policy "Staff delete product images" on storage.objects for delete to authenticated using (bucket_id='product-images' and public.is_staff());

-- Payment verification/rejection functions already used by the supplied admin dashboard
-- are intentionally not replaced by this migration. Keep the previously installed payment
-- verification migration if it is already present.

-- RPC contract used by the supplied customer tracking UI.
create or replace function public.get_customer_orders(p_order_number text default null,p_phone text default null)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_phone text:=regexp_replace(coalesce(p_phone,''),'[[:space:]-]','','g'); v_orders jsonb;
begin
  select coalesce(jsonb_agg(
    to_jsonb(o)||jsonb_build_object(
      'items',(select coalesce(jsonb_agg(to_jsonb(i) order by i.created_at),'[]'::jsonb) from public.order_items i where i.order_id=o.id),
      'history',(select coalesce(jsonb_agg(to_jsonb(h) order by h.created_at),'[]'::jsonb) from public.order_status_history h where h.order_id=o.id),
      'payment_method',(select ps.payment_method from public.payment_submissions ps where ps.order_id=o.id order by ps.created_at desc limit 1),
      'can_cancel',(o.created_at+interval '4 hours'>now() and o.order_status not in ('delivered','cancelled','returned','refunded'))
    ) order by o.created_at desc
  ),'[]'::jsonb) into v_orders
  from public.orders o
  where nullif(trim(coalesce(p_order_number,'')),'') is not null
    and nullif(v_phone,'') is not null
    and upper(o.order_number)=upper(trim(p_order_number))
    and o.customer_phone=v_phone;
  return jsonb_build_object('success',jsonb_array_length(v_orders)>0,'orders',v_orders);
end; $$;

create or replace function public.request_customer_order_cancellation(p_order_number text,p_phone text,p_note text default null)
returns jsonb language sql security definer set search_path=public as $$
  select public.request_order_cancellation(p_order_number,p_phone,p_note);
$$;

-- Manual payment verification/rejection used by the existing admin dashboard.
create or replace function public.verify_customer_order_payment(p_payment_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_payment public.payment_submissions%rowtype; v_order public.orders%rowtype;
begin
  if not public.is_staff() then raise exception 'NOT_AUTHORIZED'; end if;
  select * into v_payment from public.payment_submissions where id=p_payment_id for update;
  if not found then raise exception 'PAYMENT_NOT_FOUND'; end if;
  select * into v_order from public.orders where id=v_payment.order_id for update;
  if v_payment.verification_status<>'pending' then raise exception 'PAYMENT_ALREADY_REVIEWED'; end if;
  update public.payment_submissions set verification_status='verified',verified_by=auth.uid(),verified_at=now() where id=p_payment_id;
  update public.orders set payment_status='verified',order_status=case when order_status='pending' then 'confirmed' else order_status end,updated_at=now() where id=v_order.id;
  insert into public.order_status_history(order_id,old_status,new_status,changed_by,note)
  values(v_order.id,v_order.order_status,case when v_order.order_status='pending' then 'confirmed' else v_order.order_status end,auth.uid(),'Advance payment manually verified.');
  return jsonb_build_object('success',true,'order_id',v_order.id);
end; $$;

create or replace function public.reject_customer_order_payment(p_payment_id uuid,p_note text default null)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_payment public.payment_submissions%rowtype; v_order public.orders%rowtype; v_item record;
begin
  if not public.is_staff() then raise exception 'NOT_AUTHORIZED'; end if;
  select * into v_payment from public.payment_submissions where id=p_payment_id for update;
  if not found then raise exception 'PAYMENT_NOT_FOUND'; end if;
  select * into v_order from public.orders where id=v_payment.order_id for update;
  if v_payment.verification_status<>'pending' then raise exception 'PAYMENT_ALREADY_REVIEWED'; end if;
  update public.payment_submissions set verification_status='rejected',verified_by=auth.uid(),verified_at=now(),admin_note=left(coalesce(p_note,''),500) where id=p_payment_id;
  if v_order.stock_restored_at is null then
    for v_item in select * from public.order_items where order_id=v_order.id loop
      if v_item.variant_id is not null then update public.product_variants set stock_quantity=stock_quantity+v_item.quantity,updated_at=now() where id=v_item.variant_id;
      elsif v_item.product_id is not null then update public.products set stock_quantity=stock_quantity+v_item.quantity,updated_at=now() where id=v_item.product_id; end if;
    end loop;
  end if;
  update public.orders set payment_status='rejected',order_status='cancelled',stock_restored_at=coalesce(stock_restored_at,now()),updated_at=now() where id=v_order.id;
  insert into public.order_status_history(order_id,old_status,new_status,changed_by,note)
  values(v_order.id,v_order.order_status,'cancelled',auth.uid(),coalesce(p_note,'Advance payment rejected; order cancelled and stock restored once.'));
  return jsonb_build_object('success',true,'order_id',v_order.id);
end; $$;

grant execute on function public.get_customer_orders(text,text) to anon,authenticated,service_role;
grant execute on function public.request_customer_order_cancellation(text,text,text) to anon,authenticated,service_role;
grant execute on function public.verify_customer_order_payment(uuid) to authenticated,service_role;
grant execute on function public.reject_customer_order_payment(uuid,text) to authenticated,service_role;

-- Non-consuming coupon preview. The coupon row is only consumed/rotated by create_customer_order.
create or replace function public.validate_coupon_code(p_code text,p_subtotal numeric,p_fish_count integer,p_district text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_coupon public.coupons%rowtype; v_delivery numeric(12,2); v_discount numeric(12,2):=0;
begin
  select * into v_coupon from public.coupons where upper(code)=upper(trim(coalesce(p_code,''))) and is_active=true and retired_at is null;
  if not found then return jsonb_build_object('success',false,'error','Invalid coupon code.'); end if;
  if v_coupon.starts_at is not null and v_coupon.starts_at>now() then return jsonb_build_object('success',false,'error','Coupon is not active yet.'); end if;
  if v_coupon.expires_at is not null and v_coupon.expires_at<now() then return jsonb_build_object('success',false,'error','Coupon has expired.'); end if;
  if v_coupon.usage_limit is not null and v_coupon.used_count>=v_coupon.usage_limit then return jsonb_build_object('success',false,'error','Coupon usage limit reached.'); end if;
  if coalesce(p_subtotal,0)<v_coupon.minimum_order then return jsonb_build_object('success',false,'error','Minimum order amount not met.'); end if;
  v_delivery:=public.calculate_fish_delivery(coalesce(p_fish_count,0),p_district);
  if v_coupon.discount_type='percentage' then v_discount:=coalesce(p_subtotal,0)*v_coupon.discount_value/100;
  elsif v_coupon.discount_type='fixed' then v_discount:=v_coupon.discount_value;
  elsif v_coupon.discount_type='free_delivery' then v_discount:=v_delivery;
  end if;
  if v_coupon.maximum_discount is not null then v_discount:=least(v_discount,v_coupon.maximum_discount); end if;
  v_discount:=least(greatest(v_discount,0),greatest(coalesce(p_subtotal,0),0));
  return jsonb_build_object('success',true,'code',v_coupon.code,'discount_type',v_coupon.discount_type,'discount_amount',v_discount,'delivery_charge',v_delivery);
end; $$;
grant execute on function public.validate_coupon_code(text,numeric,integer,text) to anon,authenticated,service_role;

-- Only payment methods explicitly enabled by staff may be used at checkout.
create or replace function public.create_customer_order(
  p_customer jsonb,
  p_payment jsonb,
  p_items jsonb,
  p_coupon_code text default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_phone text := regexp_replace(coalesce(p_customer->>'phone',''), '[[:space:]-]', '', 'g');
  v_name text := btrim(coalesce(p_customer->>'full_name',''));
  v_district text := btrim(coalesce(p_customer->>'district',''));
  v_thana text := btrim(coalesce(p_customer->>'thana',''));
  v_address text := btrim(coalesce(p_customer->>'address',''));
  v_method text := lower(btrim(coalesce(p_payment->>'method','')));
  v_tx text := btrim(coalesce(p_payment->>'transaction_id',''));
  v_sender text := regexp_replace(coalesce(p_payment->>'sender_number',''), '[[:space:]-]', '', 'g');
  v_customer_id uuid;
  v_order_id uuid := gen_random_uuid();
  v_order_number text;
  v_subtotal numeric(12,2) := 0;
  v_discount numeric(12,2) := 0;
  v_delivery numeric(12,2) := 0;
  v_total numeric(12,2) := 0;
  v_advance numeric(12,2) := 0;
  v_due numeric(12,2) := 0;
  v_fish_count integer := 0;
  v_coupon public.coupons%rowtype;
  v_coupon_found boolean := false;
  v_new_code text;
  v_item jsonb;
  v_product public.products%rowtype;
  v_variant public.product_variants%rowtype;
  v_product_id uuid;
  v_variant_id uuid;
  v_qty integer;
  v_price numeric(12,2);
  v_product_name text;
  v_product_code text;
  v_option_name text;
  v_option_value text;
  v_gender text;
  v_payment_id uuid;
begin
  if p_customer is null or jsonb_typeof(p_customer)<>'object' or p_payment is null or jsonb_typeof(p_payment)<>'object' then raise exception 'INVALID_ORDER: customer/payment data'; end if;
  if length(v_name)<2 or length(v_name)>120 then raise exception 'INVALID_ORDER: customer name'; end if;
  if v_phone !~ '^01[3-9][0-9]{8}$' then raise exception 'INVALID_ORDER: customer phone'; end if;
  if v_district='' or v_thana='' or length(v_address)<5 then raise exception 'INVALID_ORDER: delivery address'; end if;
  if v_method not in ('bkash','nagad') then raise exception 'INVALID_ORDER: payment method'; end if;
  if not exists(select 1 from public.payment_methods pm where lower(pm.method_name)=v_method and pm.is_enabled=true) then raise exception 'PAYMENT_METHOD_UNAVAILABLE'; end if;
  if length(v_tx)<4 or length(v_tx)>100 or v_sender !~ '^01[3-9][0-9]{8}$' then raise exception 'INVALID_ORDER: payment details'; end if;
  perform pg_advisory_xact_lock(hashtext(lower(v_tx))::bigint);
  if p_items is null or jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)<1 or jsonb_array_length(p_items)>50 then raise exception 'INVALID_ORDER: items'; end if;
  if exists(select 1 from public.payment_submissions where lower(transaction_id)=lower(v_tx)) then raise exception 'DUPLICATE_TRANSACTION'; end if;

  insert into public.customers(full_name,phone,address,district,thana)
  values(v_name,v_phone,v_address,v_district,v_thana)
  on conflict(phone) do update set full_name=excluded.full_name,address=excluded.address,district=excluded.district,thana=excluded.thana,updated_at=now()
  returning id into v_customer_id;

  -- Create the parent order first so order_items foreign keys are valid; this row is
  -- still inside the same transaction and will roll back if any later validation fails.
  v_order_number:='JA-'||to_char(now(),'YYMMDD')||'-'||upper(substr(encode(gen_random_bytes(6),'hex'),1,8));
  insert into public.orders(id,order_number,customer_id,customer_name,customer_phone,shipping_address,district,thana,subtotal,discount_amount,delivery_charge,total_amount,advance_amount,due_amount,payment_status,order_status,delivery_fish_count)
  values(v_order_id,v_order_number,v_customer_id,v_name,v_phone,v_address,v_district,v_thana,0,0,0,0,0,0,'pending','pending',0);

  for v_item in select value from jsonb_array_elements(p_items) loop
    v_product_id := nullif(v_item->>'product_id','')::uuid;
    v_variant_id := nullif(v_item->>'variant_id','')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    if v_qty is null or v_qty<1 or v_qty>50 then raise exception 'INVALID_ORDER: quantity'; end if;
    select * into v_product from public.products where id=v_product_id and is_active=true and is_available=true for update;
    if not found then raise exception 'PRODUCT_UNAVAILABLE'; end if;
    v_product_name:=v_product.name; v_product_code:=v_product.product_code;
    if v_variant_id is null and exists(select 1 from public.product_variants pv where pv.product_id=v_product_id and pv.is_active=true) then raise exception 'INVALID_VARIANT'; end if;
    if v_variant_id is not null then
      select * into v_variant from public.product_variants where id=v_variant_id and product_id=v_product_id and is_active=true for update;
      if not found then raise exception 'INVALID_VARIANT'; end if;
      if v_variant.stock_quantity<v_qty then raise exception 'OUT_OF_STOCK'; end if;
      v_price:=coalesce(v_variant.sale_price,v_variant.price);
      v_option_name:=v_variant.option_name; v_option_value:=v_variant.option_value; v_gender:=v_variant.fish_gender;
      update public.product_variants set stock_quantity=stock_quantity-v_qty,updated_at=now() where id=v_variant_id and stock_quantity>=v_qty;
      if not found then raise exception 'OUT_OF_STOCK'; end if;
      if v_product.product_type='fish' or v_product.is_live_fish then v_fish_count:=v_fish_count+v_qty; end if;
    else
      if v_product.stock_quantity<v_qty then raise exception 'OUT_OF_STOCK'; end if;
      v_price:=coalesce(v_product.sale_price,v_product.price);
      v_option_name:=null;v_option_value:=null;v_gender:=null;
      update public.products set stock_quantity=stock_quantity-v_qty,updated_at=now() where id=v_product_id and stock_quantity>=v_qty;
      if not found then raise exception 'OUT_OF_STOCK'; end if;
      if v_product.product_type='fish' or v_product.is_live_fish then v_fish_count:=v_fish_count+v_qty; end if;
    end if;
    v_subtotal:=v_subtotal+(v_price*v_qty);
    insert into public.order_items(order_id,product_id,variant_id,product_name,product_code,option_name,option_value,unit_price,quantity,line_total,fish_gender)
    values(v_order_id,v_product_id,v_variant_id,v_product_name,v_product_code,v_option_name,v_option_value,v_price,v_qty,v_price*v_qty,v_gender);
  end loop;

  v_delivery:=public.calculate_fish_delivery(v_fish_count,v_district);
  if nullif(btrim(coalesce(p_coupon_code,'')),'') is not null then
    select * into v_coupon from public.coupons where upper(code)=upper(btrim(p_coupon_code)) and is_active=true and retired_at is null for update;
    if not found then raise exception 'INVALID_COUPON'; end if;
    v_coupon_found:=true;
    if v_coupon.starts_at is not null and v_coupon.starts_at>now() then raise exception 'COUPON_NOT_STARTED'; end if;
    if v_coupon.expires_at is not null and v_coupon.expires_at<now() then raise exception 'COUPON_EXPIRED'; end if;
    if v_coupon.usage_limit is not null and v_coupon.used_count>=v_coupon.usage_limit then raise exception 'COUPON_LIMIT_REACHED'; end if;
    if v_subtotal<v_coupon.minimum_order then raise exception 'COUPON_MINIMUM_NOT_MET'; end if;
    if v_coupon.discount_type='percentage' then v_discount:=v_subtotal*v_coupon.discount_value/100;
    elsif v_coupon.discount_type='fixed' then v_discount:=v_coupon.discount_value;
    elsif v_coupon.discount_type='free_delivery' then v_discount:=v_delivery;
    end if;
    if v_coupon.maximum_discount is not null then v_discount:=least(v_discount,v_coupon.maximum_discount); end if;
    v_discount:=least(greatest(v_discount,0),v_subtotal);
  end if;

  v_total:=greatest(0,v_subtotal-v_discount+v_delivery);
  v_advance:=ceil(v_total*0.60); v_due:=v_total-v_advance;
  update public.orders set subtotal=v_subtotal,discount_amount=v_discount,delivery_charge=v_delivery,total_amount=v_total,advance_amount=v_advance,due_amount=v_due,payment_status='submitted',order_status='pending',coupon_code=case when v_coupon_found then v_coupon.code else null end,delivery_fish_count=v_fish_count,updated_at=now() where id=v_order_id;
  insert into public.payment_submissions(order_id,payment_method,transaction_id,sender_number,submitted_amount,verification_status)
  values(v_order_id,v_method,v_tx,v_sender,v_advance,'pending') returning id into v_payment_id;
  insert into public.order_status_history(order_id,old_status,new_status,note) values(v_order_id,null,'pending','Order placed; advance payment submitted for manual verification.');

  if v_coupon_found then
    v_new_code:='JA'||upper(substr(encode(gen_random_bytes(8),'hex'),1,10));
    while exists(select 1 from public.coupons where upper(code)=upper(v_new_code)) loop v_new_code:='JA'||upper(substr(encode(gen_random_bytes(8),'hex'),1,10)); end loop;
    insert into public.coupon_redemptions(coupon_id,old_code,new_code,order_id,discount_amount,redeemed_by_phone) values(v_coupon.id,v_coupon.code,v_new_code,v_order_id,v_discount,v_phone);
    update public.coupons set code=v_new_code,used_count=0,replacement_code=v_new_code,rule_snapshot=jsonb_build_object('discount_type',v_coupon.discount_type,'discount_value',v_coupon.discount_value,'minimum_order',v_coupon.minimum_order,'maximum_discount',v_coupon.maximum_discount,'usage_limit',v_coupon.usage_limit,'starts_at',v_coupon.starts_at,'expires_at',v_coupon.expires_at,'is_active',v_coupon.is_active),updated_at=now() where id=v_coupon.id;
  end if;
  return jsonb_build_object('success',true,'order',jsonb_build_object('id',v_order_id,'order_number',v_order_number,'subtotal',v_subtotal,'discount_amount',v_discount,'delivery_charge',v_delivery,'total_amount',v_total,'advance_amount',v_advance,'due_amount',v_due,'payment_status','submitted','order_status','pending','created_at',now()),'payment_id',v_payment_id,'fish_count',v_fish_count);
end; $$;


grant execute on function public.create_customer_order(jsonb,jsonb,jsonb,text) to service_role;
