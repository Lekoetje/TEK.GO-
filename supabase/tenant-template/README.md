# TEK.Go tenant template

This directory is the reproducible tenant database/configuration baseline for new independent firm projects.

## Important provenance

- `20261226000000_reconstructed_tenant_baseline.sql` is a reconstructed current-state baseline from read-only schema inventory of the TEK.Go test/pitch project. It is **not** the original 21-migration history.
- The original 21 applied migration SQL source files have not been recovered. Do not rename this reconstructed baseline as historical source.
- Apply these migrations only to a new, empty tenant project. Never execute them against the existing shared test/pitch project.

## Migration order

1. `20261225990000_enable_tenant_prerequisite_extensions.sql` — enable pg_cron and pg_net before the baseline.
2. `20261226000000_reconstructed_tenant_baseline.sql` — tenant tables, functions, triggers, RLS, grants, indexes, storage and scheduled-job foundation.
3. `20261226020000_atomic_dropbox_oauth_state_consumption.sql` — single-use atomic OAuth-state consumption.
4. `20261226030000_bind_dropbox_oauth_state_to_origin.sql` — transitional single-origin binding.
5. `20261226120000_first_admin_invitation.sql` — one-time first-administrator bootstrap, service-only invitation installation and audit.
6. `20261229000000_calendar_cron_vault_configuration.sql` — service-only provisioning/rotation of the three per-tenant calendar cron Vault secrets.

## Tenant defaults

- Each firm receives a separate Supabase project, Auth, database, Storage and Edge Functions.
- The `case-files` bucket is private with a 50 MB per-file limit and the approved office/PDF/image MIME types.
- Firm data is protected by tenant RLS; join-code access is through controlled RPCs, not direct column reads.
- Email confirmation is required; signup remains enabled for firm access-code onboarding, with administrator approval for ordinary members.
- The first firm administrator is invited through a one-time token and becomes active only after email verification and the atomic bootstrap RPC.
- Calendar reminders use timestamped HMAC verification and three per-tenant Vault secrets: project_url, anon_jwt and tekgo_reminder_cron_hmac. A service-only RPC provisions them together; the cron gateway uses a legacy anon JWT when available, otherwise the Edge Function is deployed with gateway JWT verification disabled and relies on its HMAC gate. The follow-up cron migration computes one timestamp and reuses it for both the request header and HMAC input.
- Dropbox backup is intentionally disabled in the tenant UI and is not deployed until the central OAuth callback-broker/token-handoff design is completed and reviewed.

## Configuration

- `config/auth-config-spec.json` describes the tenant Auth/SMTP policy; the provisioner maps it to the Supabase Management API.
- `config/storage-config.json` and `config/cron-config.json` document the intended Storage and scheduled-job configuration.
- The shared tenant frontend's `apps/tenant/runtime-config.js` must be populated with the dedicated control-plane URL and publishable key before that frontend is deployed. It contains no service-role credentials.

## Validation status

Local PostgreSQL integration tests and Deno/unit checks run in GitHub Actions. They do not replace a clean real-Supabase project test, actual Auth/SMTP verification, browser testing, or backup/restore acceptance. The template must remain marked not provisioning-ready until those gates pass.
