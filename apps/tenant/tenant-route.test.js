import assert from "node:assert/strict";
import test from "node:test";
import { validateControlPlaneConfig, validateTenantRoute } from "./tenant-route.js";

const projectUrl = "https://abcdefghijklmnopqrst.supabase.co";
const publishableKey = "sb_publishable_" + "a".repeat(32);
const origin = "https://firm.example";
const validRoute = {
  project_url: projectUrl,
  publishable_key: publishableKey,
  canonical_origin: origin,
  origin_id: "tekgo-primary",
  template_version: "1.0.0",
  bootstrap_required: true,
};

test("accepts a canonical tenant route with a valid Supabase project and public key", () => {
  const route = validateTenantRoute(validRoute, origin);
  assert.equal(route.projectUrl, projectUrl);
  assert.equal(route.bootstrapRequired, true);
  assert.equal(Object.isFrozen(route), true);
});

test("rejects mismatched origins and non-canonical browser origins", () => {
  assert.equal(validateTenantRoute(validRoute, "https://other.example"), null);
  assert.equal(validateTenantRoute(validRoute, "https://firm.example/"), null);
  assert.equal(validateTenantRoute({ ...validRoute, canonical_origin: "http://firm.example" }, origin), null);
});

test("rejects non-Supabase or non-canonical tenant project URLs", () => {
  const alphanumericRefUrl = "https://abc123def456ghi789jk.supabase.co";
  assert.equal(validateTenantRoute({ ...validRoute, project_url: alphanumericRefUrl }, origin).projectUrl, alphanumericRefUrl);
  assert.equal(validateTenantRoute({ ...validRoute, project_url: "https://evil.example" }, origin), null);
  assert.equal(validateTenantRoute({ ...validRoute, project_url: projectUrl + "/path" }, origin), null);
});

test("rejects malformed public keys, origin IDs, versions and bootstrap flags", () => {
  assert.equal(validateTenantRoute({ ...validRoute, publishable_key: "not-a-key-with-enough-length" }, origin), null);
  assert.equal(validateTenantRoute({ ...validRoute, origin_id: "../wrong" }, origin), null);
  assert.equal(validateTenantRoute({ ...validRoute, template_version: "1.0.0-extra" }, origin), null);
  assert.equal(validateTenantRoute({ ...validRoute, bootstrap_required: "false" }, origin), null);
});

test("accepts legacy anon JWTs for older Supabase projects", () => {
  const legacy = "eyJhbGciOiJIUzI1NiJ9.eyJyb2xlIjoiYW5vbiJ9.signature";
  assert.ok(validateTenantRoute({ ...validRoute, publishable_key: legacy }, origin));
});

test("control-plane config requires a canonical Supabase URL and public key", () => {
  assert.equal(validateControlPlaneConfig({ url: projectUrl, publishableKey }), true);
  assert.equal(validateControlPlaneConfig({ url: "http://abcdefghijklmnopqrst.supabase.co", publishableKey }), false);
  assert.equal(validateControlPlaneConfig({ url: projectUrl + "/path", publishableKey }), false);
  assert.equal(validateControlPlaneConfig({ url: "https://evil.example", publishableKey }), false);
  assert.equal(validateControlPlaneConfig({ url: projectUrl, publishableKey: "not-a-key" }), false);
});
