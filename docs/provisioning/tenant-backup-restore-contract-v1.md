# TEK.Go tenant backup and restore contract — v1

Status: required security contract; no real backup engine or restore drill is implemented. Dropbox remains disabled. Private Cloudflare R2 is the intended off-site artifact store, subject to account/retention/cost approval.

## Backup scope

A complete tenant recovery set must include:

1. PostgreSQL database backup with schema, tenant rows, RLS policies, grants, functions, triggers, indexes and migration ledger.
2. Every private Storage object, with bucket/path, byte size, MIME type and SHA-256 manifest.
3. Tenant Auth configuration and a verified account-recovery procedure. Do not assume password hashes or MFA factors can be safely transplanted between projects; users may need verified re-invitation/reset.
4. Edge Function source versions, deployment settings and required runtime configuration.
5. Cron schedules and Vault secret references/values, with secret values encrypted separately.
6. Tenant project reference, canonical origin, template version and release checksums.
7. An encrypted copy of the tenant secret bundle needed to restore service-role/API keys and database access, never stored in plaintext.

## Storage and encryption

- Store backups in a private R2 bucket with firm/project/date-scoped object keys.
- Encrypt backup archives and secret bundles with authenticated encryption (AES-256-GCM or a separately reviewed envelope-encryption design).
- Keep encryption keys outside the backup bucket and outside the database being backed up.
- Use unique nonces/IVs, authenticated metadata and versioned key identifiers.
- Do not log database URLs, service keys, passwords, OAuth tokens, invitation tokens or plaintext Vault values.
- Each backup manifest records tenant ID, project reference, template version, capture time, object counts, byte totals, per-object hashes, database dump hash, encrypted bundle hash and tool version.

## Frequency, retention and recovery objectives

The platform owner must approve:
- Recovery Point Objective (RPO).
- Recovery Time Objective (RTO).
- Daily/weekly/monthly backup frequency.
- Retention periods and legal hold policy.
- Maximum backup storage budget per firm.
- Whether Supabase-managed PITR is enabled and affordable for each tenant.

No numeric RPO/RTO or retention period is assumed in this contract.

## Restore verification

A backup is not considered verified merely because upload succeeded. A restore test must:

1. Restore the database into an isolated disposable project.
2. Restore Storage objects and compare every object count, byte total and SHA-256.
3. Reapply or verify Auth, Storage, RLS, Edge Function, cron and Vault configuration.
4. Confirm the tenant-local firm identity, membership and administrator access.
5. Run RLS and Storage cross-tenant denial tests.
6. Run calendar HMAC and reminder smoke tests with controlled recipients.
7. Confirm the restored project can serve the tenant app using only its own project URL and publishable key.
8. Produce a signed/hash-bound restore report and record pass/fail in the central control plane.

Only a restore-tested backup can satisfy the precondition for a tenant upgrade or destructive migration.

## Isolation and access

- Every backup is bound to one tenant project and one firm.
- The backup worker receives access only to the target tenant's secrets and data.
- Platform-owner UI never displays secret values.
- Restore operators must be platform-owner authorized and all operations audited.
- A restore must never import one firm's rows or objects into another firm's project.

## Failure handling

- Incomplete backups are marked failed and cannot be used for upgrades.
- A missing encryption key, checksum mismatch, missing Storage object or failed restore test blocks recovery acceptance.
- Never delete the last known-good restore-tested backup when a new backup fails.
- Keep failed restore environments isolated; do not route users to them.

## Not implemented

- Backup capture service and schedule.
- Encrypted database/Storage archive format and R2 upload.
- Auth recovery/export strategy validated against real Supabase.
- Backup inventory and snapshot registry in the control plane.
- Restore verifier and signed report.
- Retention, RPO/RTO and cost decisions.
- Real tenant backup/restore drill.

Until these are complete, the system must not claim disaster-recovery readiness or permit tenant upgrades.
