import { validateTenantRoute, validateControlPlaneConfig } from "./tenant-route.js";

const valid = {
  project_url: "https://abcdefghijklmnopqrst.supabase.co",
  publishable_key: "sb_publishable_12345678901234567890",
  canonical_origin: "https://firm.example",
  origin_id: "tekgo-primary",
  template_version: "1.0.0",
  bootstrap_required: false,
};

function assert(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

Deno.test("accepts tenant config only for the exact verified canonical origin", () => {
  assert(validateTenantRoute(valid, "https://firm.example")?.originId === "tekgo-primary", "valid tenant route rejected");
  assert(validateTenantRoute({ ...valid, bootstrap_required: true }, "https://firm.example")?.bootstrapRequired === true, "invitation bootstrap state rejected");
  assert(validateTenantRoute(valid, "https://attacker.example") === null, "origin mismatch accepted");
});

Deno.test("rejects non-HTTPS project URLs, credentials, paths and missing keys", () => {
  for (const route of [
    { ...valid, project_url: "http://tenant-project.supabase.co" },
    { ...valid, project_url: "https://user:pass@tenant-project.supabase.co" },
    { ...valid, project_url: "https://abcdefghijklmnopqrst.supabase.co/path" },
    { ...valid, publishable_key: "" },
    { ...valid, origin_id: "BAD ID" },
    { ...valid, template_version: "latest" },
  ]) assert(validateTenantRoute(route, "https://firm.example") === null, "invalid tenant route accepted");
});

Deno.test("validates control-plane bootstrap configuration", () => {
  assert(validateControlPlaneConfig({ url: "https://abcdefghijklmnopqrst.supabase.co", publishableKey: "sb_publishable_12345678901234567890" }), "valid control-plane config rejected");
  assert(!validateControlPlaneConfig({ url: "http://control.supabase.co", publishableKey: "sb_publishable_12345678901234567890" }), "HTTP control-plane URL accepted");
  assert(!validateControlPlaneConfig({ url: "https://abcdefghijklmnopqrst.supabase.co/path", publishableKey: "sb_publishable_12345678901234567890" }), "path-bearing control-plane URL accepted");
});
