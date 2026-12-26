# TEK.Go tenant upgrade contract — v1

Status: design and release gate only. No tenant upgrade job runner or backup service is deployed. Upgrades are blocked until real backup and restore acceptance passes.

## Core rule

A master release is built and validated once. A tenant is upgraded only from its recorded current version to a later approved version, using the exact immutable bundle registered in the control plane. No tenant is upgraded from a mutable branch or an unverified ZIP.

## Preconditions

An upgrade request must be rejected unless all conditions hold:

- The firm is active and its license is active.
- The tenant project is healthy and its project reference matches the central registry.
- The current tenant template version is known and older than the requested approved release.
- No other provisioning, suspension or upgrade job is active for that firm.
- The target release is approved and its manifest, bundle and per-file hashes verify.
- A full backup exists for the exact tenant project, including database, Storage objects and required configuration/secrets.
- The backup has a recorded restore test that succeeded within the configured freshness window.
- The tenant has an agreed maintenance window and a rollback contact.

No default backup freshness window, RPO, RTO or retention duration is assumed; these must be set by the platform owner before production rollout.

## Required upgrade sequence

1. Claim the firm upgrade with a bounded worker lease and idempotency key.
2. Revalidate firm status, license, source version, target approval, project reference and backup restore evidence.
3. Put the tenant into maintenance/read-only mode using a tenant-scoped control.
4. Capture a final pre-upgrade backup and verify its checksum/restore evidence.
5. Download the exact approved release from private R2 and verify bundle, manifest and file checksums.
6. Compare migration ledger with the target release; reject missing, edited, out-of-order or destructive migrations.
7. Apply only forward, additive, versioned migrations in a transaction where possible. Each migration records a checksum and completion result.
8. Deploy compatible Edge Functions and apply reviewed Auth, Storage and cron configuration.
9. Run tenant health checks, RLS/Storage isolation checks, Auth checks and application smoke tests.
10. Update the tenant's template version only after all checks pass.
11. Exit maintenance mode and notify the firm's administrator.
12. Record an immutable audit event and retain pre-upgrade backup evidence.

## Failure and rollback

- A failure before any schema change may be retried after reconciliation.
- A failure after schema changes must not attempt guessed down-migrations.
- Restore the verified pre-upgrade database and Storage backup into the same tenant project or a controlled replacement project, then verify before routing traffic.
- If restore is unavailable or fails, keep the tenant in maintenance mode and require manual review.
- Never roll back by pointing one firm's frontend at another firm's project.
- Preserve the failed job, logs, migration checksums and backup references for audit.

## Release compatibility

- Every release declares a minimum platform version and supported source-version range.
- Breaking schema changes require an explicit migration plan and staged pilot.
- The platform owner upgrades one internal/pilot tenant first, verifies it, then approves a staged rollout.
- Tenant-specific customizations must be configuration data or reviewed extensions; they must not silently fork the master template.

## Not implemented yet

- A real database + Storage backup engine and restore verifier.
- A backup snapshot registry with cryptographic evidence.
- Tenant maintenance/read-only control for upgrades.
- Upgrade job table, lease worker and migration runner.
- Real staged-upgrade and rollback drills.

Until those components and tests exist, the owner dashboard must not expose an executable tenant-upgrade action.
