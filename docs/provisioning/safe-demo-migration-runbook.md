# Safe migration plan for the existing TEK.Go test/pitch firms

Status: planning artifact only. No source data, files, users, database rows, credentials or live configuration have been changed.

## Scope

The existing shared test/pitch Supabase project contains two firms: TEK Legal Chambers and Tender Market. The target architecture gives each firm its own independent Supabase project. The shared source remains protected until both target environments pass acceptance and the project owner explicitly approves cutover.

## Non-negotiable safeguards

- Never repurpose the shared source project as the control plane or as a tenant project.
- Never delete, suspend, rename or modify either source firm during preparation.
- Never copy service-role keys, database passwords, Dropbox refresh tokens or other secrets into migration files, GitHub or browser code.
- Do not migrate until the tenant template is approved, a real backup/restore drill has passed, and target projects are funded/created.
- Preserve source backups and export manifests until the owner signs off after the rollback window.
- Treat the two firms as separate migrations; never mix their rows or Storage objects.

## Stage 1 — Read-only inventory and freeze plan

For each source firm, capture:

- Firm ID, slug, active status, member roster, roles and invitation/access-code state.
- Counts and checksums for case records, documents, calendar events, activity logs and reminder state.
- Storage bucket object count, byte total, MIME type, path, firm ownership and SHA-256 per object.
- Auth user IDs, normalized emails, verified status and membership mapping. Do not export password hashes for direct import.
- Dropbox connection metadata and backup history, without exporting plaintext access/refresh tokens.
- Edge Function settings, cron jobs, Vault secret names and required integrations.
- Exact schema, policies, triggers, indexes, grants and migration ledger at freeze time.

A write freeze and final delta capture must be scheduled for each firm separately. Read-only inventory is not permission to freeze or change the live source.

## Stage 2 — Prepare independent targets

For each firm:

1. Obtain explicit infrastructure cost approval and create a separate Supabase project.
2. Register a distinct canonical origin and verify its DNS challenge.
3. Apply the approved tenant release to an empty project.
4. Initialize the tenant-local firm identity and verify all RLS/Storage policies.
5. Configure Auth/SMTP, calendar reminders and per-tenant secrets.
6. Invite the firm's designated administrator through the new first-admin flow.
7. Do not import case data until the empty tenant passes clean-install and security smoke tests.

## Stage 3 — Data and file transfer

- Produce a source export manifest for each firm with table counts, row counts, object paths, sizes and checksums.
- Export only rows whose source firm ID matches that firm's mapping.
- Transform source firm IDs and any tenant-specific foreign keys to the new tenant-local firm ID; preserve original IDs in a migration mapping table where useful for audit.
- Transfer Storage objects into the target private bucket using a firm-specific prefix and verify SHA-256 after upload.
- Reconcile missing, duplicate, mismatched and unsupported files before allowing writes.
- Import calendar events and reminder configuration without triggering duplicate reminder deliveries.
- Preserve activity/audit history as historical records; do not fabricate new actor identities.
- Recreate Auth users through verified invitations/password reset. Never copy plaintext passwords or assume Auth user IDs can be reused across independent projects.

## Stage 4 — Integrations and security verification

- Each firm's Dropbox connection must be re-authorized independently after the approved OAuth callback broker is ready. Do not copy encrypted token blobs across projects.
- Verify calendar HMAC secret and cron configuration independently per target.
- Test each user role, active/suspended firm behavior, direct REST access, RPC authorization, file upload/download/delete and cross-tenant denial.
- Verify every imported document by checksum and record any unsupported Office upload limitations.
- Verify reminder delivery without sending duplicates to real users; use a controlled test recipient first.

## Stage 5 — Cutover and rollback

1. Obtain owner approval for a firm-specific write freeze.
2. Capture final delta export and apply it to that target.
3. Run a signed acceptance checklist with source/target counts and checksums.
4. Switch that firm's canonical origin only after target admin sign-off.
5. Keep the source firm read-only and recoverable during the agreed rollback window.
6. If any acceptance check fails, restore routing to the source and reconcile any target-side writes before retrying.
7. Do not delete source data until the owner explicitly accepts the migration and the rollback window expires.

## Acceptance evidence required

- Source and target row-count reconciliation by table.
- Storage object count/bytes/checksum reconciliation.
- Verified Auth invitations and active administrator.
- Passing RLS and Storage isolation tests for both firms independently.
- Calendar reminder and backup/restore tests.
- Owner and firm administrator sign-off.
- A tested rollback procedure.

## Current blockers

- No real independent tenant projects exist yet.
- No approved real-Supabase backup/restore drill has been completed.
- Dropbox callback broker remains incomplete and Dropbox is disabled in the tenant candidate.
- No migration export/import or source write freeze has been authorized.
- This plan must be reviewed and approved before any source or target data mutation.
