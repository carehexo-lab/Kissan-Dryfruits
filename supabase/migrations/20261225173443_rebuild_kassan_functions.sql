/*
# Checkout and tracking functions

1. Plain-English explanation
- Creates the three database functions the storefront calls:
  - `apply_coupon` — checks a coupon against the database and returns the discount
  - `track_order` — lets a guest look up an order by order number + email
  - `place_order` — performs the entire checkout in one trusted step: validates
    the customer details, re-prices every cart item from the database, checks
    stock, validates the coupon, computes shipping from store settings, and
    creates the order with its line items
- These were originally created in a lost migration; this recreates them.

2. Security
- apply_coupon and track_order are SECURITY DEFINER but read-only over
  coupons and orders; executable by anon + authenticated (guest checkout).
- place_order derives the customer from the signed-in session (never a
  parameter), takes prices/totals from server data, and is executable by
  anon + authenticated. Detailed errors are logged server-side.
- EXECUTE revoked from public on all three.
*/

create or replace function public.apply_coupon(p_code text, p_subtotal numeric)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_coupon public.coupons%rowtype;
  v_discount numeric(10,2);
begin
  if p_code is null or trim(p_code) = '' then
    return jsonb_build_object('ok', false, 'error', 'Enter a coupon code.');
  end if;

  select * into v_coupon from public.coupons where code = upper(trim(p_code));
  if not found
    or not v_coupon.is_active
    or (v_coupon.expires_at is not null and v_coupon.expires_at < now())
    or p_subtotal < v_coupon.min_order then
    return jsonb_build_object('ok', false, 'error', 'This coupon is not valid for your order.');
  end if;

  if v_coupon.type = 'percent' then
    v_discount := round(p_subtotal * v_coupon.value / 100.0, 2);
  else
    v_discount := least(v_coupon.value, p_subtotal);
  end if;

  return jsonb_build_object('ok', true, 'code', v_coupon.code, 'discount', v_discount);
end;
$$;

revoke execute on function public.apply_coupon(text, numeric) from public;
grant execute on function public.apply_coupon(text, numeric) to anon, authenticated;

create or replace function public.track_order(p_order_number text, p_email text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order public.orders%rowtype;
  v_items jsonb;
begin
  if p_order_number is null or p_email is null then
    return null;
  end if;

  select * into v_order from public.orders
    where upper(order_number) = upper(trim(p_order_number))
      and lower(email) = lower(trim(p_email));
  if not found then
    return null;
  end if;

  select coalesce(jsonb_agg(to_jsonb(oi) order by oi.id), '[]'::jsonb)
    into v_items
    from public.order_items oi
    where oi.order_id = v_order.id;

  return jsonb_build_object(
    'order', jsonb_build_object(
      'order_number', v_order.order_number,
      'status', v_order.status,
      'payment_status', v_order.payment_status,
      'payment_method', v_order.payment_method,
      'total', v_order.total,
      'tracking_number', v_order.tracking_number,
      'courier_name', v_order.courier_name,
      'tracking_updates', v_order.tracking_updates,
      'created_at', v_order.created_at
    ),
    'items', v_items
  );
end;
$$;

revoke execute on function public.track_order(text, text) from public;
grant execute on function public.track_order(text, text) to anon, authenticated;

create or replace function public.place_order(p_order jsonb)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_items jsonb := p_order -> 'items';
  v_item jsonb;
  v_variant public.product_variants%rowtype;
  v_product public.products%rowtype;
  v_subtotal numeric(10,2) := 0;
  v_discount numeric(10,2) := 0;
  v_shipping numeric(10,2) := 0;
  v_total numeric(10,2);
  v_settings public.settings%rowtype;
  v_coupon public.coupons%rowtype;
  v_coupon_code text := nullif(trim(coalesce(p_order ->> 'coupon_code', '')), '');
  v_order_number text;
  v_order_id uuid;
  v_payment_method text := coalesce(p_order ->> 'payment_method', 'cod');
  v_qty int;
begin
  if v_payment_method not in ('online', 'cod', 'whatsapp') then
    raise exception 'Unsupported payment method.';
  end if;
  if v_payment_method = 'cod' then
    if coalesce((select value @> '{"cod_enabled": false}' from settings where key = 'shipping'), false) then
      raise exception 'Cash on Delivery is currently unavailable.';
    end if;
  end if;

  if coalesce(trim(coalesce(p_order ->> 'full_name', '')), '') = '' then
    raise exception 'Please enter your full name.';
  end if;
  if coalesce(p_order ->> 'email', '') !~ '^\S+@\S+\.\S+$' then
    raise exception 'Please enter a valid email address.';
  end if;
  if coalesce(p_order ->> 'phone', '') !~ '^[6-9][0-9]{9}$' then
    raise exception 'Please enter a valid 10-digit mobile number.';
  end if;
  if coalesce(trim(coalesce(p_order ->> 'line1', '')), '') = ''
     or coalesce(trim(coalesce(p_order ->> 'city', '')), '') = ''
     or coalesce(trim(coalesce(p_order ->> 'state', '')), '') = ''
     or coalesce(p_order ->> 'pincode', '') !~ '^[0-9]{6}$' then
    raise exception 'Please enter your complete delivery address.';
  end if;

  if jsonb_typeof(v_items) is distinct from 'array' or jsonb_array_length(v_items) = 0 then
    raise exception 'Your cart is empty.';
  end if;

  create temp table if not exists order_items_buffer (
    product_id uuid,
    variant_id uuid,
    product_name text,
    variant_label text,
    unit_price numeric(10,2),
    quantity int,
    line_total numeric(10,2)
  ) on commit drop;
  truncate table pg_temp.order_items_buffer;

  for v_item in select * from jsonb_array_elements(v_items) loop
    v_qty := coalesce((v_item ->> 'quantity')::int, 0);
    if v_qty < 1 or v_qty > 99 then
      raise exception 'Invalid quantity.';
    end if;

    select * into v_variant from product_variants
      where id = (v_item ->> 'variant_id')::uuid;
    if not found then
      raise exception 'A product in your cart is no longer available.';
    end if;
    if not v_variant.is_available or v_variant.stock < v_qty then
      raise exception '% (pack %) does not have enough stock right now.',
        coalesce((select name from products where id = v_variant.product_id), 'A product'), v_variant.label;
    end if;

    select * into v_product from products
      where id = v_variant.product_id and is_available;
    if not found then
      raise exception 'A product in your cart is no longer available.';
    end if;

    insert into order_items_buffer values (
      v_product.id,
      v_variant.id,
      v_product.name,
      v_variant.label,
      v_variant.price,
      v_qty,
      round(v_variant.price * v_qty, 2)
    );
    v_subtotal := v_subtotal + round(v_variant.price * v_qty, 2);
  end loop;

  if v_coupon_code is not null then
    select * into v_coupon from coupons where code = upper(v_coupon_code);
    if not found
      or not v_coupon.is_active
      or (v_coupon.expires_at is not null and v_coupon.expires_at < now())
      or v_subtotal < v_coupon.min_order then
      raise exception 'The coupon you entered is not valid for this order.';
    end if;
    if v_coupon.type = 'percent' then
      v_discount := round(v_subtotal * v_coupon.value / 100.0, 2);
    else
      v_discount := least(v_coupon.value, v_subtotal);
    end if;
  end if;

  select * into v_settings from settings where key = 'shipping';
  if v_settings is not null then
    if coalesce((v_settings.value ->> 'free_threshold')::numeric, 0) > 0
       and v_subtotal >= (v_settings.value ->> 'free_threshold')::numeric then
      v_shipping := 0;
    else
      v_shipping := coalesce((v_settings.value ->> 'flat_rate')::numeric, 0);
    end if;
  end if;

  v_total := v_subtotal - v_discount + v_shipping;
  v_order_number := 'KD' || upper(to_char(now(), 'YYMMDD'))
    || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 6));

  insert into orders (
    order_number, user_id, email, full_name, phone, line1, line2, city, state,
    pincode, notes, subtotal, discount, shipping, total, coupon_code,
    payment_method, payment_status, status, cod_amount, tracking_updates
  ) values (
    v_order_number,
    v_user_id,
    lower(trim(p_order ->> 'email')),
    trim(p_order ->> 'full_name'),
    trim(p_order ->> 'phone'),
    trim(p_order ->> 'line1'),
    nullif(trim(coalesce(p_order ->> 'line2', '')), ''),
    trim(p_order ->> 'city'),
    trim(p_order ->> 'state'),
    trim(p_order ->> 'pincode'),
    nullif(trim(coalesce(p_order ->> 'notes', '')), ''),
    v_subtotal,
    v_discount,
    v_shipping,
    v_total,
    case when v_discount > 0 then upper(v_coupon_code) else null end,
    v_payment_method,
    'pending',
    'pending',
    case when v_payment_method = 'cod' then v_total else null end,
    jsonb_build_array(jsonb_build_object('status', 'Order placed', 'at', now()))
  )
  returning id into v_order_id;

  if v_coupon_code is not null and v_discount > 0 then
    update coupons set times_used = times_used + 1
      where id = v_coupon.id;
  end if;

  insert into order_items (order_id, product_id, product_name, variant_label, unit_price, quantity, line_total)
  select v_order_id, product_id, product_name, variant_label, unit_price, quantity, line_total
    from order_items_buffer;

  return v_order_number;
end;
$$;

revoke execute on function public.place_order(jsonb) from public;
grant execute on function public.place_order(jsonb) to anon, authenticated;
alter function public.place_order(jsonb) owner to postgres;
alter function public.place_order(jsonb) set row_security = off;

do $$
begin
  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'orders'
  ) then
    alter publication supabase_realtime add table public.orders;
  end if;
end
$$;
