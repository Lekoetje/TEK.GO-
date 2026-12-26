# Dropbox administrator authorization regression checklist

**Scope:** Phase 0D, Task 2 — repository-only verification for `dropbox-backup` v13 authorization hardening.

**Status:** CHECKLIST CREATED — NOT EXECUTED against a running Edge Function or database.

## Authorization contract

- Every authenticated POST action (`connect`, `disconnect`, `backup`, and `status`) first validates the bearer token through Supabase Auth, then queries the caller's current `firm_members` row with `active=true` and `role='admin'`.
- The corresponding `firm_accounts` row must exist and have `status='active'`.
- The OAuth callback uses the saved state only to identify the initiating user and expected firm. It independently checks that the Auth user still exists and is not currently banned, then re-queries the exact user+firm membership and active firm status. It repeats those checks immediately before saving the Dropbox connection.
- Membership or firm lookup failures fail closed. Authorization denials return HTTP 403; unavailable authorization dependencies return HTTP 503.
- No unauthorized action may create/delete/update a Dropbox connection, create a backup-run row, read backup history, call Dropbox, or read case-file Storage.

## Test matrix

| Scenario | Expected result | Required side-effect assertion |
|---|---|---|
| Active administrator, active firm | Allowed for connect, disconnect, backup and status/history | Only the administrator's own firm is queried/changed |
| Active ordinary member | HTTP 403 | No OAuth state created; no Dropbox/backup/history access |
| Inactive member | HTTP 403 | No Dropbox/backup/history access |
| Suspended/non-active firm | HTTP 403 | No Dropbox/backup/history access |
| Administrator demoted during OAuth | Callback HTTP 403 | No Dropbox token exchange after the first authorization check; no connection upsert |
| Membership revoked during OAuth | Callback HTTP 403 | No Dropbox token exchange after the first authorization check; no connection upsert |
| OAuth state user belongs to a different firm than saved firm | HTTP 403 | No connection upsert |
| User deleted or banned during OAuth | Callback HTTP 403 | No connection upsert |
| Membership/firm lookup unavailable | HTTP 503 | Fail closed; no privileged operation |
| Unauthorized disconnect while connection exists | HTTP 403 | Existing connection row and encrypted token remain unchanged |
| Unauthorized backup while connection exists | HTTP 403 | Existing connection remains; no backup-run row, Dropbox API call or Storage read |
| Unauthorized status/history request | HTTP 403 | No connection metadata or backup history returned |

## Preservation checks

- [ ] AES-GCM encryption/decryption implementation and 12-byte random IV unchanged.
- [ ] Dropbox refresh-token flow, scopes, upload logic, backup formats and selected/full backup behavior unchanged.
- [ ] Firm ID continues to scope every export query, connection lookup, backup run and storage access.
- [ ] Existing connection is only modified by an authorized callback or removed by an authorized disconnect.
- [ ] Existing state lookup/deletion remains unchanged; atomic state consumption is explicitly out of scope.
- [ ] Hardcoded app origin/CORS/redirect behavior remains unchanged; tenant-origin redesign is explicitly out of scope.

## Execution evidence

- Static source review: performed after patch preparation; confirm exact preserved sections and authorization call placement during commit review.
- Automated unit/integration tests: NOT RUN. The repository has no isolated Edge Function test harness or test project available in this task.
- Live Supabase/Dropbox tests: NOT RUN and prohibited by task restrictions.
- Deployment verification: NOT RUN; no deployment was performed.

Do not mark this checklist passed until the matrix is exercised in an isolated Supabase project with mocked or test Dropbox credentials and the side-effect assertions are verified.
