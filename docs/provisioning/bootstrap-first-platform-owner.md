# First platform-owner bootstrap

1. Create the dedicated control-plane Supabase project. Do not reuse the shared TEK.Go test/pitch project.
2. Apply the reviewed control-plane foundation migration.
3. Create the designated platform-owner Auth user in Supabase Auth and verify its email.
4. Copy that user's Auth UUID into `bootstrap-first-platform-owner.sql` and run it once in the project's SQL Editor as postgres.
5. Deploy the control-plane frontend with `apps/control-plane/runtime-config.js` populated using only the control-plane project URL and publishable key.
6. Sign in and enroll a TOTP authenticator. Verify the factor and confirm the session reaches AAL2 before creating firms or approving releases.
7. Keep the service/secret key only in the Cloudflare provisioner Worker secret store.

The bootstrap SQL is a one-time privileged operation. It must never be exposed as an anonymous/authenticated RPC or included in browser code.
