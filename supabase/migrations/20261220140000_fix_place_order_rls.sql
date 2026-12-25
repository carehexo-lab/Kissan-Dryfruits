/*
 * Ensure checkout RPC executes with the database owner privileges required
 * to insert orders when Row Level Security is enabled on public.orders.
 * The function still derives user_id from auth.uid(), validates all input,
 * and is executable only by anon/authenticated as granted in its definition.
 */

-- SECURITY DEFINER uses the function owner's privileges. On Supabase, postgres
-- is the trusted database owner and can bypass ordinary RLS policies.
ALTER FUNCTION public.place_order(jsonb) OWNER TO postgres;

-- Fail closed if this function is ever run under a role that cannot bypass RLS,
-- rather than silently applying caller policies to the internal insert.
ALTER FUNCTION public.place_order(jsonb) SET row_security = off;
