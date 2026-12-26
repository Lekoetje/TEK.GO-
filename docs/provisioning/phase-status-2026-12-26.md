# TEK.Go multi-firm SaaS phase status — 26 December 2026

This is the project-owner status record for the 11-phase delivery map. Code and local automated tests are not equivalent to a real cloud deployment or production acceptance.

## Phase status

| Phase | Scope | Status |
|---|---|---|
| 0 | Master template recovery | **Partially complete.** Reconstructed tenant baseline and follow-up migrations exist; local PostgreSQL/Deno tests pass. Original 21 migration SQL sources remain 0/21; no clean real Supabase tenant install has been run. |
| 1 | Final architecture | **Architecture selected and documented.** Separate control plane, independent tenant projects, trusted origin registry, immutable releases, leased provisioning and first-admin bootstrap are documented and represented in code. |
| 2 | Master application preparation | **Code candidate prepared.** Separate tenant frontend and control-plane app exist; tenant runtime config is blank pending dedicated infrastructure. Dropbox is intentionally disabled. |
| 3 | Central owner control centre | **Code candidate prepared.** Owner UI, MFA/AAL2 flow, firm/license/cost/release management, ZAR-denominated license price controls, checksum-bound CI validation reporting and control-plane migrations exist; no dedicated project or browser acceptance yet. |
| 4 | Automatic firm provisioning | **Worker implementation prepared.** Supabase Management API, R2 release verification, KV-encrypted secret storage, migration application and tenant checks are implemented; Worker is disabled and undeployed. |
| 5 | First administrator onboarding | **Implementation and local tests pass.** One-time invitation, verified-email bootstrap, tenant audit and central activation are implemented; live email/Auth flow not tested. |
| 6 | Independent firm deployments | **Not accepted.** No real tenant project has been provisioned; tenant domains and two-tenant isolation tests remain outstanding. |
| 7 | Master versioning and upgrades | **Release versioning implemented; tenant upgrades not implemented.** Immutable bundle, checksums and ten-suite approval gate exist; a backup-gated upgrade contract is documented. Upgrade orchestration remains blocked until backup/restore is proven. |
| 8 | Security, backups and recovery | **Partially complete.** RLS/bootstrap/OAuth/origin/HMAC controls and local tests exist; backup/restore and upgrade safety contracts are documented. Dropbox callback broker, real tenant backup/restore engine, real cron/Vault and live recovery drills remain outstanding. |
| 9 | Safe demo migration | **Not started.** The existing shared test/pitch project and its two firms remain untouched. Migration requires a separately reviewed export/restore and cutover plan. |
| 10 | Testing and QA | **Local CI passed.** Deno unit tests, PostgreSQL integration tests, calendar Edge Function type check, JS syntax checks, provisioner module loading and tenant release ZIP build/integrity passed. Real Supabase, browser, email, cross-tenant and restore acceptance remain outstanding. |
| 11 | Pilot and commercial release | **Not started.** No firm pilot, customer billing, production domain or commercial acceptance. |

## Verified repository/CI evidence

- Target repository: Lekoetje/TEK.GO-
- Work branch: feat/owner-dashboard-navigation
- Production/shared project remains protected; no merge, production deploy, live migration or live secret change was performed.
- Tenant release candidate: 0.5.0.
- Latest full validation: GitHub Actions run **358** passed the reconstructed/control-plane SQL checks, clean tenant migration/integration tests, Deno/Node security tests, calendar function type checking, provisioner module loading and immutable release ZIP build/integrity.
- Optional reporting of local suites into the control plane was skipped because no dedicated control-plane credentials/project are configured; the ten-suite release approval gate remains closed.
- The control-plane and tenant migrations are artifacts only; neither has been applied to a cloud project. CI applies them only to ephemeral PostgreSQL containers.

## Remaining infrastructure and owner-controlled gates

1. Confirm the Supabase organization and current plan/project quota. Project creation can incur charges; the existing shared project must not be reused as the control plane.
2. Create the dedicated control-plane project, apply the reviewed migration, configure Auth/SMTP, create the verified owner Auth user, run the one-time UUID bootstrap SQL, and verify TOTP AAL2.
3. Configure the control-plane frontend URL/key, tenant frontend URL/key and canonical domains.
4. Create a private Cloudflare R2 bucket and KV namespace; configure the least-privilege R2 upload token, Supabase Management API token, organization slug, Worker encryption key, SMTP and Resend secrets.
5. Deploy the new provisioner Worker with provisioning still disabled until release approval and infrastructure verification.
6. Upload and register tenant release 0.5.0; record all ten required validation suites and approve only when all are passed for the exact release checksums.
7. Provision one real disposable tenant, verify email/Auth/Storage/cron/Edge Functions and first-admin activation, then provision a second tenant and run cross-tenant RLS/Storage tests.
8. Implement and test the Dropbox OAuth callback broker and tenant token handoff before enabling Dropbox.
9. Perform real database/Storage backup and restore drills. Only then implement/enable tenant upgrade orchestration.
10. Prepare a separate, reviewed migration plan for the shared test/pitch firm and Tender Market. Do not move or delete their data until backups and restore are proven.
11. Complete browser acceptance, pilot, licensing/payment decisions and commercial release.

## Known deliberate limitations

- The original historical migration SQL source files remain unrecovered. The reconstructed baseline is not misrepresented as the original migration chain.
- The tenant UI has Dropbox backup disabled pending a secure multi-tenant OAuth callback broker.
- The Worker is disabled by default and no cloud resources were created by this work session.
- ZAR license price fields and owner controls are implemented, but actual plan amounts and payment-gateway integration have not been configured; upstream Supabase infrastructure cost quotes remain separate from customer license pricing.
- The existing live Dropbox v13 and calendar deployments were not changed.
