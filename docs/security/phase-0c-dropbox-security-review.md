# TEK.Go Phase 0C — Dropbox Edge Function Security Review

**Review date:** 2026-12-25  
**Repository:** `Lekoetje/TEK.GO-`  
**Branch:** `feat/owner-dashboard-navigation`  
**Reviewed source:** `supabase/functions/dropbox-backup/index.ts` (recovered deployed v13 snapshot)  
**Snapshot handling:** READ ONLY — this file must remain byte-for-byte unchanged during this review.  
**Review type:** Static source review and deployed/repository parity comparison. No runtime penetration test was performed.

## Executive result

**Security status: NOT APPROVED for clean-tenant template release.**

The recovered Dropbox v13 snapshot contains useful controls (bearer-token user lookup, active membership lookup, admin checks for connect/disconnect, hashed random OAuth state, ten-minute expiry, AES-GCM refresh-token encryption, private Storage access through service credentials, and firm-scoped exports). However, two authorization weaknesses are confirmed:

1. Any active firm member can invoke `backup`; the `admin` role is enforced for `connect` and `disconnect`, but not for `backup`.
2. The OAuth callback trusts the user/firm recorded in the state row and does not re-check that the user remains an active firm administrator before saving the Dropbox connection.

The callback also has a non-atomic state-consumption race. Tenant routing is hardcoded to one production origin. Runtime configuration validation is incomplete.

These are findings and proposed changes only. No function source, database object, secret, deployment, or live setting was changed.

## Scope and evidence

Reviewed:
- Recovered repository snapshot: `supabase/functions/dropbox-backup/index.ts`.
- Deployed `send-calendar-reminders` v9 source retrieved read-only from Supabase.
- Repository `supabase/functions/send-calendar-reminders/index.ts`.
- Repository master-template manifest.

The recovered Dropbox snapshot was not edited. Its provenance remains a deployed v13 recovery snapshot, not proven original Git source history.

## Findings and proposed remediation

### DBOX-01 — Backup action is available to non-admin firm members

**Severity: HIGH**  
**Evidence:** The request handler calls `firmMember(user.id)`, which only checks `active=true` and returns the member role. The role check is applied to `connect` and `disconnect`, but the `backup` branch checks only `body.approved === true`.

**Impact:** Any active firm member who can call the Edge Function with a valid session can start a full or selected firm backup. The function uses the service-role key to read firm records and Storage objects, so the authorization decision must be enforced server-side.

**Proposed fix:**
- Require `member.role === "admin"` inside the `backup` action before calling `runBackup`.
- Prefer a centralized `requireActiveFirmAdmin(userId, firmId)` authorization helper and use it for connect, disconnect, backup, and access to sensitive backup status/history.
- Do not rely on UI visibility, CORS, or a client-supplied approval flag as authorization.
- Add negative tests proving an active non-admin receives 403 and no backup-run row, Dropbox request, or Storage read is created.

### DBOX-02 — OAuth callback does not revalidate active administrator membership

**Severity: HIGH**  
**Evidence:** The callback retrieves `firm_id` and `user_id` from `firm_dropbox_oauth_states`, consumes the state, exchanges the authorization code, and writes `firm_dropbox_connections`. It does not query `firm_members` to verify that the saved user is still active and still an administrator of the saved firm.

**Impact:** A user whose administrator membership is revoked or downgraded after starting OAuth may still complete the callback and attach a Dropbox connection to the firm.

**Proposed fix:**
- After consuming a valid state and before persisting the connection, re-query membership using both `user_id = saved.user_id` and `firm_id = saved.firm_id`, requiring `active = true` and `role = 'admin'`.
- Also confirm the firm remains in an allowed active state.
- Fail closed if the membership query fails, returns zero rows, or returns a non-admin role. Do not save or update the connection.
- Consider rechecking immediately before the connection upsert to minimize the authorization-to-write race.
- Add tests for revoked, inactive, downgraded, wrong-firm, and deleted membership.

### DBOX-03 — OAuth state consumption is not atomic

**Severity: HIGH**  
**Evidence:** The callback first SELECTs a state row and checks its expiry, then sends a separate DELETE request. The DELETE response is not checked for success or for exactly one consumed row.

**Impact:** Two concurrent callbacks can both read the same unexpired state before either deletes it. Both may continue to exchange the authorization code and attempt to save a connection. A failed DELETE can also leave a reusable state row.

**Proposed fix:**
- Consume state in one atomic database operation that returns the state payload only to the single successful caller.
- Preferred implementation: a narrowly scoped database RPC that validates the hash and expiry using database time, atomically marks/claims or deletes the row, and returns `firm_id`, `user_id`, and any approved redirect identifier. Restrict EXECUTE to the Edge Function's service role and keep the function's search path safe.
- Alternative: conditional DELETE filtered by the state hash and unexpired timestamp with `Prefer: return=representation`; proceed only if exactly one row is returned. Ensure `state_hash` is unique.
- Keep the existing high-entropy random state and hash-at-rest approach. Enforce the ten-minute expiry in the atomic consume operation, not only in application code.
- Reject missing, expired, already-consumed, duplicated, or concurrently consumed state. Periodically remove expired rows.
- Add a concurrency test: two callbacks with one state must result in exactly one successful consume.

### DBOX-04 — Hardcoded production origin prevents safe tenant-specific redirects

**Severity: MEDIUM**  
**Evidence:** `APP_ORIGIN` is hardcoded as `https://tek-go.lekoetjeteboho.workers.dev`. It is used for CORS, Origin rejection, and the OAuth completion redirect.

**Impact:** The function is coupled to one app origin and cannot safely redirect users to independent tenant domains. Simply accepting a request-supplied `Origin` or `return_to` value would create an open-redirect and origin-spoofing risk.

**Proposed fix:**
- Replace the single hardcoded origin with a server-controlled tenant-origin resolution mechanism.
- Bind the selected canonical tenant origin (or a tenant-origin identifier) to the OAuth state when the flow begins. Resolve it from trusted firm configuration, not from an untrusted callback parameter.
- Validate HTTPS and exact host against a maintained allowlist; reject unknown origins and malformed values. Never use suffix-only hostname checks.
- On callback, redirect only to the origin bound to the consumed state and revalidated against the allowlist. Use a fixed completion path and fixed query keys.
- Configure CORS for the exact approved origin(s) needed by each request; do not use wildcard CORS with credentials.
- Keep `DROPBOX_REDIRECT_URI` as a separately configured, exact Dropbox-registered callback URL. It is the Edge Function callback URI, not the tenant app return URL.
- Test tenant A cannot initiate or complete a flow that redirects to tenant B or an arbitrary external host.

### DBOX-05 — Runtime configuration validation is incomplete

**Severity: MEDIUM**  
**Evidence:** The source uses non-null assertions for Supabase URL and keys, but the initial configuration guard checks only `DROPBOX_APP_KEY`, `DROPBOX_APP_SECRET`, `DROPBOX_REDIRECT_URI`, and `BACKUP_ENCRYPTION_KEY`. A missing Supabase URL or service key is not rejected by that guard. The source also embeds the app origin in code.

**Required environment-variable names (names only; never commit values):**

| Variable | Purpose | Required validation |
|---|---|---|
| `SUPABASE_URL` | Supabase project API base | Present; HTTPS; valid expected project host |
| `SUPABASE_SERVICE_ROLE_KEY` | Privileged server-side REST/Storage operations | Present; server-side secret only; never returned to client/logs |
| `SUPABASE_ANON_KEY` | Auth user endpoint API key | Present; server-side configuration |
| `DROPBOX_APP_KEY` | Dropbox OAuth client ID | Present; expected app |
| `DROPBOX_APP_SECRET` | Dropbox OAuth client secret | Present; secret storage only |
| `DROPBOX_REDIRECT_URI` | Exact registered Dropbox callback URI | Present; HTTPS; exact registered URI |
| `BACKUP_ENCRYPTION_KEY` | AES-GCM refresh-token encryption key | Valid base64 encoding decoding to exactly 32 bytes |
| Tenant-origin configuration | Trusted tenant app origin resolution | Server-controlled allowlist/config; no user-supplied arbitrary URL |

**Proposed fix:**
- Validate every required variable once at startup/first request and return a generic 503 if any are missing or invalid.
- Validate the Supabase URL as HTTPS and ensure it matches the expected tenant/control-plane project.
- Validate the Dropbox callback URI against deployment configuration and the Dropbox app's registered redirect URI.
- Validate the encryption key length and encoding before accepting OAuth connections; support key rotation with a documented re-encryption plan.
- Keep secret values out of Git, browser bundles, logs, error responses, and manifest files. Record names and configuration ownership only.
- Document per-environment values/ownership in deployment instructions without recording the values.

## Additional controls to preserve or verify

- Keep bearer-token validation through Supabase Auth `/auth/v1/user`; never trust user IDs supplied in request JSON.
- Keep firm scoping on every export query and storage object path; add adversarial cross-firm tests.
- Keep refresh tokens encrypted with AES-GCM and a unique random IV per encryption.
- Verify that the state table has a unique constraint on `state_hash`, appropriate RLS/privilege restrictions, and no client-readable state payloads.
- Review backup retention, Dropbox folder ownership, disconnect semantics, and whether old Dropbox access tokens should be revoked at provider level.
- Review error handling so internal provider/database responses and identifiers are not exposed to untrusted clients.
- Confirm that only firm administrators can inspect backup run details if those details expose operational or document metadata.

## Deployed send-calendar-reminders v9 versus repository source

**Result: NOT IDENTICAL — deployed v9 contains an important authentication guard missing from repository source.**

| Area | Deployed v9 | Repository source | Result |
|---|---|---|---|
| HTTP method | POST only | POST only | Match |
| Required configuration | Supabase URL, service key, Resend key, sender email | Same | Match |
| Cron authentication | Requires timestamp and 64-hex signature headers; calls `verify_tekgo_reminder_cron` RPC before claiming work | No timestamp/signature validation; immediately calls claim RPC after config check | **Security mismatch** |
| Invalid signature | 401; verifier unavailable returns 503 | Not implemented | **Security mismatch** |
| Reminder claiming | `claim_due_calendar_reminders`, limit 100 | Same | Match |
| Email content | Escapes dynamic HTML fields | Escapes dynamic HTML fields | Match in behavior |
| Failure handling | Logs internal details server-side; returns generic processing error | Returns internal error string in 500 response | **Hardening mismatch** |
| Function JWT setting | `verify_jwt = true` | Repository source does not define deployment setting | Deployment config must be documented |

The deployed v9 source SHA-256 reported by Supabase was `33a920a66a4a34b0413499d68dbebf503f044751f871597f28f869b86c4ab9be`. The repository source was read from the target branch and is missing the deployed cron HMAC verification path.

**Important:** Do not redeploy the repository copy over v9. It would remove the deployed cron-signature verification guard. Recover the exact deployed v9 source into a separately named, provenance-labelled snapshot or port the verified guard into the maintained source only after Lead Architect review and regression tests. Preserve both the current repository source and deployed source until the differences are reconciled.

Known calendar function environment-variable names: `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `RESEND_API_KEY`, `TEKGO_FROM_EMAIL`. The HMAC verifier's secret/config dependency must also be inventoried by reviewing the deployed database verifier and its secure configuration; do not assume its secret name or value.

## Clean-tenant template gates added by this review

The template must remain **NOT PROVISIONING READY** until:
1. Dropbox backup, connection, disconnection, status and OAuth callback authorization tests pass for admin, non-admin, inactive, revoked, and cross-firm cases.
2. OAuth state is atomically single-use and expiry is enforced by database time; concurrent callback test passes.
3. Tenant-origin allowlist and callback redirect isolation are implemented and tested.
4. All required environment variables and per-environment configuration are documented and validated; secret values remain outside Git.
5. Dropbox refresh-token encryption, key rotation, disconnect/revocation, backup retention and recovery are reviewed.
6. Deployed `send-calendar-reminders` v9 and repository source are reconciled without losing the deployed HMAC guard; runtime JWT/config and verifier dependencies are reproducible.
7. Security regression tests and a clean independent tenant provisioning test pass.

## Review boundary

This commit contains documentation only. The recovered `dropbox-backup/index.ts` file remains unchanged. No live Supabase database changes, SQL execution, project creation, secret retrieval, deployment, merge, or branch switch occurred.
