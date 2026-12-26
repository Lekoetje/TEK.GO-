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
