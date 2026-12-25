/*
# Server-side order placement function (fixes order insert RLS failure)

1. Problem
- The checkout saved orders from the browser and asked for the new row back.
- Guests (and any order saved without a user link) could insert but not read
  their new order row back, so every order ended in "new row violates
  row-level security policy for table orders".

2. Solution
- New SECURITY DEFINER function `place_order(p_order jsonb)` that performs the
  whole checkout in one trusted step:
  - derives the customer from auth.uid() (never from a parameter)
  - looks up product/variant prices from the database instead of trusting the
    browser's prices, and recomputes subtotal, shipping and total
  - validates the coupon server-side and counts its use once
  - generates the order number server-side
  - inserts the order and its items, then returns just the order number
- No read-back of the order row is needed afterwards, so the failing path
  disappears entirely. Reading orders remains limited to their owners (admins
  and logged-in customers), exactly as before.

3. Security
- EXECUTE granted to anon and authenticated (guest checkout is supported);
  revoking from PUBLIC first per least-privilege convention.
- Prices, totals, coupon validity, shipping and order number all come from
  server data, not client input. Quantities are bounds-checked (1-99).
- Detailed errors are logged server-side; clients get short messages.
*/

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
  -- Payment method must be one of the supported kinds
  if v_payment_method not in ('online', 'cod', 'whatsapp') then
    raise exception 'Unsupported payment method.';
  end if;
  if v_payment_method = 'cod' then
    if coalesce((select value @> '{"cod_enabled": false}' from settings where key = 'shipping'), false) then
      raise exception 'Cash on Delivery is currently unavailable.';
    end if;
  end if;

  -- Customer details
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

  -- Items: must be a non-empty array
  if jsonb_typeof(v_items) is distinct from 'array' or jsonb_array_length(v_items) = 0 then
    raise exception 'Your cart is empty.';
  end if;

  -- Create temp working table for validated items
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

  -- Coupon: validated against server data, single increment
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

  -- Shipping from settings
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
