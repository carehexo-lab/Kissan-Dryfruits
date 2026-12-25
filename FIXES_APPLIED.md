# KASSAN Dry Fruit — fixes applied

## Fixes
- Connected checkout to the `public.place_order(jsonb)` Supabase RPC instead of direct browser-side inserts into `orders` and `order_items`.
- Added an RLS hardening migration that sets the checkout RPC owner to Supabase’s `postgres` role and disables row-security filtering inside that trusted function.
- Checkout now sends only product variant IDs and quantities; the database function calculates authoritative prices, discounts, shipping and totals.
- Corrected the COD settings check in the `place_order` migration (removed an invalid scalar-to-row assignment).
- Made the temporary order-item buffer reusable within a transaction.
- Changed the checkout profile-email autofill from `useMemo` to `useEffect`.
- Updated WhatsApp order confirmation to include the actual server-generated order number.
- Removed the client-supplied Razorpay amount; the Edge Function reads the stored order total.
- Allowed the Razorpay Edge Function to accept the configured Supabase anon key for guest orders, while retaining owner checks for signed-in orders.

## Required deployment steps
1. Apply **both** SQL migrations, in order: `supabase/migrations/20261220132521_place_order_function.sql`, then `supabase/migrations/20261220140000_fix_place_order_rls.sql` (for example, run `supabase db push` from the project, or execute both files in the Supabase SQL Editor).
2. Deploy the Edge Function `supabase/functions/razorpay-checkout` if online payments are enabled.
3. Ensure the Edge Function has `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, `RAZORPAY_KEY_ID`, and `RAZORPAY_KEY_SECRET` configured.
4. Install dependencies with `npm install`, then verify with `npm run typecheck`, `npm run lint`, and `npm run build`.

## Verification note
A full local build could not be completed in this environment because the uploaded `node_modules` directory is incomplete (the Vite executable and several package/type files are missing), and dependency installation did not complete. The fixes above were checked for source-level consistency, but the project still needs the deployment and build checks listed above.
