# Project memory

## Product intent & audience

- "Kassan" — an online dry fruit shop (e-commerce store).
- Includes customer-facing storefront and admin pages, plus a checkout flow.

## Brand personality & voice

- No explicit brand voice captured yet; store is customer-facing retail.

## Visual design & UX direction

- Standard e-commerce structure inferred: product/store pages, checkout, admin section.
- No specific palette, typography, or component decisions recorded yet.

## Decisions, constraints & rationale

- Stack: Vite + React; backend uses Supabase (including edge functions).
- Project previously lost its source files; they were recovered from a zip backup in the project root and restored without overwriting existing files (source, public assets, Supabase functions moved to project root).
- Two Supabase edge functions are deployed: one for Razorpay checkout payments, one for order notifications.
- Payments handled server-side via Razorpay edge function; notifications sent on new orders.

## Open questions & assumptions

- Assumption: Razorpay is the production payment provider; credentials presumed stored in secure Supabase config (never in code/memory).
- Unknown: exact product catalog, admin feature scope, and branding details — to be confirmed in later turns.