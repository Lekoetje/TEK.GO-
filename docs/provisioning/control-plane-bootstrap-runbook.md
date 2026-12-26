# Control-plane bootstrap and operations runbook

Status: prepared for the future dedicated control-plane Supabase project. The current shared test/pitch project is not the target.

## Before creating the control-plane project

1. Confirm the Supabase organization and region with the platform owner.
2. Confirm project creation price and active-project quota. Do not create the project if a paid resource quote has not been approved.
3. Create a dedicated Supabase project for the control plane. Do not reuse `uqmvyivngvmmdafwiyuy`.
4. Apply the Auth/MFA policy in supabase/control-plane/config/auth-config-spec.json; require email verification, TOTP and AAL2 for owner RPCs. The database independently rejects aal1 calls.
5. Create and verify the designated platform-owner Auth user, then run docs/provisioning/bootstrap-first-platform-owner.sql after replacing its UUID placeholder with the exact verified Auth user ID. Do not bootstrap by email lookup or expose a browser-callable owner-grant RPC.
6. Apply the control-plane migrations in timestamp order only after the clean project is healthy: 20261226000000_control_plane_foundation.sql, 20261227000000_tenant_license_pricing_zar.sql, then 20261228000000_service_release_validation_context.sql.
7. Deploy the control-plane frontend with apps/control-plane/runtime-config.js populated using only the project URL and publishable key. Browser-test login and TOTP AAL2 before creating firms.
8. Seed a template release as testing; it must not be approved until all ten required validation suites pass for that exact version/checksum.
9. Keep the control-plane database URL and publishable key as public runtime configuration only. Keep its service-role/secret key and the Supabase Management API token in Cloudflare Worker secrets.

## Platform owner bootstrap

Use the one-time privileged script at docs/provisioning/bootstrap-first-platform-owner.sql. It requires the exact UUID of an already-created, email-verified Auth user and inserts only that identity into control.platform_owners. It must be run as postgres in the dedicated control-plane SQL Editor. Never use an email lookup, browser RPC, public signup or client-supplied UUID to grant platform-owner privileges.

After bootstrap, the owner must enroll and verify TOTP and confirm AAL2 before accessing owner RPCs. The Auth policy is specified in supabase/control-plane/config/auth-config-spec.json.

## Customer license pricing

The control plane stores customer license pricing separately from upstream Supabase infrastructure cost quotes. The owner dashboard supports ZAR prices with monthly, annual or one-time intervals. No price amount is preselected; the platform owner must set the actual plan amount. Payment-gateway collection and automated payment reconciliation are not implemented yet.

## Cloudflare provisioning worker secrets

Required server-only values (names are proposed deployment bindings; do not commit values):

- `CONTROL_PLANE_SUPABASE_URL`
- `CONTROL_PLANE_SUPABASE_SECRET_KEY` (project-specific secret key)
- `SUPABASE_MANAGEMENT_TOKEN` (least-privilege Management API credential)
- `SUPABASE_ORGANIZATION_SLUG`
- `TENANT_SECRET_ENCRYPTION_KEY` (32-byte key for encrypting per-tenant secrets at rest)
- `TENANT_SECRET_STORE` (private Cloudflare KV namespace for encrypted tenant-specific credentials)
- `TEMPLATE_BUCKET` (private Cloudflare R2 bucket containing immutable, checksummed tenant release bundles)
- `PROVISIONING_ENABLED` (must remain `false` until all infrastructure and release gates are approved)
- `RESEND_API_KEY` and `MAIL_FROM` (invitation delivery)
- `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_SENDER_EMAIL`, `SMTP_SENDER_NAME` (tenant Supabase Auth email delivery)

The worker must never return or log any of these values. The owner browser app uses only the public control-plane URL and publishable key. A tenant's service-role/secret API key and database password must be encrypted before storage; the control-plane SQL tables hold only a secret-bundle reference. The browser receives only a tenant project URL and publishable key.

The manual GitHub release workflow builds the immutable ZIP. It uploads to the private R2 bucket only when repository secrets CLOUDFLARE_API_TOKEN, CLOUDFLARE_ACCOUNT_ID and TEMPLATE_BUCKET are configured; otherwise it leaves a downloadable CI artifact and does not publish. Use an R2-scoped write token, not an account-wide token. The security CI can record the five local suites (Deno, tenant-app syntax, schema SQL, tenant bootstrap and OAuth state) only when repository secrets CONTROL_PLANE_SUPABASE_URL and CONTROL_PLANE_SUPABASE_SECRET_KEY are configured and the exact version/checksum is registered as testing. It verifies both manifest and bundle SHA-256 values. Real clean-project, Auth, Storage, Edge Function runtime and backup/restore suites remain separate and must not be marked passed by local CI.

## Provisioning execution order

1. Owner submits firm name, unique slug, designated administrator email, region, canonical HTTPS origin, approved template version, and an idempotency key.
2. Owner publishes the one-time DNS TXT challenge returned by the owner RPC at `_tekgo-verify.<canonical-host>`. The worker verifies the exact TXT value and calls the service-role-only `mark_tenant_origin_verified` RPC. The challenge is stored hashed and is never returned by firm-list RPCs.
3. Owner authorizes the upstream infrastructure cost/plan shown for the exact project configuration. A missing/expired cost approval blocks the job; zero-cost quotes require an explicit confirmation in the owner UI.
4. Worker claims a job using `claim_provisioning_job` and a short lease. Claiming requires a valid trial/license and a current cost quote; paid quotes require exact-amount owner approval.
5. Worker checks for an already-created project carrying the same unique job identifier before attempting project creation again.
6. Worker creates the independent Supabase project and waits until its database/Auth/Storage services are healthy.
7. Worker creates or retrieves a publishable key and a server-only key. For the calendar Edge Function gateway it uses a legacy anon JWT when available; otherwise it uses the modern publishable key and deploys the function with `verify_jwt=false`, relying on the timestamped HMAC verifier as the application-level gate. The server-only secret key is used separately for privileged REST/RPC calls and is sent only in the `apikey` header, never as a bearer JWT. All secret values are encrypted before KV storage; the central registry stores only a secret-bundle reference.
8. Worker applies only an approved, checksummed tenant template release, in ordered migration batches.
9. Worker configures Auth/SMTP and private Storage, deploys the calendar Edge Function, then populates the per-tenant Vault project URL, gateway key and HMAC secret last. This ensures the cron job cannot reach an endpoint before the function is deployed. It reads back Auth, Storage, tenant-firm, join-code-column and deployed-function configuration. Dropbox backup remains disabled until the OAuth callback broker is implemented.
10. Release approval must already have all ten validation suites passed for the exact immutable release. The Worker then runs tenant-specific provisioning smoke checks; two-tenant RLS isolation, OAuth callback, backup and restore acceptance remain separate pre-release/pilot gates and are not falsely represented as completed by the Worker.
11. Worker creates a one-time tenant-bound administrator invitation, storing only token hashes centrally and in the tenant project. The tenant-local firm UUID is registered in the central project registry.
12. The invited administrator verifies their email and completes the tenant-side atomic first-admin bootstrap. The one-time invitation token temporarily permits route resolution while the firm is still provisioning.
13. Worker verifies the tenant bootstrap result, confirms it centrally, and only then marks the firm active. The normal tenant route then resolves without an invitation token.

## Recovery rules

- A job is never deleted because an API call timed out.
- Before retrying project creation, search for the project associated with the same job ID.
- A partially applied migration is reconciled using the tenant's migration ledger and checksums.
- A failed security check blocks invitations and activation.
- A failed invitation email is retried through a leased active provisioning job using the same encrypted token bundle and idempotency key; no new raw token is generated on every retry.
- Suspension disables route lookup and tenant access; it never deletes tenant data.
- No production deploy, merge, or migration against the existing shared test/pitch project is part of this runbook.

## Current blockers

- The control-plane migration and tenant first-admin migration are artifacts only.
- No dedicated control-plane Supabase project has been created.
- No Management API token, Cloudflare secret bindings, or encrypted tenant secret store have been configured.
- Release 0.5.0 is a tested candidate bundle, not an approved real-Supabase release; Dropbox is intentionally disabled.
- The Cloudflare Worker, private R2 bucket, KV namespace and required secrets are not configured; PROVISIONING_ENABLED remains false.
- The control-plane and tenant runtime-config files are intentionally empty until their dedicated projects and canonical domains are established.
- The existing root index.html remains the protected shared test/pitch app; tenant.html is the separate tenant-only entry and is not yet deployed.
