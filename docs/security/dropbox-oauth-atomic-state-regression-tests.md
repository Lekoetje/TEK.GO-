# Dropbox OAuth atomic state-consumption regression tests

**Scope:** Phase 0D, Task 3. These tests cover the Edge Function RPC contract and define the isolated-database concurrency checks.

## Automated Deno tests added

File: `supabase/functions/dropbox-backup/oauth-state.test.ts`

- One valid RPC result returns exactly one firm/user context.
- Two simultaneous callback attempts against an atomic single-use mock produce exactly one success and one rejection.
- Replayed state (zero rows) is rejected.
- Expired state (zero rows from the database-time predicate) is rejected.
- Missing/invalid state is rejected.
- Database HTTP failure and network failure fail closed with 503.
- Unexpected multiple rows fail closed with 503.

The simultaneous-callback unit test models the atomic database winner/loser contract; it does **not** prove a real two-session PostgreSQL race. The SQL integration file is executed against an ephemeral PostgreSQL database in CI and validates consume/replay/expiry/origin/ACL behavior.

## Isolated PostgreSQL integration matrix — required before deployment

Run only in an isolated test project after applying the migration there:

| Scenario | Setup / execution | Expected result |
|---|---|---|
| Simultaneous callbacks | Create one unexpired state; issue two concurrent RPC POSTs with the same hash | Exactly one response contains one row; the other returns an empty array |
| Replay | Consume the same hash again | Empty array |
| Expiry | Insert state with expiry at or before database time | Empty array; row is not consumed by the valid-state predicate |
| Invalid hash | Submit a random/nonexistent hash | Empty array |
| Missing hash | Submit null/empty hash | Empty array |
| Database failure | Make RPC unavailable or deny execution in isolated test fixture | Edge Function returns 503 and does not exchange Dropbox code |
| Privilege boundary | Inspect function ACL / call as anon and authenticated | EXECUTE denied; service_role can execute |
| Exact-one guard | Simulate malformed/multiple-row RPC response at the Edge Function boundary | Fail closed; no Dropbox token exchange |

## Security invariants

- SQL performs one conditional `DELETE ... RETURNING` against `state_hash` and checks `expires_at > pg_catalog.clock_timestamp()`.
- The state hash is the table primary key, so one row can be consumed at most once. Concurrent DELETE statements serialize on the same row; only one can return it.
- RPC response must be an array containing exactly one row with string `firm_id` and `user_id`; zero rows reject invalid/expired/replayed state; malformed or multiple rows fail closed.
- The Edge Function calls the RPC with the service-role key. The new function is SECURITY INVOKER and EXECUTE is revoked from PUBLIC, anon, authenticated and service_role before granting it only to service_role.
- Task 2 Auth-user, active-admin and active-firm checks remain after state consumption, including the second check immediately before the connection upsert.
- State is consumed before admin revalidation; a demoted/revoked administrator cannot retry the same callback.
- No table grants, RLS policies, token encryption, Dropbox scopes, tenant origin, or existing connection data are changed.

## Execution evidence

- Static source assertions: to be recorded in the Task 3 commit report.
- Deno unit tests: **PASSED** in GitHub Actions.
- Isolated PostgreSQL migration and integration checks: **PASSED** in GitHub Actions.
- A true simultaneous two-session PostgreSQL race and live Supabase concurrency test remain outstanding.
- Live Supabase SQL or project modifications: **NOT PERFORMED**.
- Deployment: **NOT PERFORMED**.
