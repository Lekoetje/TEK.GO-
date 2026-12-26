# send-calendar-reminders v9 — Security Regression Checklist

**Purpose:** Verify that the repository implementation preserves deployed Edge Function v9 cron authentication and fails closed before claiming reminders.
**Source provenance:** Exact `index.ts` recovered from deployed Supabase function `send-calendar-reminders`, version 9.
**Deployed source SHA-256:** `33a920a66a4a34b0413499d68dbebf503f044751f871597f28f869b86c4ab9be`
**Deployment setting observed:** `verify_jwt = true`; `import_map = false`.
**Execution status:** NOT RUN. This checklist is for an isolated test/staging project. Do not run against production because valid cases can send email and claim real reminders.

## Security contract

1. Edge Function gateway JWT verification remains enabled.
2. HTTP method must be POST.
3. Required headers:
   - `x-tekgo-cron-timestamp`
   - `x-tekgo-cron-signature`
4. Timestamp syntax: at least 10 decimal digits. Freshness/expiry is delegated to `verify_tekgo_reminder_cron`.
5. Signature syntax: 64 hexadecimal characters. Cryptographic verification is delegated to `verify_tekgo_reminder_cron`.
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
- Auth headers: service-role `apikey` and bearer token
- Expected result: JSON boolean `true` only for a valid, unexpired signature.

The verifier's SQL/function body, HMAC message canonicalization, hash algorithm, timestamp tolerance, replay protection, secret storage location/name, and rotation process were not recoverable through the available read-only Edge Function source endpoint. They must be inspected from an authoritative source before declaring the HMAC chain fully reproducible. Do not guess these details or create a replacement verifier based on assumptions.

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
- Cron scheduler definition, invocation URL, JWT credential source, and header-generation logic.
- Required function runtime/Deno compatibility and any deployment-specific settings not exposed by the retrieved function metadata.

## Evidence record

- Source was replaced in the repository with the exact deployed v9 entrypoint content, not a reconstructed approximation.
- Source comparison before replacement showed the repository omitted timestamp/signature header validation and verifier RPC call before claiming reminders.
- Repository outer catch previously returned the raw exception message; deployed v9 logs the error and returns `{"error":"Reminder processing failed."}`.
- Static readback and regression execution are pending. No runtime tests have been run as part of this repository-only task.
