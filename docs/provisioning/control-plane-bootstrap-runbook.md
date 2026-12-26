# Control-plane bootstrap and operations runbook

Status: prepared for the future dedicated control-plane Supabase project. The current shared test/pitch project is not the target.

## Before creating the control-plane project

1. Confirm the Supabase organization and region with the platform owner.
2. Confirm project creation price and active-project quota. Do not create the project if a paid resource quote has not been approved.
3. Create a dedicated Supabase project for the control plane. Do not reuse `uqmvyivngvmmdafwiyuy`.
4. Configure Auth email verification and an owner-only sign-in policy. All owner RPCs require JWT MFA assurance level `aal2`; the owner app enrolls/challenges TOTP and the database independently rejects `aal1` calls.
5. Add only the verified platform owner's Auth user ID to `control.platform_owners`.
6. Apply the control-plane foundation migration only after the clean project is healthy.
7. Seed a template release as `testing`; it must not be `approved` until a separate clean tenant has passed all template acceptance gates.
8. Keep the control-plane database URL and publishable key as public runtime configuration only. Keep its service-role/secret key and the Supabase Management API token in Cloudflare Worker secrets.

## Platform owner bootstrap

The migration deliberately does not hardcode an owner email or user UUID. After the owner signs up and verifies their email in the control-plane Auth project, an authorized database operator inserts that exact Auth user ID:

```sql
insert into control.platform_owners(user_id)
select id
from auth.users
where lower(email) = lower('<verified-owner-email>')
  and email_confirmed_at is not null
on conflict (user_id) do nothing;
```

Confirm exactly one intended owner row exists. Do not expose this table to browser roles.

## Cloudflare provisioning worker secrets

Required server-only values (names are proposed deployment bindings; do not commit values):

- `CONTROL_PLANE_SUPABASE_URL`
- `CONTROL_PLANE_SUPABASE_SECRET_KEY` (project-specific secret key)
- `SUPABASE_MANAGEMENT_TOKEN` (least-privilege Management API credential)
- `SUPABASE_ORGANIZATION_SLUG`
- `TENANT_SECRET_ENCRYPTION_KEY` (32-byte key for encrypting per-tenant secrets at rest)
- `TENANT_SECRET_STORE` (private KV/R2 binding for encrypted tenant-specific credentials)

The worker must never return or log any of these values. The owner browser app uses only the public control-plane URL and publishable key. A tenant's service-role/secret API key and database password must be encrypted before storage; the control-plane SQL tables hold only a secret-bundle reference. The browser receives only a tenant project URL and publishable key.

## Provisioning execution order

1. Owner submits firm name, unique slug, designated administrator email, region, canonical HTTPS origin, approved template version, and an idempotency key.
2. Owner publishes the one-time DNS TXT challenge returned by the owner RPC at `_tekgo-verify.<canonical-host>`. The worker verifies the exact TXT value and calls the service-role-only `mark_tenant_origin_verified` RPC. The challenge is stored hashed and is never returned by firm-list RPCs.
3. Owner authorizes the upstream infrastructure cost/plan shown for the exact project configuration. A missing/expired cost approval blocks the job; zero-cost quotes require an explicit confirmation in the owner UI.
4. Worker claims a job using `claim_provisioning_job` and a short lease. Claiming requires a valid trial/license and a current cost quote; paid quotes require exact-amount owner approval.
5. Worker checks for an already-created project carrying the same unique job identifier before attempting project creation again.
6. Worker creates the independent Supabase project and waits until its database/Auth/Storage services are healthy.
7. Worker creates a publishable key and a server-only secret key, encrypts all secret values, and writes the project reference/config metadata.
8. Worker applies only an approved, checksummed tenant template release, in ordered migration batches.
9. Worker configures Auth, private Storage, Edge Functions, per-tenant secrets, and cron schedules from the release manifest.
10. Worker runs smoke, RLS, Storage, OAuth, backup, restore, and first-admin checks.
11. Worker creates a one-time tenant-bound administrator invitation, storing only token hashes centrally and in the tenant project.
12. The invited administrator verifies their email and completes the tenant-side atomic first-admin bootstrap. The one-time invitation token temporarily permits route resolution while the firm is still provisioning.
13. Worker verifies the tenant bootstrap result, confirms it centrally, and only then marks the firm active. The normal tenant route then resolves without an invitation token.

## Recovery rules

- A job is never deleted because an API call timed out.
- Before retrying project creation, search for the project associated with the same job ID.
- A partially applied migration is reconciled using the tenant's migration ledger and checksums.
- A failed security check blocks invitations and activation.
- A failed invitation email can be safely resent after revoking the old token.
- Suspension disables route lookup and tenant access; it never deletes tenant data.
- No production deploy, merge, or migration against the existing shared test/pitch project is part of this runbook.

## Current blockers

- The control-plane migration and tenant first-admin migration are artifacts only.
- No dedicated control-plane Supabase project has been created.
- No Management API token, Cloudflare secret bindings, or encrypted tenant secret store have been configured.
- No complete clean tenant release is approved.
- The existing root `index.html` remains the protected shared test/pitch app; `tenant.html` is the separate tenant-only entry and is not yet deployed.
