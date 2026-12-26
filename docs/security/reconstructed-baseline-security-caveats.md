# Reconstructed shared-project baseline — security caveats

This reference SQL was generated from the current live catalog inventory. It is a recovery artifact, not an approved clean tenant template and not an instruction to apply it to the source project.

## Known legacy issues in the captured source state

1. **Join-code column exposure:** the live `firm_accounts` table has broad authenticated table access. Row-level security limits which firm row is visible but does not hide the `join_code` column from a user who can select that row.
2. **Owner RPC secret returns:** the live `owner_create_firm`, `owner_list_firms`, and `owner_rotate_firm_code` function definitions in the snapshot still return or expose join codes. The A20 feature-branch migration/frontend artifact was not applied to the live database at the time of this capture.
3. **Dropbox runtime parity:** deployed Dropbox function v13 remains live. The feature-branch authorization, atomic-state, origin-binding, runtime-config, and backup-path changes are not deployed. Its live secret/config state is not changed.
4. **Auth password protection:** Supabase's security advisor reports leaked-password protection disabled. The connector does not expose the complete Auth configuration surface to enable and verify this safely.
5. **Security-definer review:** the Supabase advisor reports seven SECURITY DEFINER functions callable by authenticated users. Each has an internal role check or restricted purpose in the captured definitions, but this still needs explicit negative authorization tests and ACL verification.
6. **Platform owner records:** the shared source project currently has two platform-owner records. They are not copied into a new tenant project. Platform-owner identities and global tenant management belong in the central control plane.
7. **Current data is not a template:** two firm records and existing case/calendar/activity/Dropbox data exist in the source project. No row data is included in the reconstructed SQL. Never use this source project as a clean tenant.

## Migration and runtime acceptance conditions

- Review and test the A20 join-code hardening migration in an isolated database before any execution.
- Apply the first-admin bootstrap design only to a clean tenant template after verifying atomicity and audit behavior.
- Run Dropbox Deno tests, PostgreSQL ACL/replay/concurrency tests, and end-to-end OAuth tests before deployment.
- Confirm the canonical app origin and origin ID through trusted server configuration.
- Recover Auth provider/SMTP/redirect settings and secret names/rotation procedure without exposing secret values.
- Re-run Supabase security advisors and verify that any remaining warnings are understood and accepted.

## Snapshot fidelity

The generated SQL preserves observed object definitions and table grants where available, but it does not include Auth project settings, secret values, data rows, Supabase-managed functions, complete default-privilege configuration, or a guaranteed clean-project extension setup. The custom RLS event trigger is documented but not recreated in the reference SQL; explicit RLS enablement is emitted for captured tables. This SQL has not been parsed or executed against a disposable database and must be treated as unvalidated until that test exists.
