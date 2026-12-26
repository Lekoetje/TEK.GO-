import { createHash } from "node:crypto";

const baseUrl = String(process.env.CONTROL_PLANE_SUPABASE_URL || "").replace(/\/$/, "");
const serviceKey = process.env.CONTROL_PLANE_SUPABASE_SECRET_KEY || "";
const version = process.env.TEMPLATE_VERSION || "";
const manifestSha = process.env.MANIFEST_SHA256 || "";
const bundleSha = process.env.BUNDLE_SHA256 || "";
const commit = process.env.GITHUB_SHA || "unknown";
const runId = process.env.GITHUB_RUN_ID || "unknown";

if (!baseUrl || !serviceKey) {
  process.stdout.write("Control-plane validation reporting is not configured; local CI results remain available in GitHub Actions.\n");
  process.exit(0);
}
if (!/^\d+\.\d+\.\d+$/.test(version) || !/^[0-9a-f]{64}$/.test(manifestSha) || !/^[0-9a-f]{64}$/.test(bundleSha)) {
  throw new Error("Invalid template version or manifest checksum supplied to validation reporter.");
}

async function rpc(name, body) {
  const response = await fetch(`${baseUrl}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: {
      apikey: serviceKey,
      Authorization: `Bearer ${serviceKey}`,
      "Content-Type": "application/json"
    },
    body: JSON.stringify(body)
  });
  const text = await response.text();
  if (!response.ok) throw new Error(`${name} failed with HTTP ${response.status}: ${text.slice(0,500)}`);
  return text ? JSON.parse(text) : null;
}

const context = await rpc("service_get_template_release_validation_context", { p_template_version: version });
const release = Array.isArray(context) ? context[0] : context;
if (!release) {
  process.stdout.write(`Release ${version} is not registered in the control plane; validation results were not recorded.\n`);
  process.exit(0);
}
if (release.release_state !== "testing") {
  process.stdout.write(`Release ${version} is in state ${release.release_state}; CI validation results were not recorded.\n`);
  process.exit(0);
}
if (release.manifest_sha256 !== manifestSha || release.bundle_sha256 !== bundleSha) {
  throw new Error("Registered release manifest or bundle checksum does not match the CI-built bundle; refusing to record results.");
}

const suites = ["deno_unit", "tenant_app_syntax", "schema_sql", "tenant_bootstrap", "oauth_state"];
const report = JSON.stringify({ template_version: version, manifest_sha256: manifestSha, suites, commit, run_id: runId, result: "passed" });
const reportSha = createHash("sha256").update(report).digest("hex");

for (const suite of suites) {
  await rpc("record_release_validation", {
    p_template_version: version,
    p_manifest_sha256: manifestSha,
    p_test_suite: suite,
    p_result: "passed",
    p_report_sha256: reportSha
  });
  process.stdout.write(`Recorded ${suite}=passed for release ${version}.\n`);
}
