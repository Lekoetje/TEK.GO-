# Tenant provisioning state machine — v1

Status: implemented as control-plane SQL and a disabled-by-default Cloudflare Worker artifact; no control-plane or tenant projects have been created and the Worker is not deployed.

## State graph

```text
REQUESTED
  → CLAIMED
  → PROJECT_CREATING
  → PROJECT_READY
  → TEMPLATE_INSTALLING
  → CONFIGURING
  → VERIFYING
  → AWAITING_ADMIN
  → ACTIVE

Any nonterminal state may transition to RETRYABLE_FAILED or MANUAL_REVIEW.
RETRYABLE_FAILED → CLAIMED after a valid lease is acquired; the worker replays idempotent steps and reconciles existing resources.
Any active tenant → SUSPENDED (access policy is enforced in the tenant and control plane).
SUSPENDED → ACTIVE only after subscription and health checks pass.
```

## Step contracts

| Step | Preconditions | Idempotent operation | Success evidence |
|---|---|---|---|
| Claim/validate | owner authorization; firm/email/license/cost quote/release/origin valid | claim job with a bounded lease; verify exact DNS TXT challenge | lease token + verified origin |
| Create project | organization and region approved; cost approved | find existing project by job tag before create | unique project ref |
| Wait ready | project ref exists | poll project status with bounded backoff | ACTIVE_HEALTHY |
| Install template | exact approved release bundle and checksum exist | download from private R2; verify bundle/manifest/per-file SHA-256; apply ordered migrations; initialize tenant firm and register its tenant UUID centrally | migration ledger and central tenant-firm mapping match release |
| Configure | project healthy; encrypted secret bundle available | set Auth/SMTP, private Storage, Vault HMAC, and calendar Edge Function; Dropbox remains disabled | configuration readback; never log secret values |
| Verify | all prior steps complete | run repeatable smoke/security checks | signed verification report |
| Invite admin | tenant verified; no active admin exists; firm still provisioning | create central invitation and mirror its hash to tenant using service-only RPC; send invitation with retry-safe encrypted token bundle | invitation state + delivery result |
| Activate | tenant reports consumed invitation, confirmed email and active admin membership | worker confirms the same token hash/user/email centrally; compare-and-set from AWAITING_ADMIN | active admin + ACTIVE status in both control plane and tenant |

## Safety and concurrency

- `idempotency_key` is unique and stable for the same owner request.
- Only one worker may hold a lease for a job at a time; leases expire and can be reclaimed.
- Every state change uses compare-and-set against the expected prior state and revalidates firm status, license, approved release and cost authorization.
- The central project registry stores the tenant-local firm UUID; service keys and DB passwords remain encrypted in Cloudflare KV and never enter the browser or control-plane database.
- The job event log is append-only.
- Secrets are fetched only at the step that needs them and are never copied into job payloads or logs.
- Project creation must first search for a project tagged with the same provisioning job. Never create a second project simply because a prior API response timed out.
- A failed migration stops later steps. The worker records the migration name, safe error code, and project ref, not credentials or raw secret-bearing SQL output.
- Retry policy distinguishes transient errors (network, project starting, rate limit) from permanent errors (invalid organization, unsupported region, schema checksum mismatch).
- Manual review is required for an unknown project state, partial migration failure, conflicting project identity, or failed rollback.
- Do not auto-delete failed projects. Retain and reconcile them.

## First administrator

- The invited email is normalized and stored in the central control plane.
- The invitation token hash is stored centrally and in the tenant database; the raw token exists only in an encrypted Cloudflare KV bundle and the delivered email.
- The invitation is random, one-use, expiring, and bound to firm/project/origin/email.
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
