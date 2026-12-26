# TEK.Go tenant template contract — v1

Status: required release contract; the current template does not yet satisfy it.

## Release package

Every template release must contain:

1. `manifest.json` — template ID, semver, minimum platform version, ordered migration names/checksums, function names/checksums/settings, bucket definitions, Auth checklist version, cron jobs, test suite version.
2. `supabase/migrations/` — complete clean-install baseline plus ordered forward migrations. Reconstructed baselines must be explicitly labelled reconstructed and must not be misrepresented as the original historical migrations.
3. `supabase/functions/` — all deployed function entrypoints and local dependencies.
4. `supabase/config.toml` or an equivalent declarative configuration artifact — function gateway JWT settings and supported project config.
5. `storage/` — private bucket definitions, MIME allowlists, size limits, and Storage RLS policies.
6. `auth/` — provider, verification, redirect, SMTP, and invitation requirements. Secret values are supplied by the deployment environment, never committed.
7. `cron/` — named schedules and SQL definitions with required Vault secret names and credential setup instructions.
8. `tests/` — unit, SQL integration, RLS isolation, storage isolation, OAuth, bootstrap, migration replay, and clean-project smoke tests.
9. `recovery/` — backup/restore contract, migration rollback/recovery notes, and version compatibility matrix.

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

- 21 historical migration records confirmed on the shared source project.
- Original migration SQL files recovered: 0/21.
- Current live schema inventory includes 12 public tables, RLS policies, indexes, functions, triggers, one private `case-files` bucket, three Storage policies, two Edge Functions, and two cron jobs.
- The live project contains two firms and is not a clean template.
- A reconstructed SQL baseline is not yet complete or validated.
- Auth provider/SMTP/redirect configuration and complete secret inventory remain unverified.
- Clean project installation and tenant isolation tests have not run.

## Acceptance gate

A template release cannot be marked ready until a disposable clean Supabase project has been provisioned, every migration has applied, configuration parity has been verified, all automated tests pass, a first administrator has completed verification, and a second independent tenant has been shown unable to read or modify the first tenant's data.
