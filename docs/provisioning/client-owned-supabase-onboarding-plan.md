# Client-owned Supabase onboarding — implementation plan

## Decision

TEK.Go will use one owner-controlled application codebase and one Cloudflare application deployment. Each client law firm will own its own Supabase organisation, project, billing, database, Auth users, and Storage files. TEK.Go's platform owner will not receive standing administrator access to a client's Supabase project. Technical support access must be explicitly granted by the client, scoped to the task, and revoked afterwards.

The existing TEK.Go installation remains the platform owner's own firm / control-plane environment. It must not be migrated or repurposed as a client tenant during this work.

## Confirmed baseline (read-only inspection, 2026-12-26)

- Repository: `Lekoetje/TEK.GO-`, default branch `main`.
- Work branch: `feat/client-owned-supabase-onboarding`.
- Main branch head at start: `81c97f32999eed4351d5e996d342fc4e27f23fe8`.
- Browser configuration in `supabase-config.js` hardcodes the existing TEK.Go project URL and publishable key.
- The Owner Dashboard in `index.html` currently calls `owner_create_firm`, `owner_list_firms`, `owner_set_firm_status`, and `owner_rotate_firm_code` against that same Supabase client.
- The live TEK.Go project has an existing shared-database firm model: `firm_accounts`, `firm_members`, `matter_cases`, `case_documents`, `case_folders`, `calendar_events`, `calendar_reminders`, `activity_logs`, Dropbox backup tables, and platform-owner records.
- The live project reports 21 applied migrations. The repository's `main` branch currently has no `supabase/migrations` directory or committed SQL migration history. The project has two active Edge Functions: `send-calendar-reminders` and `dropbox-backup`.
- README currently describes a single deployment with firms separated by row-level security in one Supabase project. That is not the newly agreed client-owned-project model.

## Target architecture

1. **Control plane (owner's existing TEK.Go project):** retain owner identity, firm registration, subscription/status metadata, tenant connection registry, onboarding state, and non-confidential platform metrics only.
2. **Tenant plane (client-owned Supabase project):** each firm stores its own Auth users, case data, documents, calendar, activity records, Storage objects, and tenant-specific integrations.
3. **Application:** one shared Cloudflare deployment serves all firms. It resolves the firm from a verified tenant route/domain, obtains only that tenant's public project URL and publishable key, and creates a tenant-specific Supabase client. The owner dashboard remains connected to the control plane.
4. **Secrets:** never store or expose a tenant's service-role/secret key in browser code, the central registry, GitHub, or Cloudflare client-side configuration.
5. **Support:** no standing owner access to tenant databases or documents. A client-initiated, time-bounded support grant is required for privileged technical access.

## Safe onboarding sequence

1. Owner creates a pending firm record and sends the firm a secure setup invitation.
2. Client creates and owns their Supabase organisation and project, selects region/plan, and retains billing control.
3. Client supplies/authorises the project URL and publishable key through a secure setup flow. Do not request their password or service-role key.
4. Client executes or explicitly authorises the signed TEK.Go tenant installation package. The package must install the complete baseline schema, indexes, RLS policies, Storage bucket and Storage policies, Auth configuration guidance, and required Edge Functions/secrets setup instructions.
5. Installer records an installation/template version and runs verification checks.
6. Client designates the first firm administrator. The invitation is created within the tenant project, not in the owner's control-plane Auth.
7. Owner marks the firm active only after tenant health and isolation checks pass.

## Critical implementation gates

- Recover and version the complete existing TEK.Go schema and operational configuration before producing a tenant installer. Do not infer a baseline from only table names or apply reconstructed SQL to the live owner's project.
- Recover the full definitions of all 21 applied migrations, functions, triggers, policies, Storage configuration, Auth settings, extensions, Vault secrets, cron jobs, and Edge Function source/configuration. The current GitHub main branch does not contain the applied migration files.
- Decide the tenant route/domain strategy and verify that a tenant cannot select another firm's project by editing browser storage or URL parameters.
- Separate control-plane and tenant clients in the application. Audit every existing use of the global Supabase client before routing firm operations to tenant clients.
- Do not let the control plane store confidential case data, document names, or file contents.
- Provide an idempotent installer, preflight checks, verification, resumable failure handling, and an explicit uninstall/rollback policy.
- Provide a client-run or client-authorised method for provisioning. Never ask clients to disclose a service-role key or personal Supabase password.
- Test two client-owned test projects. Prove Auth, database, Storage, Edge Function and application routing isolation.
- Do not merge to `main`, deploy to Cloudflare, change the existing TEK.Go Supabase project, or onboard a paying firm until the user explicitly approves those separate actions.

## Immediate next work

1. Recover a faithful, version-controlled baseline from the existing project (read-only export/introspection).
2. Build a reproducible tenant installation package and verify it against an empty test Supabase project.
3. Add the control-plane tenant registry and client connection/onboarding UI on this feature branch.
4. Refactor the application to keep owner/control-plane operations separate from tenant operations.
5. Run two-tenant security and onboarding tests before any production release.
