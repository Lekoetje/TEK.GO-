import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(path, "utf8");
const html = read("index.html");
const registry = read("supabase/migrations/20261229000100_owner_platform_registry_rpcs.sql");
const registration = read("supabase/migrations/20261229000200_owner_firm_request_registration.sql");
const activation = read("supabase/migrations/20261229000300_owner_firm_activation_lifecycle.sql");
const readiness = read("supabase/migrations/20261229000400_tenant_database_readiness_reporting.sql");
const linking = read("supabase/migrations/20261229000500_owner_link_existing_tenant_project.sql");

const inlineScripts = [...html.matchAll(/<script>([\s\S]*?)<\/script>/gi)];
assert.ok(inlineScripts.length > 0, "index.html must contain an inline application script");
new Function(inlineScripts.at(-1)[1]);
console.log("PASS: Owner application JavaScript parses");

assert.ok(html.includes("let sb=window.tekGoSupabaseClients?.restore()?.remembered||null,authListenerClient=null;"), "Firm Supabase client and auth listener must be initialized from the saved tenant before startup");
console.log("PASS: Firm tenant client and auth listener are initialized before session restoration");

assert.match(html, /id="platformOwnerMfaEnroll"/);
assert.match(html, /auth\.mfa\.enroll\(\{factorType:"totp"/);
assert.match(html, /auth\.mfa\.challenge\(\{factorId:platformMfaEnrollment\.id\}\)/);
assert.match(html, /auth\.mfa\.verify\(\{factorId:platformMfaEnrollment\.id,challengeId:challenge\.id,code\}\)/);
assert.match(html, /auth\.mfa\.challenge\(\{factorId:factor\.id\}\)/);
console.log("PASS: Owner login supports secure first-time authenticator enrollment and subsequent MFA challenges");

assert.ok(!html.includes("let platformMfaChallenge=null;\\\\nlet platformMfaEnrollment=null;"), "Owner application script must not contain a literal escaped line break");
assert.equal((html.match(/!\/\^\\d\{6\}\$\/\.test\(code\)/g) || []).length, 2, "Both owner MFA handlers must validate six numeric digits");
assert.match(html, /id="platformOwnerEmail" type="email"[^>]*required/);
assert.match(html, /signInWithPassword\(\{email,password\}\)/);
console.log("PASS: Owner startup, numeric MFA validation and multi-owner email sign-in regressions");

assert.match(html, /id="ownerDashboard"/);
assert.match(html, /id="ownerFirmSearch"/);
assert.match(html, /id="ownerCreateForm"/);
assert.match(html, /Total firms/);
assert.match(html, /All firms/);
assert.match(html, /Regenerate key/);
assert.ok(!html.includes('${esc(f.slug)}'), "Owners Dashboard must not expose or request a firm slug");
console.log("PASS: Simple Owners Dashboard layout, manual firm entry, firm search and no slug display");

const platformStart = html.indexOf("async function renderPlatformOwnerDashboard(){");
const platformEnd = html.indexOf("\nfunction ", platformStart + 20);
assert.ok(platformStart >= 0 && platformEnd > platformStart, "Actual platform owner dashboard renderer must exist");
const platformDashboard = html.slice(platformStart, platformEnd);
for (const technicalField of ["Firm slug", "Supabase region", "Approved template release", "Canonical app origin", "platformOwnerCreateFirm"]) {
  assert.ok(!platformDashboard.includes(technicalField), "Actual owner dashboard must not expose " + technicalField);
}
for (const simpleFeature of ["Total firms", "Pending setup", "All firms", "Search firms...", "Recent activity", "owner_list_platform_registry_firms"]) {
  assert.ok(platformDashboard.includes(simpleFeature), "Actual owner dashboard is missing " + simpleFeature);
}
assert.match(platformDashboard, /data-owner-action="edit"/);
assert.match(platformDashboard, /data-owner-action="link"/);
assert.match(platformDashboard, /owner_link_tenant_project/);
assert.match(platformDashboard, /20-character Supabase project reference/);
assert.match(platformDashboard, /readiness will remain pending/);
assert.match(platformDashboard, /data-owner-action="suspend"/);
assert.match(platformDashboard, /data-owner-action="activate"/);
assert.match(platformDashboard, /owner_list_platform_readiness/);
assert.match(platformDashboard, /id="platformFirmRegisterForm"/);
assert.match(platformDashboard, /owner_create_firm_request/);
assert.match(platformDashboard, /owner_list_approved_template_releases/);
assert.match(platformDashboard, /crypto\.randomUUID\(\)/);
assert.match(platformDashboard, /name\.normalize\("NFKD"\)/);
assert.ok(!platformDashboard.includes('name="firm_slug"'), "Firm slug must be generated internally, not requested from the owner");
console.log("PASS: Actual signed-in platform owner dashboard is simplified and retains safe firm management/readiness controls");
console.log("PASS: Firm registration uses approved releases, idempotent requests and internally generated slugs");



const ownerRpcs = [...new Set(
  [...html.matchAll(/platformClient\.rpc\(["'](owner_[^"']+)["']/g)].map((m) => m[1])
)];
assert.ok(ownerRpcs.length > 0, "Owner dashboard must reference owner RPCs");
const migrations = [registry, registration, activation, readiness, linking].join("\n");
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
  "tp.readiness_status = 'ready'",
  "tp.readiness_checked_at is not null",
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
console.log("PASS: Activation is owner-only and checks project, database readiness, origin, license and administrator readiness");

assert.match(html, /data-owner-action="activate"/);
assert.match(html, /owner_list_platform_readiness/);
assert.match(html, /Database readiness/);
assert.match(html, /disabled title="Database readiness checks must pass before activation"/);
assert.match(html, /Needs attention/);
assert.match(html, /setInterval\(\(\)=>/);
assert.match(html, /},30000\)/);
assert.match(html, /clearInterval\(platformOwnerReadinessTimer\)/);
console.log("PASS: Dashboard displays readiness, disables premature activation and refreshes status automatically");

for (const check of ["database","schema","security","storage","auth","functions"]) {
  assert.ok(readiness.includes("'" + check + "'"), "Missing tenant readiness check: " + check);
}
assert.match(readiness, /p_worker_id/);
assert.match(readiness, /p_lease_token/);
assert.match(readiness, /j\.state = 'VERIFYING'/);
assert.match(readiness, /new\.project_status := 'ready'/);
assert.match(readiness, /new\.project_status := 'creating'/);
assert.match(readiness, /new\.project_status <> 'suspended'/);
console.log("PASS: Readiness reports are tied to the active provisioning worker lease and exact project/template");

for (const [name, sql] of [
  ["registry", registry],
  ["registration", registration],
  ["activation", activation],
  ["readiness", readiness],
  ["linking", linking]
]) {
  assert.match(sql.trimEnd(), /commit;$/i, name + " migration must close its transaction");
  assert.equal((sql.match(/\$\$/g) || []).length % 2, 0, name + " migration has unbalanced $$ delimiters");
  assert.equal((sql.match(/\$function\$/g) || []).length % 2, 0, name + " migration has unbalanced $function$ delimiters");
}
console.log("PASS: Migration transaction and dollar-quote structure checks");

assert.match(linking, /control\.is_platform_owner\(\)/);
assert.match(linking, /v_ref !~ '\^\[a-z0-9\]\{20\}\$'/);
assert.match(linking, /already linked to another firm/);
assert.match(linking, /readiness_status='pending'/);
assert.match(linking, /project_status='creating'/);
assert.match(linking, /public\.owner_link_tenant_project/);
assert.ok(!linking.includes("service_role"), "Project linking must not expose tenant service-role credentials");
console.log("PASS: Existing tenant project linking is owner-only, duplicate-safe and never claims readiness");
