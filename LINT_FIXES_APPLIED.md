# Lint fixes applied

Fixed the unused-variable/import errors reported by ESLint:
- Removed the unused `useEffect` import from ProductCard.
- Removed unused cart and variant declarations from Home.
- Removed the unused track-result state from OrderSuccess.
- Reworked unused-property destructuring in AdminProducts.
- Removed the unused settings-refresh context from AdminSettings.

The existing checkout `place_order` RPC and Supabase migration files were preserved.

Run:
- `npm install`
- `npm run lint`
- `npm run typecheck`
- `npm run build`

The TypeScript parser compatibility warning depends on the installed TypeScript / typescript-eslint versions. It is a warning, not one of the reported lint errors.
