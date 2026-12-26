# A20 — Join-code security regression checklist

Target branch: feat/owner-dashboard-navigation
Database: uqmvyivngvmmdafwiyuy
Status: prepared for review; live database migration NOT applied.

## Authorization and data exposure
- [ ] Anonymous client cannot SELECT from public.firm_accounts.
- [ ] Ordinary authenticated member can read only firm metadata columns permitted by the new grants and existing RLS.
- [ ] Ordinary authenticated member cannot SELECT join_code, including an explicit column request.
- [ ] owner_list_firms succeeds for a platform owner and returns no join_code field.
- [ ] owner_list_firms raises an authorization error for a non-owner (preserves showApp owner detection).
- [ ] owner_get_firm_join_code returns only the selected firm's code to a platform owner.
- [ ] owner_get_firm_join_code rejects a non-owner.
- [ ] owner_create_firm response contains metadata only and no join_code.
- [ ] owner_rotate_firm_code returns success only, never the new code.
- [ ] admin_get_firm_join_code returns the active administrator's own active firm's code.
- [ ] Ordinary member and suspended administrator cannot retrieve the admin code.
- [ ] PUBLIC and anon cannot execute any owner code retrieval or management RPC.

## Signup and existing access
- [ ] New registration with a valid code still creates the expected inactive clerk membership.
- [ ] Invalid or rotated-out code cannot create a membership.
- [ ] Existing active and inactive members retain their existing accounts and memberships.
- [ ] No existing code is rotated until pending invitations are reviewed and all checks pass.

## Isolation and regression
- [ ] Existing firm_accounts RLS policy remains enabled and unchanged.
- [ ] Case, document, firm-member, and storage access remains tenant-scoped and unchanged.
- [ ] Owner dashboard loads, creates a firm, explicitly views its code, resets a code, and views the new code.
- [ ] Firm administrator can still view its code in Security settings.
- [ ] Ordinary firm user cannot open the Owner Dashboard or retrieve any firm's code.
- [ ] No production deployment, live migration, tenant migration, or data deletion is performed in A20.
