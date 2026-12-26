# Platform Control Centre

Separate owner-only application for the future dedicated control-plane Supabase project.

- Uses only the control-plane project's public URL and publishable key in the browser.
- Requires a registered platform owner and MFA assurance level `aal2`; the database checks `auth.jwt()->>'aal'` server-side for owner RPCs.
- Creates firm provisioning requests through `owner_create_firm_request`.
- Lists only approved template releases and firm/provisioning status through owner-only RPCs.
- Infrastructure cost quotes must be entered before a worker can claim a job. A zero-cost quote is automatically recorded as zero; non-zero quotes require an explicit exact-amount approval.
- Supports license/trial updates and firm suspension/reactivation through owner-only RPCs.
- Does not store service-role keys, Management API tokens, tenant service keys, database passwords, OAuth secrets, or customer case data.

## Deployment

Inject `window.TEKGO_CONTROL_PLANE_CONFIG` with the dedicated control-plane project's URL and publishable key in `runtime-config.js`. Do not deploy this app against the existing shared test/pitch project. The dedicated control-plane project has not yet been created, and no template release is currently approved, so firm creation is intentionally blocked.
