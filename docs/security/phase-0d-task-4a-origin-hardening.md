# Phase 0D Task 4A — Transitional Dropbox origin hardening

Status: implementation artifacts committed; Deno security tests and isolated PostgreSQL origin/OAuth integration checks pass in GitHub Actions. Live Supabase deployment/runtime acceptance remains pending.

## Scope

This is an interim single-origin hardening step for the existing TEK.Go application. It does not create tenant-specific origins or a central registry. Future multi-firm deployments must use a trusted central control-plane origin registry.

## Required Edge Function configuration

Set these secrets/configuration values for the Dropbox Edge Function before deploying this change:

- `TEKGO_APP_ORIGIN=https://tek-go.lekoetjeteboho.workers.dev`
- `TEKGO_ORIGIN_ID=tekgo-primary`

The origin must be a canonical HTTPS origin with no path, query, fragment, username or password. The origin ID must match the configured stable identifier and the migration's default for existing pending OAuth states.

Do not add these values to frontend code or commit secrets.

## Request behavior

- CORS preflight is accepted only when the Origin exactly matches the configured canonical origin.
- Browser POST requests must include that exact Origin.
- Any supplied mismatching Origin is rejected.
- Dropbox's top-level OAuth callback may have no Origin header; its single-use state must contain the configured origin ID.
- The callback still revalidates the Auth user and active firm administrator before and immediately before saving the Dropbox connection.
- OAuth state remains atomically consumed through the service-role-only RPC.

## Database artifact

Migration `20261226100000_bind_dropbox_oauth_state_to_origin.sql` adds a stable origin ID to OAuth state and returns it from the atomic consume RPC. Existing pending state rows receive `tekgo-primary`.

This migration has been applied only to ephemeral PostgreSQL in CI. It has not been executed against any live Supabase project.

## Required tests before acceptance

1. Valid canonical HTTPS origin configuration accepted.
2. Missing, malformed, non-HTTPS, path-bearing and credential-bearing origins fail closed.
3. Matching preflight succeeds; mismatching or missing preflight Origin fails.
4. Matching browser POST succeeds; missing/mismatching Origin fails.
5. Dropbox callback with no Origin succeeds only with a valid consumed state whose origin ID matches.
6. Callback with wrong origin ID fails.
7. Existing active-admin revalidation remains enforced.
8. OAuth state replay, expiry, database outage and concurrent consumption remain fail-closed.
9. Run Deno unit tests and a PostgreSQL integration test against a disposable database.

No live database migration, secret update, deployment, merge or branch switch has been performed or is authorized by this artifact.
