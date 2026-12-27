# TEK.Go Tenant Account Baseline Template

Status: Reference baseline captured from the verified test/pitch tenant on 2026-12-27.
Scope: Account and firm-membership configuration only. This is a template specification, not a production tenant snapshot or a credential export.

## Initial firm administrator
- Create exactly one initial firm administrator using the administrator email supplied by the new firm.
- The initial administrator must have a confirmed Auth email.
- Create one firm membership for that Auth user with role `admin` and `active = true`.
- The administrator must be able to sign in and enter the firm's workspace.

## Other users
- Do not copy test users, personal emails, or memberships from the source tenant.
- New firm starts with no other user accounts or memberships.
- Additional users are invited/registered for that firm and approved by its administrator under the firm's own access process.

## Isolation and ownership
- Every firm receives its own Supabase project, Auth users, database, storage, and RLS policies.
- Do not copy source-tenant Auth users, passwords, sessions, documents, or customer records.
- Platform-owner support access is separate and requires the firm's explicit permission; it is not granted by making someone a firm admin.

## Validation checklist
- [ ] Exactly one initial firm admin exists.
- [ ] Admin email is confirmed.
- [ ] Admin membership is active and role is `admin`.
- [ ] Sign-in succeeds and workspace access is granted.
- [ ] A non-member cannot enter the workspace.
- [ ] No source-tenant users, sessions, or customer data were copied.
- [ ] Tenant isolation, RLS, storage policies, and recovery have been tested.

## Source baseline verification
The source test/pitch tenant was checked on 2026-12-27:
- `s.t.moteane@gmail.com`: `admin`, active membership, confirmed email.
- All other source memberships were deactivated for the user's requested single-account test.
- This source tenant still contains other Auth identities; they are not part of this reusable template.

## Important limitation
This document records the approved account baseline for future tenant provisioning. It does not itself provision a tenant or prove the full automated provisioning pipeline is complete. Provisioning must apply the complete versioned schema, Auth configuration, storage buckets, RLS policies, and application configuration, then pass the validation checklist above.
