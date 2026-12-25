# Project memory

## Product intent & audience

- "Kassan" — an online dry fruit shop (e-commerce store).
- Customer-facing storefront plus admin dashboard and checkout flow, including guest checkout with order tracking.

## Brand personality & voice

- No explicit brand voice captured yet; customer-facing retail store.

## Visual design & UX direction

- Standard e-commerce structure: product/store pages, checkout, admin section, newsletter signup.
- Starter catalog uses categories like Nuts, Dried Fruits, Saffron & Spices; products have pack sizes, prices, and stock.
- No specific palette, typography, or component decisions recorded yet.

## Decisions, constraints & rationale

- Stack: Vite + React; backend is Supabase, including edge functions.
- Project previously lost its source files and its entire database; sources were restored from a zip backup in the project root (source, public assets, Supabase functions moved to project root).
- The original table-creation migration was lost with the old project; schema was rebuilt from app code usage.
- Database now has 16 core tables (products, categories, orders, customer accounts, coupons, store settings, admins, etc.) with RLS: customers see only their own data; admin area protected.
- Applied checkout machinery as separate SQL functions: price/stock checks at checkout, coupon validation, guest order tracking, and live new-order alerts in admin. Functions were applied one at a time to isolate failures (a bug was found and fixed in the tracking function's sorting column).
- Starter data seeded: settings keys the dashboard expects, 3 categories, 6 products with pack sizes, and a welcome page.
- Two edge functions deployed: Razorpay checkout payments (server-side payment handling) and order notifications on new orders.
- Security warnings deemed intentional: coupon/checkout/tracking functions open to guests (validated server-side, required for guest checkout); newsletter signup open to anyone.
- Frontend build verified clean after restoration.

## Open questions & assumptions

- Assumption: Razorpay is the production payment provider; credentials presumed stored in secure Supabase config (never in code/memory).
- Admin access requires a signed-up user to be added as a row in the admin table; user hasn't done this yet — walkthrough offered.
- Unknown: exact product catalog, admin feature scope, and branding details — to be confirmed in later turns.