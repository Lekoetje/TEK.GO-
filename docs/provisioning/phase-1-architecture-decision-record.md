# TEK.Go multi-firm SaaS architecture decision record — v1

Status: architecture selected and represented in feature-branch code artifacts; no new Supabase project, migration execution, Cloudflare deployment or production change has occurred.

## Decision 1 — Separate control plane and tenant data planes

- One dedicated Supabase project is the central control plane.
- Each law firm receives a completely independent Supabase project with its own database, Auth users, Storage bucket, RLS policies, Edge Functions and tenant secrets.
- The existing shared TEK Legal Chambers / Tender Market project remains a protected test/pitch environment. It is not repurposed as the control plane and is not used as a tenant template.
- The control plane stores firm registry, trusted origins, tenant project references, licensing/cost authorization, template releases, provisioning jobs, invitation state and platform audit. It does not store tenant case files or tenant service-role credentials.

## Decision 2 — Immutable master template releases

- The master tenant schema/configuration is maintained once in `supabase/tenant-template`.
- A reconstructed baseline is explicitly labelled reconstructed because the original 21 historical migration SQL sources remain unavailable.
- Each release is packaged with ordered migrations, Edge Function sources, tenant frontend files, configuration specifications and SHA-256 checksums.
- The release is uploaded to private Cloudflare R2 and registered in the control plane by exact version, manifest checksum, bundle checksum and object key.
- A release cannot be approved until the latest results for all ten required validation suites pass.

## Decision 3 — Trusted provisioning worker

- A Cloudflare Worker claims one job at a time with a short lease and compare-and-set state transitions.
- It verifies the exact canonical origin using a DNS TXT challenge before provisioning.
- It reconciles projects by deterministic job-derived name before creating anything, so a lost API response does not create duplicate projects.
- It downloads only the registered private R2 bundle, verifies the bundle/manifest/per-file checksums, creates or recovers the dedicated Supabase project, applies migrations in order, configures Auth/SMTP/Storage/Vault/Edge Functions, and verifies the resulting tenant.
- Database passwords, service keys, reminder HMACs and invitation raw tokens are encrypted with AES-256-GCM and stored in private Cloudflare KV. The control plane stores only a secret-bundle reference. No service key or database password is returned to a browser.
- The Worker is disabled by default. It requires explicit infrastructure configuration and a separate activation decision.

## Decision 4 — Tenant routing and origin trust

- The central control plane owns the canonical-origin registry.
- Every origin must be HTTPS, unique, owner-registered and DNS-verified.
- Browser requests cannot register or override trusted origins.
- The tenant frontend sends its current origin to the control-plane resolver; the resolver returns only the matching tenant's Supabase URL and publishable key.
- OAuth state includes a stable origin ID and is atomically consumed once.
- The transitional tenant Dropbox origin migration is single-origin hardened. Full Dropbox callback brokering and safe token handoff to independent tenant projects remain deferred; Dropbox is disabled in the v0.5.0 tenant UI.

## Decision 5 — First administrator onboarding

1. The platform owner creates a firm request, enters the designated administrator email, selects region/template and configures license/cost approval.
2. The owner enters the firm's canonical HTTPS origin and publishes the DNS TXT verification challenge.
3. The Worker verifies the origin, creates the independent Supabase project and installs the approved template.
4. The Worker initializes exactly one tenant firm identity and records its tenant-local UUID in the central project registry.
5. The Worker creates a one-time, expiring, firm/project/origin/email-bound invitation. The raw token is encrypted in KV and delivered by email; central and tenant databases store only its hash.
6. The invited administrator signs up in that tenant's Auth, verifies email, and consumes the invitation through an atomic tenant bootstrap RPC.
7. The Worker independently verifies the confirmed Auth email and active administrator membership in the tenant project, then activates the firm centrally.
8. Ordinary firm members remain subject to access-code signup and administrator approval.

## Decision 6 — Failure and recovery

- Provisioning steps are idempotent and resumable through a leased job state machine.
- Every transition revalidates firm status, active license, approved template release and current cost authorization.
- Partial projects are retained for reconciliation; they are never automatically deleted.
- Transient failures return to retryable state. Conflicting project identity, schema mismatch, secret loss or permanent authorization/configuration errors require manual review.
- First-admin invitation retries reuse the encrypted token bundle; if that bundle is lost while a central invitation exists, the job fails closed for manual recovery instead of silently issuing an untracked token.
- Firm suspension blocks new provisioning/admin-confirmation work and tenant routing without deleting data.

## Security boundaries

- Control-plane owner RPCs require platform-owner identity and AAL2.
- Only the control-plane service role and trusted Worker can claim jobs, register tenant resources, record validations and confirm first-admin activation.
- Tenant bootstrap invitation installation/status and Vault secret operations are service-role-only.
- Tenant RLS and Storage policies are independent in every tenant project.
- The browser receives publishable keys only.
- Secrets and tokens are never committed to GitHub or written into logs.

## Current implementation evidence

- Control-plane foundation migration and local PostgreSQL integration tests.
- Tenant reconstructed baseline and follow-up migrations.
- First-admin bootstrap, invitation installation, audit and Vault secret tests.
- Dropbox OAuth atomic-state and origin-binding Deno/SQL tests.
- Cloudflare provisioner Worker, management/control-plane API clients and security helper tests.
- GitHub Actions Deno tests, SQL integration tests, calendar function type check, JS syntax checks, module-load check and immutable tenant release ZIP build/integrity check.

## Explicitly not complete

- Dedicated control-plane Supabase project creation and migration application.
- First platform-owner Auth user bootstrap and TOTP AAL2 verification.
- Cloudflare R2/KV provisioning, Worker secrets and Worker deployment.
- Tenant frontend runtime configuration and canonical-domain routing.
- Real Supabase clean-tenant end-to-end provisioning, browser acceptance and two-tenant isolation tests.
- SMTP/Resend delivery verification, real cron/Vault verification and backup/restore drills.
- Dropbox callback broker and tenant token handoff.
- Live production/shared-project migration, deployment or cutover.

These are release gates, not reasons to weaken the architecture or reuse the protected shared project.
