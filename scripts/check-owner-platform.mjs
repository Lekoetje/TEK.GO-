import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const html = read("../index.html");
const registry = read("../supabase/migrations/20261229000100_owner_platform_registry_rpcs.sql");
const registration = read("../supabase/migrations/20261229000200_owner_firm_request_registration.sql");
const activation = read("../supabase/migrations/20261229000300_owner_firm_activation_lifecycle.sql");

const inlineScripts = [...html.matchAll(/<script>([\s\S]*?)<\/script>/gi)];
assert.ok(inlineScripts.length > 0, "index.html must contain an inline application script");
new Function(inlineScripts.at(-1)[1]);
console.log("PASS: Owner application JavaScript parses");

const ownerRpcs = [...new Set(
  [...html.matchAll(/platformClient\.rpc\(["'](owner_[^"']+)["']/g)].map((m) => m[1])
)];
assert.ok(ownerRpcs.length > 0, "Owner dashboard must reference owner RPCs");
const migrations = [registry, registration, activation].join("\n");
for (const rpc of ownerRpcs) {
  assert.ok(
    migrations.includes("function public." + rpc + "("),
    "Missing public migration wrapper for " + rpc
  );
}
console.log("PASS: Every Owner dashboard RPC has a migration wrapper");

assert.match(registration, /values\(v_firm_id,v_name,v_slug,v_email,'provisioning'/);
assert.match(registration, /rv\.release_state\s*=\s*'approved'/);
assert.match(registration, /idempotency_key\s*=\s*p_idempotency_key/);
console.log("PASS: Firm registration starts Pending Setup and requires an approved release");

for (const condition of [
  "o.status = 'verified'",
  "o.verified_at is not null",
  "tp.project_status in ('ready','suspended')",
  "l.status in ('trial','active')",
  "i.revoked_at is null",
  "i.consumed_at is not null",
  "i.admin_user_id is not null",
  "i.admin_email_confirmed_at is not null",
  "i.bootstrap_completed_at is not null"
]) {
  assert.ok(activation.includes(condition), "Activation readiness guard missing: " + condition);
}
assert.match(activation, /control\.is_platform_owner\(\)/);
console.log("PASS: Activation is owner-only and checks project, origin, license and administrator readiness");

assert.match(html, /data-owner-action="activate"/);
assert.doesNotMatch(html, /disabled title="Complete tenant setup before activation"/);
console.log("PASS: Pending firms can request activation; database guard decides eligibility");

for (const [name, sql] of [
  ["registry", registry],
  ["registration", registration],
  ["activation", activation]
]) {
  assert.match(sql.trimEnd(), /commit;$/i, name + " migration must close its transaction");
  assert.equal((sql.match(/\$\$/g) || []).length % 2, 0, name + " migration has unbalanced $$ delimiters");
  assert.equal((sql.match(/\$function\$/g) || []).length % 2, 0, name + " migration has unbalanced $function$ delimiters");
}
console.log("PASS: Migration transaction and dollar-quote structure checks");
