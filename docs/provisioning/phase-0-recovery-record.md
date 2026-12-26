# TEK.Go master-template recovery record

**Record version:** 0.2.0  
**Template:** TEKGO-TENANT-TEMPLATE  
**Status:** INCOMPLETE — not approved for provisioning  
**Source project:** `uqmvyivngvmmdafwiyuy`  
**Branch:** `feat/owner-dashboard-navigation`  
**Previous recovery commit:** `551499c71024afa8440c2494e470f077f2cdde77`

## Migration-source recovery result

The 21 applied migration names and order are documented in the Phase 0 inventory. Further repository inspection found:

- No `supabase/migrations` directory on the feature branch.
- No `supabase/migrations` directory on `main`.
- No Git commit history for the `supabase/migrations` path.

**Recovered original migration SQL files: 0 of 21.**

No historical SQL has been recreated or falsely labelled as original. A reconstructed baseline has **not** been authored because a verified complete schema export is not yet available as a source artifact. The next safe step is to obtain authoritative DDL/object definitions and generate a new baseline with a distinct timestamp/version and an explicit `RECONSTRUCTED — NOT HISTORICAL` header.

## Dropbox Edge Function

- Live deployed function: `dropbox-backup`, version 13.
- Recovered source: `supabase/functions/dropbox-backup/index.ts`.
- Recovery source: read-only deployed-function retrieval.
- SHA-256 reported by deployment inspection: `554e62b5a2e5761b761a643032975d76251bbb2a647accbd3953d0d0`.
- GitHub source status before recovery: absent.
- Current status: committed as a recovered deployment snapshot; code review and clean-environment test outstanding.

Environment-variable names referenced in the recovered source (names only; no values):
`SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_ANON_KEY`, `DROPBOX_APP_KEY`, `DROPBOX_APP_SECRET`, `DROPBOX_REDIRECT_URI`, `BACKUP_ENCRYPTION_KEY`.

## Template components currently documented

- 21 applied migration records and their order.
- 12 public tables; all RLS enabled.
- 20 public RLS policies and 3 Storage policies (inventory result).
- `firm_members.user_id` primary key.
- Two existing firms: TEK Legal Chambers and Tender Market; both must remain untouched.
- Private `case-files` bucket, 50 MB limit, allowlisted document/image types and three firm-scoped policies.
- `send-calendar-reminders` deployed v9; source exists in repository and requires deployed-source parity review.
- `dropbox-backup` deployed v13; recovered source snapshot added.
- Daily calendar archival and five-minute reminder processing schedules.
- Seven extensions: `pg_cron`, `pg_net`, `pg_stat_statements`, `pgcrypto`, `plpgsql`, `supabase_vault`, `uuid-ossp`.
- A20 and first-admin artifacts are repository review artifacts, not confirmed live migrations.

## Clean-tenant reproducibility gates

A new independent firm template is not considered reproducible until all are verified:

1. Complete authoritative database schema, migration baseline and forward migration chain.
2. Parity for tables, relationships, constraints, indexes, functions, triggers, grants and RLS.
3. Storage bucket configuration and object policies.
4. Auth provider, SMTP, email verification, site URL and redirect allowlist.
5. Edge Function source, versions, runtime settings and environment-variable requirements.
6. Cron definitions, extension versions and required database settings.
7. Secure per-tenant secret injection without committing values.
8. Tenant bootstrap and first-admin onboarding with no copied existing firm data.
9. Automated clean-project deployment test and security regression checks.

**Current result: NOT VERIFIED.** The repository currently contains useful documentation and function source, but not enough authoritative database/configuration source to reproduce a clean firm environment.

## Outstanding blockers

1. Original 21 migration SQL files not present in inspected repository history/branches.
2. Full authoritative schema export and object definitions not yet committed.
3. Auth SMTP, email verification, site URL and redirect configuration not recovered.
4. Full deployed secret-name and non-secret function configuration inventory incomplete.
5. Recovered Dropbox source requires security/code review.
6. Exact cron definitions and function runtime configuration need source-controlled export.
7. No clean independent tenant provisioning test has been run.

## Safety

Repository documentation and recovered Dropbox source only. No live Supabase changes, SQL execution, project creation, secret retrieval, deployment, merge or branch switch.

## Phase 0D Task 1 — calendar reminder v9 source recovery

**Status:** Exact deployed entrypoint recovered and restored to repository; verifier/configuration dependencies remain partially unresolved.

### Source provenance and parity

- Function: `send-calendar-reminders`.
- Deployed version: `9`, status reported ACTIVE.
- Deployed source retrieval: read-only Supabase Edge Function inspection.
- Deployed entrypoint SHA-256 reported by Supabase: `33a920a66a4a34b0413499d68dbebf503f044751f871597f28f869b86c4ab9be`.
- Exact recovered entrypoint copied to `supabase/functions/send-calendar-reminders/index.ts` without functional edits.
- Repository blob SHA after restoration: `2f6d38262877814a3bbcb92ef39e881bc3e3dd96`.
- Deployment metadata: `verify_jwt=true`, `import_map=false`, entrypoint `index.ts`.

The prior repository implementation omitted:
1. Reading `x-tekgo-cron-timestamp` and `x-tekgo-cron-signature`.
2. Timestamp and 64-hex signature format validation.
3. The `verify_tekgo_reminder_cron` RPC call and boolean-true requirement before claiming reminders.
4. The verifier failure response path (503).
5. Generic outer 500 handling; the prior repository source returned raw exception text to the caller.

Deployed v9 calls `verify_tekgo_reminder_cron` first, passing `p_timestamp` and `p_signature`. It calls `claim_due_calendar_reminders` only when the verifier RPC succeeds and returns JSON boolean `true`. It logs internal worker errors server-side and returns a generic `Reminder processing failed.` response.

### Verifier and runtime dependencies

Observed from deployed source/metadata:

- RPC: `verify_tekgo_reminder_cron(p_timestamp, p_signature)`.
- RPC: `claim_due_calendar_reminders(p_limit)`, called with limit 100.
- Required headers: `x-tekgo-cron-timestamp`, `x-tekgo-cron-signature`.
- Timestamp syntax: at least 10 decimal digits.
- Signature syntax: 64 hexadecimal characters.
- Required Edge Function environment-variable names: `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `RESEND_API_KEY`, `TEKGO_FROM_EMAIL`.
- Gateway setting: `verify_jwt=true`; therefore callers must also satisfy Edge gateway JWT verification.
- `import_map=false`.

**Not recovered / not independently verifiable through the available read-only function endpoint:**

- `verify_tekgo_reminder_cron` details are documented from the separate read-only database inspection in `docs/security/phase-0d-calendar-reminder-parity-review.md`: signature contract, 300-second timestamp window, HMAC-SHA256, canonical input, Vault secret name, SECURITY DEFINER properties and EXECUTE ACL.
- The verifier SQL definition and cron SQL definition still need to be exported into versioned repository artifacts; the read-only findings are documented but their source definitions are not yet in the migration/template source chain.
- Secret value, provisioning procedure and rotation process for Vault secret `tekgo_reminder_cron_hmac` remain outside repository recovery; never commit the value.
- Active cron job `tekgo-send-calendar-reminders` and five-minute schedule are documented in the parity-review artifact, but the exact SQL definition and JWT credential source still need a versioned artifact.
- Cron has a timestamp consistency defect: it independently evaluates `clock_timestamp()` for the header and HMAC input. Proposed fix is to compute the timestamp once and reuse it; do not alter live SQL without separate approval.
- SQL/function body, grants, and table dependencies for `claim_due_calendar_reminders` remain unrecovered.

Verifier contract details above come from the existing read-only parity-review artifact, not from newly executed SQL in this task. The secret value remains undisclosed. No live SQL was executed and no live scheduler or database object was changed.

### Regression checklist

Added: `docs/security/send-calendar-reminders-v9-regression-checklist.md`.

It covers:
- Valid signature.
- Invalid signature.
- Missing signature and timestamp.
- Expired timestamp (verifier rejection).
- Verifier unavailable.
- Malformed verifier response.
- Valid verification with no due reminders.
- Missing runtime configuration.
- Invalid/missing gateway JWT.
- Non-POST request.
- Explicit assertion that failed verification never calls `claim_due_calendar_reminders`.

**Test evidence:** Static source comparison and repository readback only. The checklist has NOT been executed; no Deno/runtime or integration tests are claimed.

### Current release gate

The repository source now preserves the exact deployed v9 entrypoint and HMAC gate. Do not deploy a changed implementation or declare the cron authentication chain reproducible until verifier and cron SQL definitions are exported into versioned artifacts, the Vault secret provisioning/rotation procedure and gateway JWT credential are documented, the cron double-timestamp defect is corrected through a separately approved migration, and claim RPC dependencies are recovered and reviewed. Run the checklist only in an isolated test environment.

No live Supabase changes, SQL execution, project creation, deployment, merge, or branch switch occurred.



## Phase 0D Task 2 — Dropbox administrator authorization

**Status:** Repository authorization hardening committed; runtime regression tests not run.

### Implementation

- Replaced the previous active-member lookup with a server-side `requireActiveFirmAdmin` check.
- All authenticated POST actions (`connect`, `disconnect`, `backup`, and `status`, which returns sensitive connection metadata and backup history) require a current `firm_members.active = true`, `role = 'admin'` membership and a corresponding `firm_accounts.status = 'active'` row.
- OAuth callback now treats the stored state only as an identifier for the initiating user and firm. It checks the Auth admin user endpoint to confirm the account still exists and is not currently banned, then revalidates the exact user+firm membership and active firm status before Dropbox token exchange and repeats those checks immediately before connection upsert.
- Membership/firm lookup failures fail closed (503); denied authorization returns 403.
- Unauthorized actions are rejected before action-specific privileged work, preventing backup-run creation, connection deletion/upsert, Dropbox calls, Storage reads and backup-history disclosure.

### Preservation and scope

- AES-GCM refresh-token encryption, Dropbox token handling, backup export/upload logic and firm-scoped data queries were left unchanged.
- OAuth state SELECT/DELETE remains non-atomic by design in this task; atomic state consumption is a separate task.
- Hardcoded app origin, CORS and OAuth completion redirect remain unchanged; tenant-origin redesign is a separate task.
- No SQL, live Supabase changes, production configuration changes, deployment or merge occurred.

### Regression evidence

- Added `docs/security/dropbox-admin-authorization-regression-checklist.md`.
- The checklist covers active admin allow, active ordinary member deny, inactive member deny, suspended firm deny, admin demotion/revocation during OAuth, cross-firm state mismatch, deleted/banned Auth user, unavailable authorization dependencies, and preservation of an existing Dropbox connection after unauthorized requests.
- Static source review only. Runtime, integration and live tests were NOT RUN; do not treat the checklist as passed.


## Phase 0D Task 3 — Atomic Dropbox OAuth state consumption

**Status:** Migration, Edge Function RPC integration, and Deno regression tests committed as repository artifacts only. No SQL executed.

### Atomic database operation

- Added `supabase/migrations/20261225200000_atomic_dropbox_oauth_state_consumption.sql`.
- New RPC: `public.consume_firm_dropbox_oauth_state(text)`.
- Uses one conditional `DELETE ... RETURNING` keyed by the existing `firm_dropbox_oauth_states.state_hash` primary key.
- Expiry is checked with `pg_catalog.statement_timestamp()` inside PostgreSQL.
- Function uses `SECURITY INVOKER`, empty search path, and explicit EXECUTE revocation from PUBLIC, anon, authenticated and service_role followed by a grant to service_role only.
- The existing table, its primary key, grants and RLS policies are not modified.

### Edge Function

- Replaced the separate state SELECT and DELETE REST calls with one POST to the atomic RPC.
- Continues only when the response is an array containing exactly one valid row.
- Zero rows reject missing/invalid/expired/replayed state; malformed/multiple rows and database/transport failures fail closed.
- Task 2 Auth-user, active-admin, firm-status and pre-upsert revalidation checks remain intact.
- State is consumed before current authorization checks, preventing retry of a callback after demotion/revocation.

### Regression tests

- Added `supabase/functions/dropbox-backup/oauth-state.ts`.
- Added `supabase/functions/dropbox-backup/oauth-state.test.ts` with Deno tests for valid state, concurrent callback winner/loser contract, replay, expiry, invalid/missing state, database/network failure and unexpected multiple rows.
- Added `docs/security/dropbox-oauth-atomic-state-regression-tests.md` with isolated PostgreSQL concurrency and ACL integration procedures.

### Test status and restrictions

- Static source checks only; Deno tests NOT RUN.
- Isolated PostgreSQL concurrency/ACL tests NOT RUN.
- No SQL execution, live Supabase modifications, deployment, merge, production configuration change, or tenant-origin redesign.
