# Live database inventory provenance

Captured: 2026-12-26  
Source project: `uqmvyivngvmmdafwiyuy` (existing shared TEK.Go test/pitch backend)  
Capture method: read-only catalog queries through the Supabase database connector.  
Companion artifact: `reconstructed-live-database-inventory-2026-12-26.json`.

## What is now recovered

The JSON snapshot records the live database's public tables, columns, types, defaults, nullability, constraints, indexes, RLS flags, function definitions and ACL metadata, RLS policies, triggers, private Storage bucket configuration, cron job SQL, and installed extension names/versions.

Snapshot counts at capture:
- 12 public application tables.
- 16 functions in `public` and `private`.
- 23 RLS policies across `public` and `storage`.
- 2 public-table triggers.
- 1 private Storage bucket.
- 2 cron jobs.
- 7 installed extensions.

The Supabase migration ledger reports 21 applied migrations. The original SQL source files remain unrecovered (0/21). This inventory is a snapshot of the current resulting state; it is not a substitute for the historical migration chain.

## Known omissions / limits

The snapshot intentionally does not include row data, Auth user records, any secret values, decrypted Vault contents, SMTP credentials, service-role keys, OAuth secrets, or database passwords.

The available read-only interfaces did not expose a complete Auth project configuration export (providers, SMTP settings, verification policy, site URL and redirect allowlist). Edge Function secret names and non-secret runtime configuration must still be reconciled separately. Some Supabase-managed system configuration is not represented by application SQL catalogs.

The live database contains two active firms (TEK Legal Chambers and Tender Market) and must not be used as a clean tenant template. The snapshot includes legacy platform-owner and shared-firm functions that must be separated from the future control plane before a tenant baseline is accepted.

## Reconstruction policy

- Never label reconstructed SQL as an original historical migration.
- Preserve this read-only inventory as evidence.
- Generate a separately named and versioned reconstructed baseline only after independent review of object dependencies, ACLs, RLS policies, Storage policies, triggers, event triggers, cron, and extension prerequisites.
- Validate the baseline in a disposable clean Supabase project before any client tenant is provisioned.
- Do not execute this snapshot against the source project or overwrite the live migration history.
- Existing firms and their data remain untouched during recovery.

## Current gate

<badge>NOT PROVISIONING READY</badge>

This inventory materially improves recovery, but a reproducible clean-project baseline, Auth setup contract, complete secret/config inventory, and successful isolated provisioning tests are still required.
