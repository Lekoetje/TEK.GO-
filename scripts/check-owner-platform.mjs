import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(path, "utf8");
const html = read("index.html");
const registry = read("supabase/migrations/20261229000100_owner_platform_registry_rpcs.sql");
const registration = read("supabase/migrations/20261229000200_owner_firm_request_registration.sql");
const activation = read("supabase/migrations/20261229000300_owner_firm_activation_lifecycle.sql");
const readiness = read("supabase/migrations/20261229000400_tenant_database_readiness_reporting.sql");
const linking = read("supabase/migrations/20261229000500_owner_link_existing_tenant_project.sql");
const manual = read("supabase/migrations/20261229000600_manual_firm_registration_and_tenant_linking.sql");
const verification = read("supabase/migrations/20261229000700_manual_tenant_connection_verification.sql");
const activationStatus = read("supabase/migrations/20261229000800_sync_tenant_project_status_on_activation.sql");
const manualLinking = read("supabase/migrations/20261229000900_manual_link_without_provisioning_release_gate.sql");
const connectionAudit = read("supabase/migrations/20261229001000_fix_connection_audit_outcome.sql");
const unattendedMonitoring = read("supabase/migrations/20261230000100_unattended_tenant_connection_monitor.sql");
const usageReporting = read("supabase/migrations/20261230000200_tenant_usage_backup_reporting.sql");
const usageReceiver = read("supabase/functions/receive-tenant-usage-report/index.ts");
const tenantUsageTemplate = read("supabase/templates/tenant-usage-backup-reporting.sql");
const verifier = read("supabase/functions/verify-tenant-connection/index.ts");

const inlineScripts = [...html.matchAll(/<script>([\s\S]*?)<\/script>/gi)];
assert.ok(inlineScripts.length > 0, "index.html must contain an inline application script");
new Function(inlineScripts.at(-1)[1]);
console.log("PASS: Owner application JavaScript parses");
const landingStart = html.indexOf('<section class="landing-hero">');
const landingEnd = html.indexOf('<div class="login-overlay"', landingStart);
assert.ok(landingStart >= 0 && landingEnd > landingStart, "Public TEK.Go landing page boundaries must exist");
assert.ok(html.includes("<title>TEK.Go — Private Digital Filing System for Businesses</title>"), "Page title must identify TEK.Go as a business filing system");
assert.ok(html.includes('name="description" content="TEK.Go is a private, cloud-based digital filing system for businesses.'), "Search description must identify TEK.Go as a business filing system");
assert.ok(!html.includes("Legal Case Management System"), "Page title must not describe TEK.Go as a law-firm-only system");
const landing = html.slice(landingStart, landingEnd);
for (const text of [
  "PRIVATE DIGITAL FILING. REIMAGINED.",
  "Every file.",
  "private digital filing system",
  "Find files faster",
  "Protect business information",
  "Transport & Logistics",
  "Finance & Accounting",
  "Property & Construction",
  "HR & Administration",
  "Trade, Retail & Manufacturing",
  "Lekoetjeteboho@gmail.com",
  "Lekoetjerethabile@gmail.com",
  "+266 6362 1898",
  "+266 6335 0141",
  "Licensed under Lekoetje Technologies (Pty) Ltd",
  "wa.me/26663621898",
  "wa.me/26663350141",
  "tel:+26663621898",
  "tel:+26663350141"
]) assert.ok(landing.includes(text), `Public landing page must include: ${text}`);
assert.ok(!landing.includes("TEK Legal Chambers") && !landing.includes("Dolphin House") && !landing.includes("kalake@kp.co.ls"), "Public landing page must not show old law-firm identity or contact details");
assert.ok(landing.includes('id="benefits"') && landing.includes('id="industries"'), "Landing page must include benefits and industry sections");
console.log("PASS: TEK.Go public landing page presents the private business filing system and correct contact details");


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

assert.match(html, /id="platformOwnerApp"/);
assert.match(html, /id="platformOwnerLink"/);
assert.match(html, /id="platformFirmRegisterForm"/);
assert.match(html, /id="platformFirmRegisterName"/);
assert.match(html, /owner_list_platform_registry_firms/);
assert.match(html, /owner_register_firm/);
assert.match(html, /if\(b\.dataset\.page==="owner"\)\{openPlatformOwnerLogin\(\);return;\}/);
assert.match(html, /async function loadOwnerDashboard\(\)\{\s*openPlatformOwnerLogin\(\);/);
assert.ok(!html.includes('owner_list_firms'), "Legacy tenant-database firm listing RPC must not be used");
assert.ok(!html.includes('owner_create_firm'), "Legacy tenant-database firm registration RPC must not be used");
assert.ok(!html.includes('legacyLefikengId'), "No firm may be hidden by a hard-coded legacy exclusion");
console.log("PASS: All Owners Dashboard entry points use the central control-plane and retain every firm");

const platformStart = html.indexOf("async function renderPlatformOwnerDashboard(){");
const platformEnd = html.indexOf("\nfunction ", platformStart + 20);
assert.ok(platformStart >= 0 && platformEnd > platformStart, "Actual platform owner dashboard renderer must exist");
const platformDashboard = html.slice(platformStart, platformEnd);
for (const technicalField of ["Firm slug", "Canonical app origin", "platformOwnerCreateFirm"]) {
  assert.ok(!platformDashboard.includes(technicalField), "Actual owner dashboard must not expose " + technicalField);
}
for (const simpleFeature of ["Total firms", "Pending setup", "All firms", "Search firms...", "Recent activity", "owner_list_platform_registry_firms"]) {
  assert.ok(platformDashboard.includes(simpleFeature), "Actual owner dashboard is missing " + simpleFeature);
}
assert.match(platformDashboard, /data-owner-action="link"/);
assert.match(platformDashboard, /data-owner-action="details"/);
assert.match(platformDashboard, /data-owner-action="edit"/);
assert.match(platformDashboard, /data-owner-action="delete"/);
assert.match(platformDashboard, /data-owner-action="suspend"/);
assert.match(platformDashboard, /data-owner-action="activate"/);
assert.match(platformDashboard, /if\(action==="details"\)/);
assert.ok(!platformDashboard.includes("Platform firm ID:"), "Firm details should show relevant setup information rather than internal registry IDs");
assert.match(platformDashboard, /openModal\("Firm details"/);
assert.match(platformDashboard, /owner-detail-row/);
assert.match(platformDashboard, /openModal\("Edit firm"/);
assert.match(platformDashboard, /openModal\("Connect Supabase project"/);
assert.match(platformDashboard, /functions\.invoke\("verify-tenant-connection",\{body:\{firm_id:firmId\}\}\)/);

for (const field of ["project_ref", "region", "template_version", "publishable_key"]) {
  assert.ok(platformDashboard.includes('name="' + field + '"'), "Supabase connection form is missing " + field);
}
assert.ok(!/prompt\(/.test(platformDashboard), "Owner firm actions must use themed forms, not browser prompts");
assert.ok(!/confirm\(/.test(platformDashboard), "Owner firm confirmations must use the shared themed dialog");
assert.ok(platformDashboard.includes("Secret and service-role keys are not accepted."), "Supabase linking must reject secret and service-role keys");
assert.ok(platformDashboard.includes('payload.role==="anon"'), "Legacy Supabase keys must be verified as anon-role JWTs");
assert.ok(platformDashboard.includes("Enter a valid administrator email address."), "Firm edits must validate administrator email format");
assert.ok(platformDashboard.includes("if(linked){closeModal();await renderPlatformOwnerDashboard();"), "A verification failure after saving a project must not be reported as a failed link");
assert.match(html, /\.modal \.field input/);
assert.match(html, /\.owner-detail-row/);
assert.match(html, /\.owner-simple \.owner-actions\{display:grid;grid-template-columns:minmax\(0,1fr\);gap:8px/);
assert.match(html, /\.owner-simple \.owner-actions \.btn\{display:block;width:100%/);
assert.match(html, /border-radius:2px!important/);
assert.match(html, /\.owner-simple \.owner-actions \.btn\.danger\{color:#ffc0bd;background:#351f29/);

assert.ok(platformDashboard.includes('["Platform access key",'), "Firm details must show the platform access key");
assert.ok(platformDashboard.includes('["Project status",'), "Firm details must show project status");
assert.ok(platformDashboard.includes('["Database readiness",'), "Firm details must show database readiness");
assert.ok(platformDashboard.includes('["Last verified",'), "Firm details must show the last verification time");
assert.ok(platformDashboard.includes('["Usage reporting",'), "Firm details must show usage reporting status");
assert.match(platformDashboard, /Delete firm/);

assert.match(platformDashboard, /owner_link_tenant_project/);
assert.match(platformDashboard, /20-character Supabase project reference/);
assert.match(platformDashboard, /No tenant data will be changed/);
assert.match(platformDashboard, /data-owner-action="suspend"/);
assert.match(platformDashboard, /data-owner-action="activate"/);
assert.match(platformDashboard, /owner_list_platform_connection_status/);
assert.match(platformDashboard, /data-owner-action="verify"/);
assert.match(platformDashboard, /verify-tenant-connection/);
assert.match(platformDashboard, /id="platformFirmRegisterForm"/);
assert.match(platformDashboard, /owner_register_firm/);
assert.match(platformDashboard, /owner_list_platform_access_keys/);
assert.match(platformDashboard, /platform access key/i);
assert.match(platformDashboard, /not the tenant member invitation code/i);
assert.match(platformDashboard, /Link Supabase project/);
assert.ok(!platformDashboard.includes("platformFirmRegisterEmail"), "Firm registration must not request an administrator email");
assert.ok(!platformDashboard.includes("owner_create_firm_request"), "Firm registration must not create provisioning jobs or app-origin requests");
assert.ok(!platformDashboard.includes('name="firm_slug"'), "Firm slug must be generated internally, not requested from the owner");
console.log("PASS: Firm registration asks only for the firm name and displays the generated access key");
console.log("PASS: Existing tenant connection linking remains separate from firm registration");



const ownerRpcs = [...new Set(
  [...html.matchAll(/platformClient\.rpc\(["'](owner_[^"']+)["']/g)].map((m) => m[1])
)];
assert.ok(ownerRpcs.length > 0, "Owner dashboard must reference owner RPCs");
const migrations = [registry, registration, activation, readiness, linking, manual, verification, activationStatus, manualLinking, connectionAudit, usageReporting].join("\n");
for (const rpc of ownerRpcs) {
  assert.ok(
    migrations.includes("function public." + rpc + "("),
    "Missing public migration wrapper for " + rpc
  );
}
console.log("PASS: Every Owner dashboard RPC has a migration wrapper");

assert.match(manual, /alter column admin_email drop not null/);
assert.match(manual, /add column if not exists access_key text/);
assert.match(manual, /function control\.owner_register_firm\(p_name text\)/);
assert.match(manual, /function public\.owner_register_firm\(p_name text\)/);
assert.match(manual, /gen_random_uuid\(\)/);
assert.ok(!manual.includes("provisioning_jobs"), "Manual firm registration must not create provisioning jobs");
console.log("PASS: Manual registration creates only a firm registry record and unique access key");

assert.match(verification, /connection_status='verified'/);
assert.match(verification, /connection_checked_at is not null/);
assert.match(verification, /control\.is_platform_owner\(\)/);
console.log("PASS: Activation is owner-only and requires successful tenant connection verification");

assert.match(html, /data-owner-action="activate"/);
assert.match(html, /owner_list_platform_connection_status/);
assert.match(html, /disabled title="Verify the Supabase connection before activation"/);
assert.match(html, /setInterval\(\(\)=>/);
assert.match(html, /},30000\)/);
assert.match(html, /clearInterval\(platformOwnerReadinessTimer\)/);
assert.match(html, /platformOwnerConnectionSweepAt/);
assert.match(html, /platformOwnerConnectionSweepRunning/);
assert.match(html, /async function runPlatformOwnerConnectionSweep\(\)/);
assert.match(html, /Date\.now\(\)-platformOwnerConnectionSweepAt<300000/);
assert.match(html, /functions\.invoke\("verify-tenant-connection"/);
assert.match(html, /Automated connection checks run every 5 minutes, even when this dashboard is closed/);
assert.match(html, /if\(checkedAt&&now-checkedAt<300000\)continue/);
assert.match(html, /runPlatformOwnerConnectionSweep\(\);\s*\}/);
assert.match(html, /Connection check failed for firm/);
console.log("PASS: Dashboard performs guarded five-minute tenant connection sweeps while open and isolates per-tenant failures");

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
  ["linking", linking],
  ["manual", manual],
  ["verification", verification],
  ["activationStatus", activationStatus],
  ["manualLinking", manualLinking],
  ["connectionAudit", connectionAudit]
]) {
  assert.match(sql.trimEnd(), /commit;$/i, name + " migration must close its transaction");
  assert.equal((sql.match(/\$\$/g) || []).length % 2, 0, name + " migration has unbalanced $$ delimiters");
  assert.equal((sql.match(/\$function\$/g) || []).length % 2, 0, name + " migration has unbalanced $function$ delimiters");
}
console.log("PASS: Migration transaction and dollar-quote structure checks");

assert.match(manual, /v_ref !~ '\^\[a-z0-9\]\{20\}\$'/);
assert.match(manual, /v_key/);
assert.match(manual, /publishable_key/);
assert.match(manual, /secret_bundle_ref=null/);
assert.match(manual, /readiness_status='pending'/);
assert.match(manual, /project_status='creating'/);
assert.match(manual, /public\.owner_link_tenant_project/);
assert.ok(!manual.includes("service_role"), "Project linking must not expose tenant service-role credentials");
assert.ok(manual.includes("v_template !~"), "Manual linking must validate the installed template version");
assert.ok(!manual.includes("release_state='approved'"), "Manual linking must not depend on provisioning-release approval");
assert.ok(manualLinking.includes("v_template !~"), "Live manual-link override must validate the installed template version");
assert.ok(!manualLinking.includes("release_state='approved'"), "Live manual-link override must not require a provisioning release approval");
assert.ok(html.includes("ownerTemplateVersion") && html.includes("Installed TEK.Go version"), "Dashboard must allow manual template version entry when no approved release exists");
assert.ok(verifier.includes("target.template_version.trim()"), "Connection verifier must validate the recorded template version");
assert.ok(connectionAudit.includes("case when p_connection_status='verified' then 'success' else 'failed' end"), "Connection audit must use an allowed audit outcome");
console.log("PASS: Manual tenant linking stores only the public project key and verifies the entered template version");
console.log("PASS: Verified connection audit records a supported success outcome");

assert.match(verification, /owner_get_tenant_verification_target/);
assert.match(verification, /owner_record_tenant_connection_check/);
assert.match(verification, /connection_status text not null default 'pending'/);
assert.match(verifier, /\/rest\/v1\//);
assert.match(verifier, /\/auth\/v1\/settings/);
assert.match(verifier, /\/storage\/v1\/bucket/);
assert.match(verifier, /firm_accounts/);
assert.match(verifier, /\?select=\*&limit=0/);
assert.match(verifier, /checks\.template/);
assert.match(verifier, /table_checks/);
assert.match(verifier, /tableChecks\.every\(\(item\) => item\.ok\)/);
assert.match(verifier, /matter_cases/);
assert.match(verifier, /No tenant records, documents, or file contents were read/);
console.log("PASS: Connection verifier checks public services/schema and stores a privacy-safe report");


assert.match(unattendedMonitoring, /create extension if not exists pg_cron/i);
assert.match(unattendedMonitoring, /create extension if not exists pg_net/i);
assert.match(unattendedMonitoring, /vault\.create_secret\(/);
assert.match(unattendedMonitoring, /tekgo-monitor-secret/);
assert.match(unattendedMonitoring, /function control\.owner_validate_monitor_secret\(p_secret text\)/);
assert.match(unattendedMonitoring, /auth\.jwt\(\).*service_role/s);
assert.match(unattendedMonitoring, /revoke all on function control\.owner_validate_monitor_secret\(text\) from public, anon, authenticated/i);
assert.match(unattendedMonitoring, /cron\.schedule\(/);
assert.match(unattendedMonitoring, /'\*\/5 \* \* \* \*'/);
assert.match(unattendedMonitoring, /net\.http_post\(/);
assert.match(unattendedMonitoring, /functions\/v1\/verify-tenant-connection/);
assert.match(unattendedMonitoring, /from control\.tenant_projects tp\s+where tp\.project_ref is not null/i);
assert.ok(!/from\s+(public\.)?(case_documents|matter_cases|firm_members)/i.test(unattendedMonitoring), "Scheduled monitoring must not query tenant content or membership tables");
assert.match(verifier, /x-tekgo-monitor-secret/);
assert.match(verifier, /x-tekgo-monitor-secret.*Allow-Headers|Allow-Headers.*x-tekgo-monitor-secret/s);
assert.match(verifier, /owner_validate_monitor_secret/);
assert.match(verifier, /owner_get_tenant_verification_target_for_monitor/);
assert.match(verifier, /scheduledCall/);
assert.match(verifier, /if\s*\(scheduledCall\)/);
assert.match(verifier, /owner_is_platform_owner/);
assert.match(html, /const failedConnections=firms\.filter/);
assert.match(html, /Connection alert:/);
assert.match(html, /retry automatically every five minutes/);
assert.match(html, /tenant connection checks and recovery attempts/);
assert.match(unattendedMonitoring.trimEnd(), /commit;$/i);
assert.equal((unattendedMonitoring.match(/\$job\$/g) || []).length, 2, "Scheduled SQL must have balanced $job$ delimiters");
assert.equal((unattendedMonitoring.match(/\$function\$/g) || []).length % 2, 0, "Monitoring migration must have balanced $function$ delimiters");
console.log("PASS: Unattended five-minute monitor uses Vault secret, service-role validation and tenant-safe probes");

assert.match(usageReporting, /tenant_reporting_credentials/);
assert.match(usageReporting, /tenant_usage_reports/);
assert.match(usageReporting, /owner_issue_tenant_usage_token/);
assert.match(usageReporting, /validate_tenant_usage_token/);
assert.match(usageReporting, /owner_list_tenant_usage_reports/);
assert.match(usageReporting, /extensions\.digest/);
assert.match(usageReporting, /revoke all on control\.tenant_usage_reports from public, anon, authenticated/i);
assert.match(usageReceiver, /validate_tenant_usage_token/);
assert.match(usageReceiver, /record_tenant_usage_report/);
assert.match(usageReceiver, /member_count/);
assert.match(usageReceiver, /storage_bytes/);
assert.match(tenantUsageTemplate, /firm_members/);
assert.match(tenantUsageTemplate, /case_documents/);
assert.match(tenantUsageTemplate, /firm_backup_runs/);
assert.match(tenantUsageTemplate, /limit 1/i);
assert.match(tenantUsageTemplate, /0 \*\/6 \* \* \*/);
assert.match(tenantUsageTemplate, /receive-tenant-usage-report/);
assert.match(tenantUsageTemplate, /__TEKGO_REPORT_TOKEN__/);
assert.ok(!/select\s+\*\s+from\s+public\.(case_documents|firm_members|firm_backup_runs)/i.test(tenantUsageTemplate), "Tenant reporter must emit aggregate metrics only");
assert.match(platformDashboard, /owner_list_tenant_usage_reports/);
assert.match(platformDashboard, /data-owner-action="reporting"/);
assert.match(platformDashboard, /member_count/);
assert.match(platformDashboard, /storage_bytes/);
assert.match(platformDashboard, /file names, document contents, case details or member identities/);
console.log("PASS: Phase 3 reporting uses one-time tenant token and aggregate-only usage/backup snapshots");

// Post-merge and reporting security regressions.
for (const [name, sql] of [
  ["unattendedMonitoring", unattendedMonitoring],
  ["usageReporting", usageReporting]
]) {
  assert.match(sql.trimEnd(), /commit;$/i, name + " migration must close its transaction");
  assert.equal((sql.match(/\$function\$/g) || []).length % 2, 0, name + " migration has balanced function delimiters");
}
assert.match(usageReporting, /grant execute on function control\.validate_tenant_usage_token\(text\) to service_role/i);
assert.match(usageReporting, /grant execute on function control\.record_tenant_usage_report\(/i);
assert.match(usageReceiver, /const allowedFields = new Set/);
assert.match(usageReceiver, /Object\.keys\(input\)\.some\(\(key\) => !allowedFields\.has\(key\)\)/);
assert.ok(
  usageReceiver.indexOf("validate_tenant_usage_token") < usageReceiver.indexOf("const input = await req.json()"),
  "Tenant reporting token must be validated before report payload is accepted"
);
assert.match(usageReceiver, /p_firm_id: firmId/);
assert.ok(!/p_firm_id:\s*input/.test(usageReceiver), "Tenant cannot choose the firm ID in a report payload");
assert.match(tenantUsageTemplate, /revoke all on function tekgo_reporting\.aggregate_snapshot\(\) from public, anon, authenticated/i);
console.log("PASS: Phase 2/3 migrations close cleanly and reporting receiver enforces token-bound, allowlisted aggregate payloads");
