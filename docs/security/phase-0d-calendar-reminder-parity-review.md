# Phase 0D — Calendar reminder security parity review

**Scope:** Read-only review of deployed `send-calendar-reminders` v9, the feature-branch source, the live verifier function, and the live reminder cron definition.

**Repository:** `Lekoetje/TEK.GO-`  
**Branch:** `feat/owner-dashboard-navigation`  
**Live project:** `uqmvyivngvmmdafwiyuy`  
**Review status:** Original live inspection was read-only. Follow-up tenant-template implementation and isolated CI checks are now present; no live changes or deployment were performed.

## Evidence collected

### Deployed Edge Function

- Function: `send-calendar-reminders`
- Deployed version: `9`
- Status: `ACTIVE`
- Deployment setting: `verify_jwt=true`
- Deployed source SHA-256 reported by Supabase: `33a920a66a4a34b0413499d68dbebf503f044751f871597f28f869b86c4ab9be`
- Required request headers: `x-tekgo-cron-timestamp` and `x-tekgo-cron-signature`.
- The worker validates header shape, calls `public.verify_tekgo_reminder_cron`, and only then calls `public.claim_due_calendar_reminders`.
- A verifier HTTP failure returns 503; a false verification result returns 401.
- Unexpected worker errors are logged server-side and the response is generic.

### Repository source

The maintained tenant-template source now contains the HMAC header checks and calls `public.verify_tekgo_reminder_cron` before `public.claim_due_calendar_reminders`. It rejects non-POST requests, malformed timestamp/signature headers, and verifier failures; it returns 503 when the verifier is unavailable, 401 for a false result, and a generic 500 for processing failures while logging details server-side.

The tenant function uses the server-only Supabase key in the `apikey` header only. The cron gateway sends a legacy anon JWT in `Authorization` only when one exists; modern publishable-key mode uses `apikey` plus the application HMAC gate. The provisioner selects `verify_jwt=true` for a legacy JWT and `false` for a modern publishable key, but the HMAC check remains mandatory in both modes.

**Conclusion:** the new-tenant template now preserves the v9 HMAC gate with modern Supabase key compatibility. It is not a byte-for-byte copy of the deployed function and has not been deployed to a real tenant.

### Live verifier

Read-only database inspection found:

- `public.verify_tekgo_reminder_cron(p_timestamp text, p_signature text)` returns boolean.
- It is `SECURITY DEFINER`, owned by `postgres`, with `search_path = pg_catalog, extensions`.
- Execute ACL observed: `postgres` and `service_role`; no PUBLIC, anon, or authenticated execute grant.
- It rejects missing/malformed inputs, timestamps outside a 300-second window, missing Vault secret, and exceptions.
- It retrieves Vault secret name `tekgo_reminder_cron_hmac`.
- It computes HMAC-SHA256 over UTF-8 bytes of `p_timestamp || '.{}'` using that secret, then compares the lowercase hexadecimal digest.
- The verifier catches all exceptions and returns false.

### Live cron

The active job is `tekgo-send-calendar-reminders`, scheduled `*/5 * * * *`.

It signs the exact payload suffix `.{}` and supplies the timestamp/signature headers. However, its SQL expression independently evaluates `extract(epoch from clock_timestamp())` for the timestamp header and again for the HMAC input.

**Finding CAL-01 — MEDIUM, intermittent authentication failure:** the timestamp is calculated twice. If the clock crosses a whole-second boundary between evaluations, the header timestamp and signed timestamp differ and the verifier rejects a legitimate request. The cron definition should calculate the epoch once (for example, in a single-row CTE/subquery) and reuse that value for both the header and HMAC input. This is a proposed change only; do not apply it to the live database without separate approval.

**Tenant-template correction:** migration `supabase/tenant-template/migrations/20261229000000_calendar_cron_vault_configuration.sql` recreates the tenant reminder job using a single-row `request_context` CTE. One `clock_timestamp()` value is reused for the timestamp header and HMAC input. It sends the gateway key in `apikey` and includes `Authorization` only when the key is a legacy JWT. The isolated PostgreSQL integration test asserts the single-clock-call contract. The existing live job remains unchanged.

### Protocol detail

The deployed Edge Function accepts a hexadecimal signature with case-insensitive shape validation, while the database verifier's regex accepts lowercase hexadecimal only. The current cron uses `encode(..., 'hex')`, which produces lowercase, so the live cron path is compatible. Preserve lowercase output and document the protocol as lowercase SHA-256 hex.

## Required parity implementation

1. Restore the deployed v9 authentication gate in maintained source before any deployment is considered.
2. Preserve `verify_jwt=true` in deployment configuration.
3. Validate POST method, timestamp format, lowercase 64-character hexadecimal signature, and required runtime configuration.
4. Call `verify_tekgo_reminder_cron` before `claim_due_calendar_reminders`.
5. Treat verifier transport/service failures as 503 and invalid signatures as 401; never claim reminders on either path.
6. Keep detailed errors in server logs only; return generic 500 responses.
7. Keep the HMAC payload canonical and identical on both sides: UTF-8 `timestamp + ".{}"`, SHA-256, lowercase hex.
8. Fix the cron's double timestamp evaluation in a reviewed migration artifact only after its SQL is independently checked. Do not execute it as part of source recovery.
9. Record the Vault secret *name* and required service configuration, never secret values.

## Regression cases required

- Valid current timestamp and matching lowercase signature: verification succeeds and claiming may proceed.
- Incorrect signature: 401; claim RPC is never called.
- Missing/malformed timestamp or signature: 401; claim RPC is never called.
- Timestamp older/newer than the permitted five-minute window: 401; claim RPC is never called.
- Verifier HTTP/network failure: 503; claim RPC is never called.
- Missing runtime configuration: 503; no claim RPC.
- Claim or email provider failure: generic 500 at worker boundary; sensitive provider/database response details remain server-side.
- Cron timestamp is calculated once and the same exact value is used for header and signature.
- Lowercase hex signature generated by pgcrypto matches verifier; uppercase behavior is explicitly tested/documented.
- Deployment configuration retains JWT verification.

## Safety and limits

This review used source retrieval and read-only SQL inspection only. No secrets or secret values were retrieved. No SQL was executed for changes, no Edge Function was deployed, no project was created, and no branch was merged or switched.

The exact deployed function source is available from the deployed-function retrieval result. The verifier and cron SQL definitions were inspected live, but must still be exported into versioned artifacts and independently reviewed before a clean tenant can reproduce them.

**Readiness:** the tenant template now contains the verifier, HMAC-gated Edge Function, Vault configuration RPC, single-timestamp cron migration and isolated integration tests. CI validates SQL and function types; a real Supabase Edge Runtime/email test and live cron/restore acceptance remain outstanding. Master template remains `provisioning_ready=false`.
