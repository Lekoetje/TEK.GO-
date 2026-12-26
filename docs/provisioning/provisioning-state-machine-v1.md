# Tenant provisioning state machine — v1

Status: implementation specification; no projects are created by this document.

## State graph

```text
REQUESTED
  → VALIDATING
  → PROJECT_CREATING
  → PROJECT_READY
  → TEMPLATE_INSTALLING
  → CONFIGURING
  → VERIFYING
  → AWAITING_ADMIN
  → ACTIVE

Any nonterminal state may transition to RETRYABLE_FAILED or MANUAL_REVIEW.
RETRYABLE_FAILED → the last verified step after an operator/system retry.
Any active tenant → SUSPENDED (access policy is enforced in the tenant and control plane).
SUSPENDED → ACTIVE only after subscription and health checks pass.
```

## Step contracts

| Step | Preconditions | Idempotent operation | Success evidence |
|---|---|---|---|
| Validate | owner authorization; firm/email/license valid | normalize and reserve firm slug; create idempotency key | validation record |
| Create project | organization and region approved; cost approved | find existing project by job tag before create | unique project ref |
| Wait ready | project ref exists | poll project status with bounded backoff | ACTIVE_HEALTHY |
| Install template | exact release manifest exists | apply migrations in order; record each version/checksum | migration ledger matches manifest |
| Configure | project healthy; secrets available | set bucket, Auth, Edge Function, cron settings | config checksums/metadata; never log secret values |
| Verify | all prior steps complete | run repeatable smoke/security checks | signed verification report |
| Invite admin | tenant verified; no admin exists | create one-time tenant-bound invite; send once | invitation state + delivery result |
| Activate | invite consumed; email confirmed; first admin created | compare-and-set from AWAITING_ADMIN | active admin + ACTIVE status |

## Safety and concurrency

- `idempotency_key` is unique and stable for the same owner request.
- Only one worker may hold a lease for a job at a time; leases expire and can be reclaimed.
- Every state change uses compare-and-set against the expected prior state.
- The job event log is append-only.
- Secrets are fetched only at the step that needs them and are never copied into job payloads or logs.
- Project creation must first search for a project tagged with the same provisioning job. Never create a second project simply because a prior API response timed out.
- A failed migration stops later steps. The worker records the migration name, safe error code, and project ref, not credentials or raw secret-bearing SQL output.
- Retry policy distinguishes transient errors (network, project starting, rate limit) from permanent errors (invalid organization, unsupported region, schema checksum mismatch).
- Manual review is required for an unknown project state, partial migration failure, conflicting project identity, or failed rollback.
- Do not auto-delete failed projects. Retain and reconcile them.

## First administrator

- The invited email is normalized and stored in the central control plane.
- The invitation token is stored only as a hash, is random, one-use, expiring, and bound to firm/project/origin/email.
- The tenant Auth account must have `email_confirmed_at IS NOT NULL`.
- A transaction locks the tenant firm bootstrap row, verifies that no active administrator exists, inserts the initial membership as active admin, and writes an audit event atomically.
- A concurrent second bootstrap attempt must fail without creating a second initial admin.
- Ordinary signup remains inactive until the invitation/approval rules complete.
- The first-admin flow never accepts a user ID, firm ID, role, or origin from the browser as authority; the server derives them from the verified invitation.

## Compensation and recovery

- If project creation succeeds but the response is lost, reconcile by job tag before retry.
- If migrations partially apply, read the migration ledger and resume only missing ordered migrations.
- If configuration fails, keep the project in a non-active state and retry only configuration.
- If security verification fails, block admin invitation and mark MANUAL_REVIEW.
- If invitation delivery fails, keep the tenant AWAITING_ADMIN and permit safe resend with the same pending invitation or a rotated token.
- If an invited administrator never completes onboarding, expiry does not activate the tenant; owner may issue a new invitation.
- Suspension disables tenant access through trusted server policy and tenant-side enforcement; it does not delete data or cancel backups.

## Required automated tests

- duplicate owner request with same idempotency key;
- two concurrent project-creation workers;
- project API timeout after resource creation;
- project startup delay and terminal startup failure;
- migration replay and checksum mismatch;
- partial migration failure and retry;
- secrets absent, malformed, or accidentally logged;
- unverified canonical origin;
- invalid/expired/replayed invitation;
- unverified email;
- two concurrent first-admin attempts;
- admin invitation delivery failure and resend;
- suspended tenant routing and direct tenant API access;
- recovery after worker lease expiry.
