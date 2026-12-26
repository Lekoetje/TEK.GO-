# TEK.Go SaaS target architecture — v1

Status: architecture baseline for implementation; not a production deployment authorization.

## Product boundary

TEK.Go is one product with two distinct application planes:

1. **Platform control plane** — operated by the TEK.Go platform owner. It owns firm registration, licensing, provisioning orchestration, tenant routing metadata, version policy, suspension/renewal, audit and support actions.
2. **Firm tenant plane** — one independently provisioned Supabase project per law firm. It owns that firm's Auth users, case data, documents, calendar, storage, firm settings, and tenant-specific secrets.

The existing shared project `uqmvyivngvmmdafwiyuy` is a protected test/pitch environment containing TEK Legal Chambers and Tender Market. It is not the future control plane and must not be repurposed or migrated until a separate, reviewed migration plan exists.

## Isolation invariants

- Each firm gets a distinct Supabase project and database, Auth namespace, Storage namespace, Edge Function deployment, and secrets.
- No case files, Auth users, Dropbox refresh tokens, or firm data are copied from another tenant when provisioning.
- The platform registry stores only the firm identity, tenant project reference/URL, canonical app origin, provisioning state, product version, subscription state, timestamps, and audit metadata. It never stores case documents or customer passwords.
- The browser receives only the tenant Supabase URL and publishable/anon key. Service-role keys, database passwords, OAuth client secrets, encryption keys, and project-management credentials remain in trusted server-side secret storage.
- A tenant's client administrator is created only in that tenant's Auth project.
- The platform owner never signs in as the tenant's administrator and never receives the tenant administrator's password.
- A tenant is not activated until its project is healthy, the complete template is installed, security checks pass, and its first administrator verifies their email and completes onboarding.

## Provisioning lifecycle

`REQUESTED → VALIDATING → PROJECT_CREATING → PROJECT_READY → TEMPLATE_INSTALLING → CONFIGURING → VERIFYING → AWAITING_ADMIN → ACTIVE`

Failure states are explicit: `RETRYABLE_FAILED`, `MANUAL_REVIEW`, and `SUSPENDED`.

Each provisioning operation has an immutable job ID and idempotency key. Every step records its input reference, start/end time, attempt number, safe error code, and resulting resource identifiers. Retries resume from the last verified checkpoint; they do not create duplicate projects or duplicate admin invitations. A partially provisioned project is retained for reconciliation and is never automatically deleted.

## Owner onboarding contract

1. Platform owner creates a firm record and supplies the firm's name and designated administrator email.
2. Control plane validates the email, subscription/license state, and unique firm slug.
3. The server creates a provisioning job and a unique, expiring onboarding invitation. The invitation is not a database join code and is never exposed in a public firm list.
4. Provisioning service creates the independent Supabase project in the selected organization/region, then waits for `ACTIVE_HEALTHY`.
5. The service applies the versioned tenant baseline, storage configuration, Auth settings, Edge Functions, and required secrets.
6. Automated smoke/security checks verify schema, RLS, storage isolation, function configuration, and health.
7. The platform sends a one-time invitation to the designated administrator. The invitation is tenant-bound and time-limited.
8. The administrator verifies their email and sets their own password through Supabase Auth. The tenant backend atomically creates the first active admin only if no active admin exists.
9. The control plane marks the tenant active only after the admin bootstrap is confirmed.

## Tenant routing

- The control plane is the authority for `firm_slug → tenant_project_ref, project_url, publishable_key, canonical_origin, release_channel`.
- The browser cannot choose an arbitrary project URL, key, firm ID, or origin.
- Public routing metadata may be cached, but must be signed or fetched from a trusted control-plane endpoint and must fail closed on unknown, suspended, or unverified tenants.
- A tenant's canonical origin is registered and verified server-side. No wildcard origins and no trust in a caller-supplied `Origin`.
- Dropbox OAuth uses a fixed, registered callback URI. The OAuth state binds to a trusted origin identifier and is atomically consumed once.
- A shared OAuth callback broker is a future design option only after secure token delivery into independent tenant projects is designed and tested. Do not assume a single Dropbox OAuth app can safely route tenant tokens without this review.

## Master template and releases

- The master template is source-controlled and immutable per release.
- Every tenant project is provisioned from a named template version and schema checksum.
- Upgrades are explicit, ordered migrations with preflight, backup, apply, postflight, and rollback/recovery instructions.
- Tenant-specific secrets are injected separately and are never part of the template package.
- A tenant can be pinned to a release while a newer release is tested.
- The template includes the tenant app, database schema/migrations, RLS, Storage, Auth configuration checklist, Edge Functions, cron definitions, and automated tests.

## Central control-plane data model (logical)

- `platform_firms`: firm ID, name, slug, status, subscription plan/status, created/updated timestamps.
- `tenant_projects`: firm ID, Supabase organization/project refs, project URL, publishable key reference, region, template version, health state.
- `tenant_origins`: firm ID, stable origin ID, canonical HTTPS origin, verification state and verification timestamps.
- `provisioning_jobs`: job ID, firm ID, idempotency key, requested version, state, step, attempt count, safe error code, timestamps.
- `tenant_admin_invitations`: firm ID, normalized email, token hash, expiry, consumed timestamp, state.
- `platform_audit_events`: actor, firm, action, outcome, timestamp, redacted metadata.
- `release_versions`: template version, manifest checksum, migration set, release state.

## Non-goals

- No shared tenant database.
- No platform-owner service-role key in a browser.
- No manual coding or dashboard configuration for each new client.
- No copying the current demo database into a new client project.
- No silent destructive retry or automatic deletion of partially provisioned resources.
- No production cutover before isolated clean-project tests and explicit release approval.

## Current implementation gap

The current app is a single HTML application and the existing Supabase project is a shared test/pitch backend. The branch contains owner-management functions and firm-scoped data. This is not yet the independent-project SaaS architecture. The control plane, provisioning worker, project automation, tenant routing, per-tenant secret injection, independent deployment, and verified first-admin invitation still need implementation and end-to-end tests.
