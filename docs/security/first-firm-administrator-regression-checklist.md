# TEK.Go — First Firm Administrator Bootstrap Regression Checklist

Target: `Lekoetje/TEK.GO-` / `feat/owner-dashboard-navigation`
Supabase project: `uqmvyivngvmmdafwiyuy`

**Status:** Test plan prepared. SQL migration is not applied. Live database and GUI tests have not been run.

## RPC authorization
- [ ] `anon` and `PUBLIC` cannot execute `owner_list_pending_registrations()`.
- [ ] `service_role` cannot execute `owner_list_pending_registrations()`.
- [ ] Ordinary authenticated member cannot list pending registrations.
- [ ] `anon`, `PUBLIC` and `service_role` cannot execute `owner_appoint_first_firm_admin(uuid, uuid)`.
- [ ] Ordinary authenticated member cannot call `owner_appoint_first_firm_admin(uuid, uuid)`.
- [ ] Authenticated platform owner can list inactive registrations grouped by firm.
- [ ] Function ACLs grant EXECUTE to `authenticated` and not to `PUBLIC`, `anon` or `service_role` for either RPC.
- [ ] Caller without `auth.uid()` is rejected even if the request uses an elevated database role.

## Appointment validation
- [ ] Unverified candidate is rejected.
- [ ] Candidate without a membership is rejected.
- [ ] Candidate belonging to another firm is rejected.
- [ ] Already-active candidate is rejected.
- [ ] Suspended firm is rejected.
- [ ] Firm with an active administrator is rejected.
- [ ] Valid inactive, email-verified candidate in an active firm with no active administrator becomes active with role `admin`.

## Atomicity and concurrency
- [ ] Two simultaneous appointment calls for different candidates in the same firm: exactly one succeeds.
- [ ] Second concurrent call observes the first administrator after acquiring the firm row lock and fails.
- [ ] Force an audit insert failure in an isolated test database; verify the membership update rolls back.
- [ ] Audit row records actor, firm, candidate, previous role, new role and timestamp.
- [ ] Client roles cannot SELECT, INSERT, UPDATE or DELETE the private audit table.

## Existing workflows / A20
- [ ] New signup still creates the inactive clerk membership.
- [ ] Email confirmation updates Auth verification state as expected.
- [ ] Newly appointed administrator can use `admin_list_firm_accounts()` and `admin_set_firm_member()` for subsequent approvals.
- [ ] Existing admin approval still refuses unverified accounts.
- [ ] A20 `owner_list_firms()`, `owner_create_firm()`, `owner_rotate_firm_code()` and `owner_get_firm_join_code()` retain their existing signatures and behavior.
- [ ] A20 `firm_accounts` column/table grants and RLS are unchanged by this migration.
- [ ] No join code is returned by either new RPC.
- [ ] Platform owner still cannot open a firm workspace without an active membership in that firm.
- [ ] Ordinary users cannot access Owner Dashboard or any owner RPC.

## Evidence requirements
Run the SQL regression tests only on an isolated/staging database after migration approval. Run GUI tests against the branch preview after deployment approval. Record request identity, firm/candidate fixture IDs (non-secret), result and timestamp for each case. Do not mark any item passed from static source inspection alone.
