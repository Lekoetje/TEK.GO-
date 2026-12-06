# TEK.Go — Legal Case Management System

TEK.Go is the digital case-management workspace for TEK Legal Chambers. The web application is a static frontend connected to Supabase for authentication, case records, document metadata, private file storage and shared calendar entries.

## Multi-firm tenancy

The database now supports separate firm workspaces in one TEK.Go deployment. Each firm's members, cases, document metadata, calendar entries, activity records and private storage paths are scoped to that firm by database row-level security.

The initial tenant is TEK Legal Chambers. New staff must register using that firm's invitation code; the firm's admin can view the code and approve only accounts registered to that firm. New registrations without a valid firm code are not attached to a workspace.

A new customer firm can be provisioned as a separate row in `public.firm_accounts`, then its first administrator is assigned a membership in `public.firm_members`. The same deployment can then host separate firms without sharing case data. The current membership model assigns one firm per login account.

## Main functions

- Sign in with an authorised firm account.
- View and manage case files.
- Upload, search, open and download case documents.
- Keep calendar dates linked to cases.
- Suggest existing case and document names while searching.

## Technology

- Frontend: HTML, CSS and JavaScript.
- Hosting and deployment: Cloudflare Workers.
- Authentication, database and private file storage: Supabase.
- The Supabase browser configuration uses a publishable key. Never put a Supabase secret or `service_role` key in this repository.

## Important feature boundaries

- Calendar reminder preferences can be saved, but automatic reminder emails are not yet being delivered. A scheduled server-side job and configured email sender are still required.
- Research Assistant currently provides a place to enter a research question and display a note during the active session. It does not yet perform online legal research or AI analysis, and research notes are not yet saved as persistent Supabase records.
- No OCR is enabled. Document details are entered and reviewed by users.
- Activity history is stored in the Supabase activity log for selected actions; it is not a complete tamper-proof audit trail.

## Security and operational readiness

Access to case information depends on Supabase authentication, active firm membership and the database/storage access policies. Before using TEK.Go for live confidential client matters, the firm should verify all member permissions and policies, test account recovery and deletion workflows, establish independent backups and recovery procedures, and review audit, retention and applicable data-protection requirements.

Use non-confidential test records when demonstrating the system. Do not treat a successful deployment as proof that every operational or security control has been independently audited.

## Run locally

Serve this folder with a static web server, then open its local URL. For example:

```bash
python -m http.server 8000
```

The Supabase JavaScript client is loaded from jsDelivr at the version referenced in `index.html`.

## Publish

Deploy the application through the Cloudflare Workers project. Ensure the Supabase Auth site URL and redirect URLs match the production Cloudflare domain.
