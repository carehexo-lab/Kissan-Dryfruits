# Project memory

## Product intent & audience

- "Kassan" — an online dry fruit shop (e-commerce store).
- Customer-facing storefront plus admin dashboard and checkout flow, including guest checkout with order tracking.

## Brand personality & voice

- No explicit brand voice captured yet; customer-facing retail store.

## Visual design & UX direction

- Standard e-commerce structure: product/store pages, checkout, admin section, newsletter signup.
- Starter catalog uses categories like Nuts, Dried Fruits, Saffron & Spices; products have pack sizes, prices, and stock.
- Checkout offers COD, WhatsApp ordering, and online payment; online payment shows as "not active yet" until Razorpay is enabled in store settings.
- No specific palette, typography, or component decisions recorded yet.

## Decisions, constraints & rationale

- Stack: Vite + React; backend is Supabase, including edge functions.
- Project previously lost its source files and its entire database; sources were restored from a zip backup in the project root.
- Original migration was lost; schema rebuilt from app code usage — 16 core tables (products, categories, orders, customer accounts, coupons, store settings, admins, etc.) with RLS: customers see only their own data; admin area protected.
- Checkout machinery lives in separate SQL functions: price/stock checks at checkout, coupon validation, guest order tracking, live new-order alerts in admin.
- Starter data seeded: settings keys, 3 categories, 6 products with pack sizes, welcome page.
- Two edge functions deployed: Razorpay checkout payments (server-side handling) and order notifications on new orders.
- Security warnings deemed intentional: coupon/checkout/tracking functions open to guests (validated server-side, required for guest checkout); newsletter open to anyone.
- Checkout flow verified end to end with live test orders (then cleaned up): guest order placement with server-side price/stock/address checks; coupon math, shipping, and totals correct (e.g. ₹1,298 − 10% + ₹79 shipping); guest tracking works case-insensitively by order number + email.
- Checkout sequence: save order first → open Razorpay window → mark paid only after server-side signature verification; failed/closed payment keeps order pending.
- Razorpay currently not configured: no keys found in deployed secrets list, so online payment is switched off by design. Requires `RAZORPAY_KEY_ID` / `RAZORPAY_KEY_SECRET` in secure config (never in code) plus "Razorpay enabled" in store settings; re-test needed once added. Sandbox has no network access, so live Razorpay API calls can't be tested from here.
- Build verified clean after restoration.

## Open questions & assumptions

- Assumption: Razorpay is the production payment provider; user must add keys to secure config — pending, then end-to-end payment re-test.
- Admin access requires a signed-up user to be added as a row in the admin table; user hasn't done this yet — walkthrough offered.
- Unknown: exact product catalog, admin feature scope, and branding details — to be confirmed in later turns.