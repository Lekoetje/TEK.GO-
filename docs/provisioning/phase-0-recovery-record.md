# TEK.Go master-template recovery record

**Record version:** 0.1.0  
**Template:** TEKGO-TENANT-TEMPLATE  
**Status:** INCOMPLETE — not approved for provisioning  
**Source project:** `uqmvyivngvmmdafwiyuy`  
**Branch:** `feat/owner-dashboard-navigation`  
**Branch head inspected:** `4bc319e8f6c2aa8891e9cec7f53d2a54dbb73980`

## Confirmed inventory

- 21 applied migration records; original SQL files were not found in the repository or recovered from the available migration-history interface.
- 12 public tables; all have RLS enabled.
- 20 public RLS policies and 3 Storage policies recorded in the Phase 0 inspection report.
- `firm_members.user_id` is the primary key.
- Two existing firms: TEK Legal Chambers and Tender Market. Their data must remain untouched.
- Private `case-files` bucket; 50 MB limit; document/image allowlist and three firm-scoped policies.
- Edge Functions: `send-calendar-reminders` v9 and `dropbox-backup` v13.
- Scheduled tasks: daily calendar archival and reminder processing every five minutes.
- Extensions: `pg_cron`, `pg_net`, `pg_stat_statements`, `pgcrypto`, `plpgsql`, `supabase_vault`, `uuid-ossp`.

## Recovered source

The deployed `dropbox-backup` v13 entrypoint was retrieved read-only and added at:

`supabase/functions/dropbox-backup/index.ts`

The file is a recovered deployment snapshot, not a claim that it is the original source-control version. Review it against current runtime configuration before reuse. It references environment-variable names only; no secret values are included.

The existing `send-calendar-reminders` source remains in the repository. Its deployed v9 version should be diffed and validated before template release.

## Migration source status

The 21 migration names and order are known, but their original SQL source files were not recoverable from the repository or the read-only migration listing. **No historical migration files have been fabricated.**

A future schema snapshot or reconstructed baseline must:
1. use a clearly new filename/version;
2. state that it is reconstructed, not historical;
3. be generated from an authoritative schema export or verified object definitions;
4. be reviewed against the live schema before it is used for a clean tenant.

## Known branch artifacts

- A20 join-code SQL and regression checklist are present as review artifacts.
- First-firm-administrator migration and checklist are present as review artifacts.
- Neither migration artifact is represented as applied to the live project.
- A20 grants and first-admin permission decisions require Lead Architect review before inclusion in a tenant template.

## Outstanding blockers

1. Original migration SQL / authoritative complete schema source.
2. Full Auth configuration: SMTP, email verification, site URL and redirect allowlist.
3. Complete environment-variable and secret-name inventory for every deployed function/job; values must remain outside GitHub.
4. Review and test recovered Dropbox function source.
5. Verify exact cron definitions, function settings, grants, RLS, triggers, Storage settings and extension configuration in a reproducible source package.
6. Confirm whether any platform-level settings or external integrations are required beyond the items inventoried.

## Recovery safety

This commit changes repository documentation and adds the recovered function source only. It does not execute SQL, alter Supabase, change existing firm data, create projects, deploy functions, merge branches or switch branches.
