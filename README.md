# TEK.Go — Legal Case Management System

TEK.Go is the digital case-management workspace for TEK Legal Chambers. The web application is a static frontend connected to Supabase for authentication, case records, document metadata, private file storage and shared calendar entries.

## Main functions

- Sign in with an authorised firm account.
- View and manage case files.
- Upload, search, open and download case documents.
- Keep calendar dates linked to cases.
- Suggest existing case and document names while searching.

## Technology

- Frontend: HTML, CSS and JavaScript.
- Hosting: Netlify (connected to the GitHub `main` branch).
- Authentication, database and private file storage: Supabase.
- The Supabase browser configuration uses a publishable key. Never put a Supabase secret or `service_role` key in this repository.

## Important feature boundaries

- Calendar reminder preferences can be saved, but automatic reminder emails are not yet being delivered. A scheduled server-side job and configured email sender are still required.
- Research Assistant currently provides a place to enter a research question and display a note during the active session. It does not yet perform online legal research or AI analysis, and research notes are not yet saved as persistent Supabase records.
- No OCR is enabled. Document details are entered and reviewed by users.
- Activity history in the current interface is browser-local, not a complete server-side audit log.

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

Netlify can deploy the site from the GitHub `main` branch. Ensure the Supabase Auth site URL and redirect URLs match the deployed domain.
