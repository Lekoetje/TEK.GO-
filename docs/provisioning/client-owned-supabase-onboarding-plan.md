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
- The live TEK.Go project is `uqmvyivngvmmdafwiyuy` in the linked Supabase account named `Primary`. It is active and healthy. No schema or production configuration was changed during this inspection.
- The live project has a shared-database firm model: `firm_accounts`, `firm_members`, `matter_cases`, `case_documents`, `case_folders`, `calendar_events`, `calendar_reminders`, `activity_logs`, Dropbox backup tables, and platform-owner records.
- The live project reports 21 applied migrations. The repository's `main` branch currently has no `supabase/migrations` directory or committed SQL migration history. The project has two active Edge Functions: `send-calendar-reminders` and `dropbox-backup`.
- The existing private `case-files` bucket has a 50 MiB per-file limit and accepts PDF, common Office formats, and image formats.
- README currently describes a single deployment with firms separated by row-level security in one Supabase project. That is not the newly agreed client-owned-project model.

## Target architecture

1. **Control plane (owner's existing TEK.Go project):** retain owner identity, firm registration, subscription/status metadata, tenant connection registry, onboarding state, and non-confidential platform metrics only.
2. **Tenant plane (client-owned Supabase project):** each firm stores its own Auth users, case data, documents, calendar, activity records, Storage objects, and tenant-specific integrations.
3. **Application:** one shared Cloudflare deployment serves all firms. It resolves the firm from a verified tenant route/domain, obtains only that tenant's public project URL and publishable key, and creates a tenant-specific Supabase client. The owner dashboard remains connected to the control plane.
4. **Secrets:** never store or expose a tenant's service-role/secret key in browser code, the central registry, GitHub, or Cloudflare client-side configuration.
5. **Support:** no standing owner access to tenant databases or documents. A client-initiated, time-bounded support grant is required for privileged technical access.

## Recommended client authorisation and installation model

Prefer a Supabase OAuth integration over asking clients for a database password, service-role key, or personal access token.

- Publish a TEK.Go Supabase OAuth app and request only the scopes needed for project verification and installation.
- Ask each client to create their project first, then click **Connect Supabase** and authorise only that project where project-scoped grants are available.
- Use PKCE and server-side token exchange. Keep OAuth client secrets and access/refresh tokens out of browser code.
- Use the Management API for permitted setup tasks and the database SQL endpoint for versioned schema installation.
- Keep the initial installation grant separate from ongoing support permission. Revoke the installation grant after successful setup unless the client explicitly chooses to retain it for maintenance.
- Supabase scoped OAuth project selection is currently in public alpha; availability is per app and may require Supabase approval. Do not make this the only onboarding path until access is confirmed. Provide a client-run SQL/installation fallback.
- Do not request broad organisation-wide access by default. The client should understand the scopes, project selection and revocation path before consenting.

## Safe onboarding sequence

1. Owner creates a pending firm record and sends the firm a secure setup invitation.
2. Client creates and owns their Supabase organisation and project, selects region/plan, and retains billing control.
3. Client connects the project through TEK.Go's Supabase OAuth flow (or the documented client-run fallback). Do not request their password or service-role key.
4. Installer preflights project status, database version, required API scopes, and existing objects; it must stop safely if it detects conflicting schema or an already-installed incompatible template.
5. Installer applies the versioned TEK.Go tenant baseline: schema, indexes, constraints, RLS policies, private Storage bucket/policies, Auth configuration, and required Edge Functions/configuration.
6. Installer records the template version and runs verification checks. It must be idempotent and resumable after failure.
7. Client designates the first firm administrator. The invitation is created within the tenant project, not in the owner's control-plane Auth.
8. Owner marks the firm active only after tenant health and security checks pass.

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
