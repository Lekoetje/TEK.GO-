# TEK.Go tenant template contract — v1

Status: release candidate v0.5.0 package contract; implementation artifacts and CI checks exist, but the template is not yet accepted for production provisioning.

## Release package

Every template release must contain:

1. `release.json` — template ID/format, semver, ordered migration names, feature gates, function names/deploy states, config file references, and per-file SHA-256 checksums. The control-plane release registry separately stores minimum platform version, manifest checksum, bundle checksum and R2 object key.
2. `supabase/migrations/` — complete clean-install baseline plus ordered forward migrations. Reconstructed baselines must be explicitly labelled reconstructed and must not be misrepresented as the original historical migrations.
3. `supabase/functions/` — all deployed function entrypoints and local dependencies.
4. `config/` — declarative Auth, Storage and cron policy specifications. Function gateway JWT settings are declared in release metadata and applied by the provisioner.
5. Storage, Auth and cron are represented by tenant migrations plus `config/storage-config.json`, `config/auth-config-spec.json` and `config/cron-config.json`; credentials are supplied by the deployment environment, never committed.
6. `tests/` — automated unit and SQL integration tests remain in the repository/CI rather than the tenant runtime bundle.
7. Recovery and backup/restore procedures are maintained in repository documentation and must be tested before production acceptance.

## Tenant baseline rules

- A fresh tenant starts with no client case data and no copied Auth users.
- The tenant receives one firm identity and the complete legal-workspace schema.
- Platform owner records, global licensing, central firm registry, provisioning jobs, and platform audit belong only in the central control plane.
- Tenant-side roles are admin, lawyer, and clerk. The first invited admin is created through the atomic bootstrap procedure.
- Every tenant-owned row has a tenant key or an unambiguous tenant-scoped parent relationship.
- Every tenant-owned table has RLS enabled and tested for two separate users and two separate firms.
- The document bucket is private. Object paths begin with the tenant firm UUID, and both metadata and Storage policies enforce that prefix.
- The template does not store Dropbox OAuth app secrets, encryption keys, Resend keys, service-role keys, or DB passwords. Those are provisioned per tenant through a trusted secret channel.
- The tenant app can run without platform-owner privileges or a cross-tenant firm list.

## Current recovery status

- 21 historical migration records confirmed on the shared source project; original SQL sources recovered: 0/21.
- A separately named reconstructed tenant baseline now exists, based on the read-only live database inventory; it is not represented as the original migration chain.
- The inventory includes 12 public tables, RLS policies, indexes, functions, triggers, the private `case-files` bucket, three Storage policies, two Edge Functions and two cron jobs.
- Local PostgreSQL integration tests, Deno unit tests, calendar-function type checking, provisioner module loading and release ZIP packaging/integrity checks pass in GitHub Actions.
- The shared source project contains two firms and is never used as a clean tenant.
- No disposable real Supabase tenant has been provisioned; Auth/SMTP, Management API, Storage, Edge Function runtime, browser, isolation and backup/restore acceptance remain outstanding.
- Dropbox backup is disabled in the v0.5.0 tenant UI until a central OAuth callback broker and safe token handoff are implemented.

## Acceptance gate

A template release cannot be marked ready until a disposable clean Supabase project has been provisioned, every migration has applied, configuration parity has been verified, all automated tests pass, a first administrator has completed verification, and a second independent tenant has been shown unable to read or modify the first tenant's data.
