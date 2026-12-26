# TEK.Go master-template recovery record

**Record version:** 0.3.0  
**Template:** TEKGO-TENANT-TEMPLATE  
**Status:** INCOMPLETE — reconstructed baseline and CI checks exist; not approved for real provisioning  
**Source project:** `uqmvyivngvmmdafwiyuy`  
**Branch:** `feat/owner-dashboard-navigation`  
**Previous recovery commit:** `551499c71024afa8440c2494e470f077f2cdde77`

## Migration-source recovery result

The 21 applied historical migration names and order are documented in the Phase 0 inventory. Repository/history inspection did not recover the original SQL source for those applied migrations.

**Recovered original migration SQL files: 0 of 21.**

The feature branch now contains a separately named, explicitly labelled reconstructed tenant baseline at `supabase/tenant-template/migrations/20261226000000_reconstructed_tenant_baseline.sql`, plus forward migrations for Dropbox OAuth state/origin binding, first-admin onboarding and calendar Vault/cron configuration. A separate shared-demo reference baseline is used only by the isolated CI harness. None of these new files is represented as one of the original 21 migrations.

GitHub Actions applies the reconstructed reference baseline, the clean tenant baseline and the follow-up migrations in ephemeral PostgreSQL; it also runs Deno/Node checks and builds/verifies the immutable release ZIP. This is useful local reproducibility evidence, not proof of a clean real Supabase project. No dedicated control-plane or tenant Supabase project has been created.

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

**Current result: PARTIALLY VERIFIED LOCALLY.** The repository contains a reconstructed baseline and follow-up migrations, and isolated CI applies/tests them successfully. The original migration chain remains unrecovered and no clean real Supabase tenant has been provisioned, so production reproducibility is not established.

## Outstanding blockers

1. Original 21 migration SQL files not present in inspected repository history/branches.
2. Full authoritative schema export and object definitions not yet committed.
3. Auth SMTP, email verification, site URL and redirect configuration still require real-project verification.
4. Full deployed secret-name and non-secret function configuration inventory remains incomplete.
5. Recovered Dropbox source has repository authorization/state hardening and CI checks, but needs clean real-tenant runtime testing; Dropbox remains disabled.
6. Cron/verifier definitions are now source-controlled in the reconstructed tenant baseline and follow-up migration; their real Supabase/Vault/Edge runtime behavior remains unverified.
7. No clean independent real Supabase tenant provisioning test has been run.

## Safety

Repository documentation and recovered Dropbox source only. No live Supabase changes, SQL execution, project creation, secret retrieval, deployment, merge or branch switch.

## Phase 0D Task 1 — calendar reminder v9 source recovery

**Status:** Deployed v9 entrypoint recovered; HMAC verifier and single-timestamp cron configuration are represented in the reconstructed tenant baseline/follow-up migration. CI SQL and function type checks pass; real Edge Runtime/email acceptance remains outstanding.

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

Verifier contract details originate from read-only live inspection and are now represented in the reconstructed tenant baseline. The secret value remains undisclosed. CI applies/tests the reconstructed verifier and cron migration in ephemeral PostgreSQL; no live SQL or live scheduler/database object was changed.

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

**Test evidence:** CI type-checks the calendar Edge Function and applies/tests the verifier, Vault configuration and single-timestamp cron migration in ephemeral PostgreSQL. Full HTTP-handler testing with a real Edge Runtime and mocked email provider remains outstanding.

### Current release gate

The tenant template now contains the HMAC gate, verifier RPC, Vault secret provisioning/rotation, modern publishable-key/legacy-JWT gateway handling and a single-timestamp cron migration. The live cron job remains unchanged. Do not deploy to a real tenant or declare production readiness until the full Edge Runtime/email path and real Supabase Vault/cron behavior are tested in an isolated project.

No live Supabase changes, SQL execution, project creation, deployment, merge, or branch switch occurred.



## Phase 0D Task 2 — Dropbox administrator authorization

**Status:** Repository authorization hardening committed; Deno security tests and isolated PostgreSQL integration checks pass in CI. Real Dropbox OAuth/Storage runtime tests remain outstanding; Dropbox is disabled in the tenant release.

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
- Deno unit tests and isolated PostgreSQL migration/integration checks pass in GitHub Actions. Real Dropbox OAuth, Storage and live-tenant runtime tests remain NOT RUN.


## Phase 0D Task 3 — Atomic Dropbox OAuth state consumption

**Status:** Migration, Edge Function RPC integration and Deno regression tests committed; isolated PostgreSQL migration/integration checks and Deno tests pass in GitHub Actions. No live SQL executed.

### Atomic database operation

- Added `supabase/migrations/20261225200000_atomic_dropbox_oauth_state_consumption.sql`.
- New RPC: `public.consume_firm_dropbox_oauth_state(text)`.
- Uses one conditional `DELETE ... RETURNING` keyed by the existing `firm_dropbox_oauth_states.state_hash` primary key.
- Expiry is checked with `pg_catalog.clock_timestamp()` inside PostgreSQL.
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

- Deno unit tests: PASSED in GitHub Actions.
- Isolated PostgreSQL migration, replay/expiry/origin and ACL integration checks: PASSED in GitHub Actions.
- A true simultaneous two-session PostgreSQL race and live Supabase concurrency test remain outstanding.
- No SQL execution, live Supabase modifications, deployment, merge, production configuration change, or tenant-origin redesign.
