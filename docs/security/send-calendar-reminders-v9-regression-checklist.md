# send-calendar-reminders v9 — Security Regression Checklist

**Purpose:** Verify that the repository implementation preserves deployed Edge Function v9 cron authentication and fails closed before claiming reminders.
**Source provenance:** Exact `index.ts` recovered from deployed Supabase function `send-calendar-reminders`, version 9.
**Deployed source SHA-256:** `33a920a66a4a34b0413499d68dbebf503f044751f871597f28f869b86c4ab9be`
**Deployment setting observed:** `verify_jwt = true`; `import_map = false`.
**Execution status:** CI validation passed in run 351: Edge Function type-check, HMAC helper unit test, PostgreSQL verifier/Vault/cron integration checks, provisioner module loading and immutable release build. HTTP handler behavior with an isolated Edge Runtime and mocked Resend, plus a real disposable-tenant smoke test, remain outstanding. Do not run valid cases against production because they can send email and claim real reminders.

## Security contract

1. The live v9 deployment uses `verify_jwt=true`. For new tenants, the provisioner uses `verify_jwt=true` when a legacy anon JWT is available and `false` when only a modern publishable key is available; the HMAC verifier remains mandatory in both modes.
2. HTTP method must be POST.
3. Required headers:
   - `x-tekgo-cron-timestamp`
   - `x-tekgo-cron-signature`
4. Timestamp syntax: at least 10 decimal digits. Freshness/expiry is delegated to `verify_tekgo_reminder_cron`, which the read-only parity review records as enforcing a 300-second window.
5. Signature syntax at Edge: 64 hexadecimal characters (case-insensitive shape); verifier accepts lowercase hex. Cron produces lowercase SHA-256 hex. Cryptographic verification is delegated to `verify_tekgo_reminder_cron`.
6. The function calls `verify_tekgo_reminder_cron` before `claim_due_calendar_reminders`.
7. Only a successful HTTP response whose JSON body is boolean `true` permits reminder claiming.
8. Missing/malformed/invalid/expired signatures and verifier errors must not call the claim RPC.
9. The public error response must not disclose database, provider, exception, SQL, or secret details.
10. Internal diagnostics may be logged server-side; per-reminder processing failures are recorded in `calendar_reminders.last_error` for operational diagnosis.

## Required regression cases

Run with an isolated database and mocked/stubbed Resend endpoint. Instrument RPC calls so the test can assert whether claim was invoked and how many times.

| Case | Setup | Expected HTTP result | Claim RPC |
|---|---|---|---|
| Valid signature | Valid gateway JWT; current timestamp; correct 64-hex HMAC; verifier returns JSON `true` | Normal processing response (200), even if zero reminders | Exactly once |
| Invalid signature | Valid gateway JWT; syntactically valid timestamp/signature; verifier returns JSON `false` | 401 Unauthorized | Never |
| Missing signature | Omit signature header (and separately omit timestamp) | 401 Unauthorized | Never |
| Expired timestamp | Valid gateway JWT and well-formed headers; timestamp outside verifier's accepted freshness window; verifier returns `false` | 401 Unauthorized | Never |
| Verifier unavailable | Verifier RPC returns non-2xx (e.g. 500/503/network failure represented as non-2xx) | 503 Authentication unavailable | Never |
| Verifier malformed response | Verifier returns non-JSON or JSON other than boolean `true` | Fail closed; current source returns generic 500 for JSON parse errors and 401 for non-true JSON | Never |
| No reminders after valid verification | Verifier returns `true`; claim RPC returns `[]` | 200 with `claimed: 0, sent: 0, failed: 0` | Exactly once |
| Missing/invalid runtime config | Omit each required env var in isolated deployment | 503 generic configuration response | Never |
| Gateway JWT missing/invalid | Send no JWT or invalid JWT while `verify_jwt=true` | Rejected by Edge gateway | Function not invoked |
| Non-POST request | GET request | 405 Method not allowed | Never |

## Additional behavior checks

- Verify claim limit remains 100.
- Verify event lookup remains restricted to the linked event ID and selected fields.
- Verify dynamic HTML values remain escaped.
- Verify successful sends update reminder status, sent timestamp, claim timestamp and error field.
- Verify send failures mark the reminder failed and clear `claimed_at`.
- Verify the outer processing failure response is exactly generic and does not include the caught exception.
- Verify verifier HTTP status and processing details are logged only server-side.
- Verify no reminder is claimed if verifier returns false, throws, times out, or returns a non-2xx response.
- Verify the function's JWT gateway setting remains enabled after any future deployment.

## HMAC verifier dependency — unresolved

The deployed Edge Function calls:

- RPC: `verify_tekgo_reminder_cron`
- HTTP method: POST
- JSON fields: `p_timestamp`, `p_signature`
- Auth headers: server-only service key in `apikey` only; do not send modern secret keys as bearer JWTs. The cron sends `Authorization` only when its gateway key is a legacy anon JWT.
- Expected result: JSON boolean `true` only for a valid, unexpired signature.
- HMAC-SHA256 input: UTF-8 `timestamp + ".{}"`.
- Vault secret name: `tekgo_reminder_cron_hmac` (name only; never retrieve or commit its value).
- Timestamp tolerance: 300 seconds.
- Verifier rejects uppercase hex even though the Edge Function's shape regex accepts it; cron must emit lowercase hex.

An additional read-only database inspection is documented in `docs/security/phase-0d-calendar-reminder-parity-review.md`. It records the following verifier details: `public.verify_tekgo_reminder_cron(p_timestamp text, p_signature text)` returns boolean; it is SECURITY DEFINER, owned by postgres, uses `search_path = pg_catalog, extensions`, and its observed EXECUTE ACL is postgres/service_role only. It rejects timestamps outside a 300-second window, retrieves Vault secret name `tekgo_reminder_cron_hmac`, computes HMAC-SHA256 over UTF-8 bytes of `p_timestamp || '.{}'`, and compares lowercase hexadecimal output. The function catches exceptions and returns false. No secret value is recorded.

The same inspection records an active live cron job `tekgo-send-calendar-reminders` scheduled `*/5 * * * *`. Its SQL evaluates `extract(epoch from clock_timestamp())` independently for the header timestamp and HMAC input, which can produce intermittent mismatches across a second boundary. The tenant-template follow-up migration now computes the timestamp once in a CTE and reuses it; the existing live job remains unchanged.

The verifier/cron definitions are documented in the linked parity-review artifact, but still need versioned SQL/source artifacts and independent review before clean-tenant reproducibility is claimed. Do not create a replacement verifier or guess any missing details.

## Runtime configuration inventory

Observed Edge Function environment-variable names:

- `SUPABASE_URL`
- `SUPABASE_SERVICE_ROLE_KEY`
- `RESEND_API_KEY`
- `TEKGO_FROM_EMAIL`

Observed deployment settings:

- Function: `send-calendar-reminders`
- Deployed version: `9`
- `verify_jwt`: `true`
- `import_map`: `false`
- Entrypoint: `index.ts`

Additional dependencies requiring authoritative recovery:

- Database RPC `verify_tekgo_reminder_cron` and its secret/config dependency.
- Database RPC `claim_due_calendar_reminders` and its schema/table/privilege dependencies.
- Cron scheduler definition/source, invocation URL, JWT credential source, and header-generation logic need a versioned artifact. Existing read-only parity review records job name `tekgo-send-calendar-reminders`, schedule `*/5 * * * *`, and a double timestamp-evaluation defect.
- Required function runtime/Deno compatibility and any deployment-specific settings not exposed by the retrieved function metadata.

## Evidence record

- Source was replaced in the repository with the exact deployed v9 entrypoint content, not a reconstructed approximation.
- Source comparison before replacement showed the repository omitted timestamp/signature header validation and verifier RPC call before claiming reminders.
- Repository outer catch previously returned the raw exception message; deployed v9 logs the error and returns `{"error":"Reminder processing failed."}`.
- The source includes the HMAC gate and generic error handling. CI type-checks the Edge Function and applies the verifier/cron migrations in isolated PostgreSQL. A full Edge Runtime request test with mocked Resend and no-reminder fixtures remains outstanding.

## Additional cron regression

- Generate one epoch timestamp once per cron invocation and reuse the exact same value in both the timestamp header and HMAC input. The existing cron definition was observed to evaluate the clock twice; test a boundary-crossing condition so the header and signed timestamp cannot diverge.
- Verify the cron emits lowercase hexadecimal SHA-256 signatures. The tenant-template SQL integration test now checks valid, invalid, uppercase and expired HMAC cases.
