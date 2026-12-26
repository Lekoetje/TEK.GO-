# TEK.Go tenant provisioner

This Cloudflare Worker is the server-side control-plane executor. It is deliberately disabled by default.

## Responsibilities

- Claim one idempotent provisioning job using a short database lease.
- Verify the firm's exact DNS TXT challenge before creating infrastructure.
- Download and checksum the immutable tenant release from private R2.
- Create or recover the dedicated Supabase project through the Management API.
- Encrypt database credentials and service keys into private Cloudflare KV; the control plane stores only a secret-bundle reference.
- Register the independent project, apply ordered migrations, configure Auth, deploy the calendar reminder function, and set the per-tenant Vault HMAC secret.
- Verify the private case-files bucket and join-code column restrictions.
- Create and email the one-time first-administrator invitation.
- Poll the tenant-side atomic first-admin bootstrap and activate the firm centrally only after verification.

Dropbox Edge Function deployment is intentionally blocked until the central OAuth callback-broker/token-handoff design is approved. No tenant Dropbox credentials are exposed to the browser.

## Required Cloudflare bindings

- R2 bucket binding `TEMPLATE_BUCKET` to private bucket `tekgo-tenant-releases`.
- KV namespace binding `TENANT_SECRET_STORE` with encryption-at-rest handled by the Worker AES-256-GCM envelope.
- Worker secrets listed in `wrangler.toml`.
- Supabase Management API token with least-privilege project create/read, API key read/write, database migration, Auth config, Edge Function deploy and Edge Function secret scopes.
- A Resend API key and verified sender; Supabase Auth SMTP credentials for each new tenant.

## Release artifact

Build with the repository workflow **Build TEK.Go tenant template release**. Upload the generated ZIP to the private R2 bucket at the exact key in `checksums.txt`. Register its manifest and bundle checksums through the owner dashboard as a testing release. It cannot be approved until all ten required validation suites pass against that exact manifest.

## Safe activation

1. Configure the R2 bucket and KV namespace IDs.
2. Set the Worker secrets and test DNS resolution.
3. Keep `PROVISIONING_ENABLED=false` while running isolated acceptance tests.
4. The owner must explicitly enable the Worker only after a dedicated control-plane project, approved release, cost quote, and restore-tested backup exist.
5. Never deploy this Worker with the current shared test/pitch Supabase project as the control plane.

The repository does not contain credentials, and this Worker has not been deployed or run against a real tenant.
