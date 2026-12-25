/*
# Rebuild Kassan store schema (tables, RLS, grants)

1. Plain-English explanation
- Recreates every table the storefront and admin dashboard use, since the
  original schema migration was lost. This part covers tables, indexes,
  row level security, and role grants. Functions are applied separately.

2. New Tables
- `categories`, `products`, `product_variants`, `product_images` — catalog
- `orders`, `order_items`, `payments` — checkout and payment records
- `customers`, `customer_addresses`, `admin_users` — people
- `settings`, `coupons`, `newsletter_subscribers`, `reviews`, `posts`, `pages` — store config and content

3. Security
- RLS enabled on every table with explicit grants:
  - public catalog/content readable by anon + authenticated
  - customers see only their own profile, addresses, orders
  - admin-only writes via admin_users membership
  - payments reachable only by service_role (edge functions)
*/

create table if not exists public.categories (
  id uuid primary key default gen_random_uuid(),
  slug text unique not null,
  name text not null,
  description text,
  image_url text,
  sort_order integer not null default 0
);

create table if not exists public.products (
  id uuid primary key default gen_random_uuid(),
  slug text unique not null,
  name text not null,
  tagline text,
  category_id uuid references public.categories(id) on delete set null,
  description text not null default '',
  sections jsonb not null default '{}'::jsonb,
  is_available boolean not null default true,
  is_featured boolean not null default false,
  sort_order integer not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.product_variants (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  label text not null,
  sku text,
  price numeric(10,2) not null,
  compare_at_price numeric(10,2),
  stock integer not null default 0,
  is_available boolean not null default true,
  sort_order integer not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.product_images (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  url text not null,
  alt text,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  unique (product_id, url)
);

create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  order_number text unique not null,
  user_id uuid references auth.users(id) on delete set null,
  email text not null,
  full_name text not null,
  phone text not null,
  line1 text not null,
  line2 text,
  city text not null,
  state text not null,
  pincode text not null,
  notes text,
  subtotal numeric(10,2) not null default 0,
  discount numeric(10,2) not null default 0,
  shipping numeric(10,2) not null default 0,
  total numeric(10,2) not null default 0,
  coupon_code text,
  payment_method text not null default 'cod' check (payment_method in ('online','cod','whatsapp')),
  payment_status text not null default 'pending' check (payment_status in ('pending','paid','failed','refunded')),
  status text not null default 'pending' check (status in ('pending','confirmed','packed','shipped','delivered','cancelled')),
  cod_amount numeric(10,2),
  razorpay_order_id text,
  razorpay_payment_id text,
  razorpay_signature text,
  tracking_number text,
  courier_name text,
  tracking_updates jsonb not null default '[]'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  product_name text not null,
  variant_label text not null,
  unit_price numeric(10,2) not null,
  quantity integer not null,
  line_total numeric(10,2) not null
);

create table if not exists public.payments (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  provider text not null default 'razorpay',
  method text not null default 'razorpay',
  amount numeric(10,2) not null,
  status text not null default 'created',
  provider_order_id text,
  provider_payment_id text,
  signature_verified boolean not null default false,
  raw jsonb,
  created_at timestamptz not null default now()
);

create table if not exists public.customers (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references auth.users(id) on delete cascade,
  email text not null default '',
  full_name text not null default '',
  phone text not null default '',
  created_at timestamptz not null default now()
);

create table if not exists public.customer_addresses (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers(id) on delete cascade,
  label text,
  full_name text not null default '',
  phone text not null default '',
  line1 text not null default '',
  line2 text,
  city text not null default '',
  state text not null default '',
  pincode text not null default '',
  is_default boolean not null default false
);

create table if not exists public.admin_users (
  user_id uuid primary key references auth.users(id) on delete cascade
);

create table if not exists public.settings (
  key text primary key,
  value jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

create table if not exists public.coupons (
  id uuid primary key default gen_random_uuid(),
  code text unique not null,
  type text not null check (type in ('percent','fixed')),
  value numeric(10,2) not null,
  min_order numeric(10,2) not null default 0,
  expires_at timestamptz,
  is_active boolean not null default true,
  times_used integer not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.newsletter_subscribers (
  id uuid primary key default gen_random_uuid(),
  email text unique not null,
  consent boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.reviews (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  user_id uuid references auth.users(id) on delete set null,
  author_name text not null default '',
  rating integer not null check (rating between 1 and 5),
  title text,
  body text not null default '',
  is_approved boolean not null default false,
  is_sample boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists public.posts (
  id uuid primary key default gen_random_uuid(),
  slug text unique not null,
  title text not null,
  excerpt text not null default '',
  body text not null default '',
  cover_image text not null default '',
  is_published boolean not null default false,
  published_at timestamptz not null default now()
);

create table if not exists public.pages (
  id uuid primary key default gen_random_uuid(),
  slug text unique not null,
  title text not null,
  body text not null default '',
  faqs jsonb
);

create index if not exists orders_user_id_idx on public.orders (user_id);
create index if not exists orders_email_idx on public.orders (lower(email));
create index if not exists order_items_order_id_idx on public.order_items (order_id);
create index if not exists product_variants_product_id_idx on public.product_variants (product_id);
create index if not exists product_images_product_id_idx on public.product_images (product_id);
create index if not exists reviews_product_id_idx on public.reviews (product_id);

alter table public.categories enable row level security;
alter table public.products enable row level security;
alter table public.product_variants enable row level security;
alter table public.product_images enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.payments enable row level security;
alter table public.customers enable row level security;
alter table public.customer_addresses enable row level security;
alter table public.admin_users enable row level security;
alter table public.settings enable row level security;
alter table public.coupons enable row level security;
alter table public.newsletter_subscribers enable row level security;
alter table public.reviews enable row level security;
alter table public.posts enable row level security;
alter table public.pages enable row level security;

grant select on public.categories, public.products, public.product_variants, public.product_images, public.pages, public.posts, public.reviews to anon, authenticated;
grant select (key, value, updated_at) on public.settings to anon, authenticated;
grant insert (email, consent) on public.newsletter_subscribers to anon, authenticated;
grant select, insert, update on public.customers to authenticated;
grant select, insert, delete on public.customer_addresses to authenticated;
grant select on public.orders, public.order_items to authenticated;
grant select (user_id) on public.admin_users to authenticated;
grant select, insert, update, delete on public.products, public.product_variants, public.product_images, public.categories, public.coupons, public.settings, public.orders, public.order_items, public.reviews, public.posts, public.pages, public.customers, public.customer_addresses, public.newsletter_subscribers to service_role;
grant select, insert, update on public.payments to service_role;

-- Public catalog reads
drop policy if exists "Catalog readable by everyone" on public.categories;
create policy "Catalog readable by everyone" on public.categories for select to anon, authenticated using (true);

drop policy if exists "Products readable by everyone" on public.products;
create policy "Products readable by everyone" on public.products for select to anon, authenticated using (true);

drop policy if exists "Variants readable by everyone" on public.product_variants;
create policy "Variants readable by everyone" on public.product_variants for select to anon, authenticated using (true);

drop policy if exists "Images readable by everyone" on public.product_images;
create policy "Images readable by everyone" on public.product_images for select to anon, authenticated using (true);

drop policy if exists "Pages readable by everyone" on public.pages;
create policy "Pages readable by everyone" on public.pages for select to anon, authenticated using (true);

drop policy if exists "Settings readable by everyone" on public.settings;
create policy "Settings readable by everyone" on public.settings for select to anon, authenticated using (true);

drop policy if exists "Published posts readable" on public.posts;
create policy "Published posts readable" on public.posts for select to anon, authenticated
using (is_published or exists (select 1 from public.admin_users where user_id = auth.uid()));

drop policy if exists "Approved reviews readable" on public.reviews;
create policy "Approved reviews readable" on public.reviews for select to anon, authenticated
using (is_approved or exists (select 1 from public.admin_users where user_id = auth.uid()));

-- Customers: own rows only
drop policy if exists "Customers read own" on public.customers;
create policy "Customers read own" on public.customers for select to authenticated using (auth.uid() = user_id);

drop policy if exists "Customers insert own" on public.customers;
create policy "Customers insert own" on public.customers for insert to authenticated with check (auth.uid() = user_id);

drop policy if exists "Customers update own" on public.customers;
create policy "Customers update own" on public.customers for update to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);

-- Addresses: scoped through the customer profile
drop policy if exists "Addresses read own" on public.customer_addresses;
create policy "Addresses read own" on public.customer_addresses for select to authenticated
using (exists (select 1 from public.customers c where c.id = customer_addresses.customer_id and c.user_id = auth.uid()));

drop policy if exists "Addresses insert own" on public.customer_addresses;
create policy "Addresses insert own" on public.customer_addresses for insert to authenticated
with check (exists (select 1 from public.customers c where c.id = customer_addresses.customer_id and c.user_id = auth.uid()));

drop policy if exists "Addresses delete own" on public.customer_addresses;
create policy "Addresses delete own" on public.customer_addresses for delete to authenticated
using (exists (select 1 from public.customers c where c.id = customer_addresses.customer_id and c.user_id = auth.uid()));

-- Orders: customers read their own, admins read/update everything
drop policy if exists "Orders read own" on public.orders;
create policy "Orders read own" on public.orders for select to authenticated using (auth.uid() = user_id);

drop policy if exists "Orders admin select" on public.orders;
create policy "Orders admin select" on public.orders for select to authenticated
using (exists (select 1 from public.admin_users where user_id = auth.uid()));

drop policy if exists "Orders admin update" on public.orders;
create policy "Orders admin update" on public.orders for update to authenticated
using (exists (select 1 from public.admin_users where user_id = auth.uid()))
with check (exists (select 1 from public.admin_users where user_id = auth.uid()));

drop policy if exists "Order items read own" on public.order_items;
create policy "Order items read own" on public.order_items for select to authenticated
using (exists (select 1 from public.orders o where o.id = order_items.order_id and o.user_id = auth.uid()));

drop policy if exists "Order items admin select" on public.order_items;
create policy "Order items admin select" on public.order_items for select to authenticated
using (exists (select 1 from public.admin_users where user_id = auth.uid()));

-- Admin-only tables
drop policy if exists "Coupons admin select" on public.coupons;
create policy "Coupons admin select" on public.coupons for select to authenticated
using (exists (select 1 from public.admin_users where user_id = auth.uid()));

drop policy if exists "Coupons admin insert" on public.coupons;
create policy "Coupons admin insert" on public.coupons for insert to authenticated
with check (exists (select 1 from public.admin_users where user_id = auth.uid()));

drop policy if exists "Coupons admin update" on public.coupons;
create policy "Coupons admin update" on public.coupons for update to authenticated
using (exists (select 1 from public.admin_users where user_id = auth.uid()))
with check (exists (select 1 from public.admin_users where user_id = auth.uid()));

drop policy if exists "Coupons admin delete" on public.coupons;
create policy "Coupons admin delete" on public.coupons for delete to authenticated
using (exists (select 1 from public.admin_users where user_id = auth.uid()));

drop policy if exists "Settings admin update" on public.settings;
create policy "Settings admin update" on public.settings for update to authenticated
using (exists (select 1 from public.admin_users where user_id = auth.uid()))
with check (exists (select 1 from public.admin_users where user_id = auth.uid()));

drop policy if exists "Admin users read own" on public.admin_users;
create policy "Admin users read own" on public.admin_users for select to authenticated using (auth.uid() = user_id);

-- Newsletter: anyone may subscribe
drop policy if exists "Newsletter insert" on public.newsletter_subscribers;
create policy "Newsletter insert" on public.newsletter_subscribers for insert to anon, authenticated with check (true);

-- Admin catalog management
drop policy if exists "Products admin insert" on public.products;
create policy "Products admin insert" on public.products for insert to authenticated
with check (exists (select 1 from public.admin_users where user_id = auth.uid()));

drop policy if exists "Products admin update" on public.products;
create policy "Products admin update" on public.products for update to authenticated
using (exists (select 1 from public.admin_users where user_id = auth.uid()))
with check (exists (select 1 from public.admin_users where user_id = auth.uid()));

drop policy if exists "Products admin delete" on public.products;
create policy "Products admin delete" on public.products for delete to authenticated
using (exists (select 1 from public.admin_users where user_id = auth.uid()));

drop policy if exists "Variants admin insert" on public.product_variants;
create policy "Variants admin insert" on public.product_variants for insert to authenticated
with check (exists (select 1 from public.admin_users where user_id = auth.uid()));

drop policy if exists "Variants admin update" on public.product_variants;
create policy "Variants admin update" on public.product_variants for update to authenticated
using (exists (select 1 from public.admin_users where user_id = auth.uid()))
with check (exists (select 1 from public.admin_users where user_id = auth.uid()));

drop policy if exists "Variants admin delete" on public.product_variants;
create policy "Variants admin delete" on public.product_variants for delete to authenticated
using (exists (select 1 from public.admin_users where user_id = auth.uid()));

drop policy if exists "Images admin insert" on public.product_images;
create policy "Images admin insert" on public.product_images for insert to authenticated
with check (exists (select 1 from public.admin_users where user_id = auth.uid()));

drop policy if exists "Images admin update" on public.product_images;
create policy "Images admin update" on public.product_images for update to authenticated
using (exists (select 1 from public.admin_users where user_id = auth.uid()))
with check (exists (select 1 from public.admin_users where user_id = auth.uid()));

drop policy if exists "Images admin delete" on public.product_images;
create policy "Images admin delete" on public.product_images for delete to authenticated
using (exists (select 1 from public.admin_users where user_id = auth.uid()));

drop policy if exists "Categories admin insert" on public.categories;
create policy "Categories admin insert" on public.categories for insert to authenticated
with check (exists (select 1 from public.admin_users where user_id = auth.uid()));

drop policy if exists "Categories admin update" on public.categories;
create policy "Categories admin update" on public.categories for update to authenticated
using (exists (select 1 from public.admin_users where user_id = auth.uid()))
with check (exists (select 1 from public.admin_users where user_id = auth.uid()));

drop policy if exists "Categories admin delete" on public.categories;
create policy "Categories admin delete" on public.categories for delete to authenticated
using (exists (select 1 from public.admin_users where user_id = auth.uid()));
