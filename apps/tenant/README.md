# Tenant application bootstrap

This folder contains the tenant-routing bootstrap layer for the future independent-firm application.

- It resolves the current HTTPS origin through the central control plane's public `tenant_route_lookup(p_canonical_origin)` RPC.
- It rejects unknown, suspended, unverified, malformed, or origin-mismatched tenant configuration.
- It creates a browser client using only the tenant project's publishable key.
- It does not contain service-role keys, database passwords, OAuth secrets, or tenant data.
- `window.TEKGO_CONTROL_PLANE_CONFIG` must be injected by the Cloudflare deployment environment with the control-plane project URL and publishable key.
- The bootstrap sets `window.tekGoTenantReady` to a promise. The tenant app must await it before initializing workspace UI.
- The existing root `index.html` remains the protected shared test/pitch app and has not been switched to this bootstrap.

The control-plane project has not yet been created. This module is not production-ready until a clean tenant project and control-plane project are available for integration tests.

## Tenant-only workspace entry

The root-level `tenant.html` is the tenant workspace copy. It removes platform-owner dashboard functions and does not call owner/control-plane RPCs. It loads this bootstrap before initializing the tenant Supabase client.

For first-administrator onboarding, the invitation link carries a one-time `admin_invite` token. The bootstrap uses that token only to resolve the provisioning tenant's public project configuration. After the invited user verifies email and signs in, `tenant.html` calls `bootstrap_first_firm_admin`; the tenant-side transaction creates the first active admin membership and activates the tenant firm. The browser binds the temporary invitation to that Auth user in session storage until central confirmation completes.

The original root `index.html` remains the shared test/pitch app and is not the tenant deployment target.
