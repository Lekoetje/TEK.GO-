import { unzipSync } from "fflate";
import { controlPlane } from "./control-plane.js";
import { managementApi } from "./management-api.js";
import {
  decryptJson, dnsTxtMatches, encryptJson, hmacSha256Hex, isInvitationExpired, normalizeCanonicalOrigin,
  projectName, randomHex, selectCronGatewayToken, sha256Hex,
} from "./security.js";

class ProvisioningError extends Error {
  constructor(code, retryable = true) { super(code); this.code = code; this.retryable = retryable; }
}

function requireEnvironment(env) {
  const required = [
    "CONTROL_PLANE_SUPABASE_URL", "CONTROL_PLANE_SUPABASE_SECRET_KEY",
    "SUPABASE_MANAGEMENT_TOKEN", "SUPABASE_ORGANIZATION_SLUG",
    "TENANT_SECRET_ENCRYPTION_KEY", "SMTP_HOST", "SMTP_PORT", "SMTP_USERNAME",
    "SMTP_PASSWORD", "SMTP_SENDER_EMAIL", "RESEND_API_KEY", "MAIL_FROM",
  ];
  const missing = required.filter((key) => !env[key]);
  if (!env.TEMPLATE_BUCKET || !env.TENANT_SECRET_STORE) missing.push("TEMPLATE_BUCKET/TENANT_SECRET_STORE");
  if (missing.length) throw new ProvisioningError("WORKER_CONFIGURATION_MISSING", false);
}

async function controlRpc(env, name, args) {
  const base = env.CONTROL_PLANE_SUPABASE_URL.replace(/\/$/, "");
  const response = await fetch(`${base}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: {
      apikey: env.CONTROL_PLANE_SUPABASE_SECRET_KEY,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(args),
  });
  if (!response.ok) throw new ProvisioningError(`CONTROL_RPC_${name.toUpperCase()}_${response.status}`, response.status >= 500);
  return response.json();
}

export async function tenantRpc(projectUrl, serviceKey, name, args) {
  const response = await fetch(`${projectUrl}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { apikey: serviceKey, "Content-Type": "application/json" },
    body: JSON.stringify(args),
  });
  if (!response.ok) throw new ProvisioningError(`TENANT_RPC_${name.toUpperCase()}_${response.status}`, response.status >= 500);
  return response.json();
}

export async function tenantRequest(projectUrl, serviceKey, path, options = {}) {
  const response = await fetch(`${projectUrl}${path}`, {
    ...options,
    headers: {
      apikey: serviceKey,
      ...(options.body ? { "Content-Type": "application/json" } : {}),
      ...(options.headers || {}),
    },
  });
  if (!response.ok) throw new ProvisioningError(`TENANT_API_${response.status}`, response.status >= 500);
  if (response.status === 204) return null;
  return response.json();
}

async function recordStep(env, job, workerId, expected, next, step, resourceRef = null, errorCode = null) {
  const result = await controlPlane.recordStep(env, {
    p_job_id: job.job_id,
    p_worker_id: workerId,
    p_lease_token: job.lease_token,
    p_expected_state: expected,
    p_new_state: next,
    p_step: step,
    p_resource_ref: resourceRef,
    p_safe_error_code: errorCode,
    p_metadata: { source: "cloudflare-provisioner-v1" },
  });
  if (result !== true) throw new ProvisioningError("PROVISIONING_STATE_TRANSITION_REJECTED", false);
}

async function verifyOrigin(env, job) {
  const origin = normalizeCanonicalOrigin(job.canonical_origin);
  if (!origin) throw new ProvisioningError("CANONICAL_ORIGIN_INVALID", false);
  if (!job.verification_token) return;
  const host = new URL(origin).host;
  const name = `_tekgo-verify.${host}`;
  const response = await fetch(`https://cloudflare-dns.com/dns-query?name=${encodeURIComponent(name)}&type=TXT`, {
    headers: { Accept: "application/dns-json" },
  });
  if (!response.ok) throw new ProvisioningError("ORIGIN_DNS_LOOKUP_FAILED", true);
  const result = await response.json();
  if (!dnsTxtMatches(result.Answer, job.verification_token)) throw new ProvisioningError("ORIGIN_DNS_PENDING", true);
  const verified = await controlPlane.markOrigin(env, job.firm_id, job.origin_id, job.verification_token);
  if (verified !== true) throw new ProvisioningError("ORIGIN_VERIFICATION_REJECTED", false);
}

async function loadRelease(env, job) {
  const object = await env.TEMPLATE_BUCKET.get(job.bundle_key);
  if (!object) throw new ProvisioningError("TEMPLATE_BUNDLE_NOT_FOUND", false);
  const bundle = new Uint8Array(await object.arrayBuffer());
  if (await sha256Hex(bundle) !== job.bundle_sha256) throw new ProvisioningError("TEMPLATE_BUNDLE_CHECKSUM_MISMATCH", false);
  const files = unzipSync(bundle);
  const manifestBytes = files["release.json"];
  if (!manifestBytes) throw new ProvisioningError("TEMPLATE_RELEASE_MANIFEST_MISSING", false);
  if (await sha256Hex(manifestBytes) !== job.manifest_sha256) throw new ProvisioningError("TEMPLATE_MANIFEST_CHECKSUM_MISMATCH", false);
  const manifest = JSON.parse(new TextDecoder().decode(manifestBytes));
  if (manifest.template_version !== job.template_version || !Array.isArray(manifest.migrations) || !Array.isArray(manifest.files)) {
    throw new ProvisioningError("TEMPLATE_RELEASE_MANIFEST_INVALID", false);
  }
  for (const item of manifest.files) {
    const bytes = files[item.path];
    if (!bytes || await sha256Hex(bytes) !== item.sha256) throw new ProvisioningError("TEMPLATE_FILE_CHECKSUM_MISMATCH", false);
  }
  return { files, manifest };
}

function readText(bundle, path) {
  const value = bundle.files[path];
  if (!value) throw new ProvisioningError("TEMPLATE_FILE_MISSING", false);
  return new TextDecoder().decode(value);
}

async function getOrCreateDatabasePassword(env, firmId, allowCreate) {
  const key = `tenant/${firmId}/bootstrap-db-password.enc`;
  const existing = await env.TENANT_SECRET_STORE.get(key);
  if (existing) return (await decryptJson(existing, env.TENANT_SECRET_ENCRYPTION_KEY)).database_password;
  if (!allowCreate) throw new ProvisioningError("DATABASE_PASSWORD_BUNDLE_MISSING", false);
  const password = randomHex(32);
  await env.TENANT_SECRET_STORE.put(key, await encryptJson({ database_password: password }, env.TENANT_SECRET_ENCRYPTION_KEY));
  return password;
}

async function ensureProject(env, job, workerId) {
  const name = projectName(job.firm_slug, job.job_id);
  const projects = await managementApi.listProjects(env);
  let project = (Array.isArray(projects) ? projects : []).find((item) => item.name === name);
  const dbPassword = await getOrCreateDatabasePassword(env, job.firm_id, !project);
  if (!project) {
    try {
      project = await managementApi.createProject(env, {
        organization_slug: env.SUPABASE_ORGANIZATION_SLUG,
        name,
        db_pass: dbPassword,
        region_selection: { type: "specific", code: job.project_region },
      });
    } catch (error) {
      const refreshed = await managementApi.listProjects(env);
      project = (Array.isArray(refreshed) ? refreshed : []).find((item) => item.name === name);
      if (!project) throw error;
    }
  }
  const ref = project?.ref || project?.id;
  if (!ref) throw new ProvisioningError("SUPABASE_PROJECT_REF_MISSING", false);
  const status = await managementApi.getProject(env, ref);
  if (status.status !== "ACTIVE_HEALTHY") throw new ProvisioningError("SUPABASE_PROJECT_NOT_HEALTHY", true);

  let keys = await managementApi.getApiKeys(env, ref);
  if (!Array.isArray(keys)) keys = [];
  const legacyAnon = keys.find((key) => key.name === "anon" || key.type === "anon" || key.type === "legacy_anon");
  let publishable = keys.find((key) => key.type === "publishable") || legacyAnon;
  let secret = keys.find((key) => key.name === "service_role" || key.type === "service_role") || keys.find((key) => key.type === "secret");
  if (!publishable) publishable = await managementApi.createApiKey(env, ref, { type: "publishable", name: "default" });
  if (!secret) secret = await managementApi.createApiKey(env, ref, { type: "secret", name: "tekgo-provisioner" });
  const publishableKey = publishable.api_key || publishable.key;
  const serviceKey = secret.api_key || secret.key;
  if (!publishableKey || !serviceKey) throw new ProvisioningError("SUPABASE_PROJECT_API_KEYS_MISSING", false);
  const cronGateway = selectCronGatewayToken(keys, publishableKey);
  const anonJwt = cronGateway.token;

  const projectUrl = `https://${ref}.supabase.co`;
  const secretBundleRef = `tenant/${job.firm_id}/bundle.enc`;
  const reminderHmac = randomHex(32);
  const verifyJwt = cronGateway.verifyJwt;
  const serviceKeyType = secret.name === "service_role" || secret.type === "service_role" ? "legacy_service_role" : "secret";
  const secretBundle = { database_password: dbPassword, service_key: serviceKey, service_key_type: serviceKeyType, anon_jwt: anonJwt, reminder_hmac: reminderHmac, created_at: new Date().toISOString() };
  await env.TENANT_SECRET_STORE.put(secretBundleRef, await encryptJson(secretBundle, env.TENANT_SECRET_ENCRYPTION_KEY));
  await controlPlane.registerProject(env, {
    p_job_id: job.job_id, p_worker_id: workerId, p_lease_token: job.lease_token,
    p_project_ref: ref, p_project_url: projectUrl, p_publishable_key: publishableKey,
    p_region: job.project_region, p_template_version: job.template_version,
    p_secret_bundle_ref: secretBundleRef,
  });
  return { ref, projectUrl, publishableKey, serviceKey, anonJwt, verifyJwt, reminderHmac, secretBundleRef };
}

async function applyMigrations(env, projectRef, release) {
  const appliedResponse = await managementApi.listMigrations(env, projectRef);
  const applied = new Set((Array.isArray(appliedResponse) ? appliedResponse : appliedResponse?.migrations || [])
    .map((item) => item.name || item.version).filter(Boolean));
  for (const path of [...release.manifest.migrations].sort()) {
    const name = path.split("/").pop().replace(/\.sql$/i, "");
    if (applied.has(name)) continue;
    const query = readText(release, path);
    try {
      await managementApi.applyMigration(env, projectRef, name, query);
    } catch (error) {
      const refreshed = await managementApi.listMigrations(env, projectRef);
      const names = new Set((Array.isArray(refreshed) ? refreshed : refreshed?.migrations || [])
        .map((item) => item.name || item.version).filter(Boolean));
      if (!names.has(name)) throw error;
    }
  }
}

async function configureAuth(env, projectRef, origin, release) {
  const spec = JSON.parse(readText(release, "config/auth-config-spec.json"));
  const smtpPort = Number(env.SMTP_PORT);
  if (!Number.isInteger(smtpPort) || smtpPort < 1 || smtpPort > 65535) throw new ProvisioningError("SMTP_PORT_INVALID", false);
  if (typeof spec.disable_signup !== "boolean" ||
      typeof spec.email_confirmation_required !== "boolean" ||
      !Number.isInteger(spec.password_min_length) || spec.password_min_length < 8 ||
      typeof spec.password_hibp_enabled !== "boolean" ||
      typeof spec.mfa_totp_enroll_enabled !== "boolean" ||
      typeof spec.mfa_totp_verify_enabled !== "boolean") {
    throw new ProvisioningError("AUTH_CONFIG_SPEC_INVALID", false);
  }
  const payload = {
    site_url: origin,
    uri_allow_list: `${origin}/tenant.html`,
    disable_signup: spec.disable_signup,
    external_email_enabled: spec.external_email_enabled !== false,
    mailer_autoconfirm: !spec.email_confirmation_required,
    mailer_allow_unverified_email_sign_ins: spec.mailer_allow_unverified_email_sign_ins === true,
    mailer_secure_email_change_enabled: spec.mailer_secure_email_change_enabled !== false,
    password_min_length: spec.password_min_length,
    password_hibp_enabled: spec.password_hibp_enabled,
    mfa_totp_enroll_enabled: spec.mfa_totp_enroll_enabled,
    mfa_totp_verify_enabled: spec.mfa_totp_verify_enabled,
    smtp_host: env.SMTP_HOST,
    smtp_port: smtpPort,
    smtp_user: env.SMTP_USERNAME,
    smtp_pass: env.SMTP_PASSWORD,
    smtp_admin_email: env.SMTP_SENDER_EMAIL,
    smtp_sender_name: env.SMTP_SENDER_NAME || spec.smtp?.sender_name || "TEK.Go",
  };
  await managementApi.patchAuthConfig(env, projectRef, payload);
}

export async function deployCalendarFunction(env, projectRef, release, verifyJwt, api = managementApi) {
  const prefix = "functions/send-calendar-reminders/";
  const files = Object.entries(release.files)
    .filter(([path]) => path.startsWith(prefix) && !/\.test\.(ts|js)$/.test(path))
    .map(([path, content]) => ({ path: path.slice(prefix.length), content: new TextDecoder().decode(content) }));
  if (!files.some((file) => file.path === "index.ts")) throw new ProvisioningError("CALENDAR_FUNCTION_ENTRYPOINT_MISSING", false);
  await api.deployFunction(env, projectRef, "send-calendar-reminders", files, {
    entrypoint_path: "index.ts",
    verify_jwt: verifyJwt,
  });
}

async function configureRuntime(env, job, project, release) {
  const secrets = [
    { name: "SUPABASE_URL", value: project.projectUrl },
    { name: "SUPABASE_SERVICE_ROLE_KEY", value: project.serviceKey },
    { name: "SUPABASE_ANON_KEY", value: project.publishableKey },
  ];
  await managementApi.setSecrets(env, project.ref, secrets);
  await configureAuth(env, project.ref, job.canonical_origin, release);
  await deployCalendarFunction(env, project.ref, release, project.verifyJwt);
  // Provision Vault secrets last so the already-scheduled cron cannot call an undeployed function.
  await tenantRpc(project.projectUrl, project.serviceKey, "set_tekgo_reminder_cron_config", { p_project_url: project.projectUrl, p_anon_jwt: project.anonJwt, p_hmac_secret: project.reminderHmac });
  // Dropbox deployment remains blocked until the central callback-broker contract is approved.
}

async function verifyTenant(env, job, project) {
  const firmRows = await tenantRequest(project.projectUrl, project.serviceKey, "/rest/v1/firm_accounts?select=id,status,slug&limit=2");
  if (!Array.isArray(firmRows) || firmRows.length !== 1 || firmRows[0].status !== "provisioning" || firmRows[0].slug !== job.firm_slug) {
    throw new ProvisioningError("TENANT_FIRM_BOOTSTRAP_CHECK_FAILED", false);
  }
  const bucketResponse = await fetch(`${project.projectUrl}/storage/v1/bucket/case-files`, {
    headers: { apikey: project.serviceKey },
  });
  if (!bucketResponse.ok) throw new ProvisioningError("TENANT_PRIVATE_STORAGE_BUCKET_MISSING", false);
  const bucket = await bucketResponse.json();
  if (bucket.public !== false || Number(bucket.file_size_limit) !== 52428800) {
    throw new ProvisioningError("TENANT_STORAGE_POLICY_MISMATCH", false);
  }
  const exposedCodeResponse = await fetch(`${project.projectUrl}/rest/v1/firm_accounts?select=join_code`, {
    headers: { apikey: project.publishableKey },
  });
  if (exposedCodeResponse.ok) throw new ProvisioningError("TENANT_JOIN_CODE_COLUMN_EXPOSED", false);

  const auth = await managementApi.getAuthConfig(env, project.ref);
  if (auth.site_url !== job.canonical_origin || auth.disable_signup !== false ||
      auth.mailer_autoconfirm !== false || auth.external_email_enabled !== true ||
      Number(auth.password_min_length) < 12 || !String(auth.uri_allow_list || "").includes(`${job.canonical_origin}/tenant.html`)) {
    throw new ProvisioningError("TENANT_AUTH_CONFIGURATION_MISMATCH", false);
  }
  const functions = await managementApi.listFunctions(env, project.ref);
  const functionList = Array.isArray(functions) ? functions : functions?.functions || [];
  const calendar = functionList.find((item) => item.slug === "send-calendar-reminders" || item.name === "send-calendar-reminders");
  if (!calendar) throw new ProvisioningError("CALENDAR_REMINDER_FUNCTION_MISSING", false);
  if (typeof calendar.verify_jwt === "boolean" && calendar.verify_jwt !== project.verifyJwt) {
    throw new ProvisioningError("CALENDAR_FUNCTION_AUTH_MODE_MISMATCH", false);
  }
  if (!project.reminderHmac) throw new ProvisioningError("CALENDAR_HMAC_SECRET_MISSING", false);
  const timestamp = Math.floor(Date.now() / 1000).toString();
  const signature = await hmacSha256Hex(project.reminderHmac, timestamp + ".{}");
  const validSignature = await tenantRpc(project.projectUrl, project.serviceKey, "verify_tekgo_reminder_cron", {
    p_timestamp: timestamp,
    p_signature: signature,
  });
  if (validSignature !== true) throw new ProvisioningError("CALENDAR_HMAC_VERIFIER_REJECTED_VALID_SIGNATURE", false);
  const invalidSignature = signature[0] === "f" ? "0".repeat(64) : "f".repeat(64);
  const invalidResult = await tenantRpc(project.projectUrl, project.serviceKey, "verify_tekgo_reminder_cron", {
    p_timestamp: timestamp,
    p_signature: invalidSignature,
  });
  if (invalidResult !== false) throw new ProvisioningError("CALENDAR_HMAC_VERIFIER_ACCEPTED_INVALID_SIGNATURE", false);
}

async function tenantInitializeFirm(project, job) {
  const result = await tenantRpc(project.projectUrl, project.serviceKey, "initialize_tenant_firm", {
    p_name: job.firm_name, p_slug: job.firm_slug,
  });
  const id = Array.isArray(result) ? result[0] : result;
  if (typeof id !== "string") throw new ProvisioningError("TENANT_FIRM_ID_MISSING", false);
  return id;
}

function escapeHtml(value) {
  return String(value).replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;").replaceAll("'", "&#39;");
}

async function resendEmail(env, invite) {
  const response = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${env.RESEND_API_KEY}`,
      "Content-Type": "application/json",
      "Idempotency-Key": `tekgo-admin-invite-${invite.invitation_id}`,
    },
    body: JSON.stringify({
      from: env.MAIL_FROM,
      to: [invite.email],
      subject: "Your TEK.Go firm administrator invitation",
      text: `You have been invited to administer ${invite.firm_name}. Open this link to verify your email and complete setup: ${invite.invite_url}`,
      html: `<p>You have been invited to administer <strong>${escapeHtml(invite.firm_name)}</strong>.</p><p><a href="${escapeHtml(invite.invite_url)}">Verify your email and complete administrator setup</a></p><p>This one-time invitation expires at ${invite.expires_at}.</p>`,
    }),
  });
  if (!response.ok) throw new ProvisioningError("ADMIN_INVITATION_EMAIL_FAILED", response.status >= 500 || response.status === 429);
}

async function ensureInvitation(env, job, project, existingInvitation = null) {
  const pendingKey = `pending-invite:${job.firm_id}`;
  const encrypted = await env.TENANT_SECRET_STORE.get(pendingKey);
  let invite = encrypted ? await decryptJson(encrypted, env.TENANT_SECRET_ENCRYPTION_KEY) : null;
  const existingInvitationExpired = Boolean(existingInvitation?.invitation_id && isInvitationExpired(existingInvitation));
  if ((invite && isInvitationExpired(invite)) || existingInvitationExpired) {
    await env.TENANT_SECRET_STORE.delete(pendingKey);
    invite = null;
  }
  if (!invite && existingInvitation?.invitation_id && !existingInvitationExpired) {
    throw new ProvisioningError("ADMIN_INVITATION_TOKEN_BUNDLE_MISSING", false);
  }
  if (!invite) {
    const token = randomHex(32);
    const tokenHash = await sha256Hex(token);
    const expiresAt = new Date(Date.now() + 3 * 24 * 60 * 60 * 1000).toISOString();
    invite = { token, token_hash: tokenHash, expires_at: expiresAt, email_sent: false };
    await env.TENANT_SECRET_STORE.put(pendingKey, await encryptJson(invite, env.TENANT_SECRET_ENCRYPTION_KEY));
  }
  if (existingInvitation?.token_hash && existingInvitation.token_hash !== invite.token_hash) {
    throw new ProvisioningError("ADMIN_INVITATION_TOKEN_HASH_MISMATCH", false);
  }
  const tenantFirmId = job.tenant_firm_id || await tenantInitializeFirm(project, job);
  const centralId = await controlPlane.createInvitation(env, job.firm_id, job.admin_email, invite.token_hash, invite.expires_at);
  invite.invitation_id = centralId;
  invite.tenant_firm_id = tenantFirmId;
  invite.email = job.admin_email;
  invite.firm_name = job.firm_name;
  invite.invite_url = `${job.canonical_origin}/tenant.html?admin_invite=${encodeURIComponent(invite.token)}`;
  await env.TENANT_SECRET_STORE.put(pendingKey, await encryptJson(invite, env.TENANT_SECRET_ENCRYPTION_KEY));
  await tenantRpc(project.projectUrl, project.serviceKey, "install_firm_admin_invitation", {
    p_central_invitation_id: centralId,
    p_firm_id: tenantFirmId,
    p_email: job.admin_email,
    p_token_hash: invite.token_hash,
    p_expires_at: invite.expires_at,
  });
  if (!invite.email_sent) {
    await resendEmail(env, invite);
    invite.email_sent = true;
    await env.TENANT_SECRET_STORE.put(pendingKey, await encryptJson(invite, env.TENANT_SECRET_ENCRYPTION_KEY));
  }
  return invite;
}

async function confirmAdminIfReady(env, job, project, invitationId, tokenHash) {
  const statusRows = await tenantRpc(project.projectUrl, project.serviceKey, "get_first_admin_bootstrap_status", {
    p_central_invitation_id: invitationId,
  });
  const status = Array.isArray(statusRows) ? statusRows[0] : statusRows;
  if (!status?.bootstrap_complete || !status.admin_user_id || !status.admin_email ||
      !status.email_confirmed_at || !status.bootstrap_completed_at) return false;
  await controlPlane.confirmAdmin(
    env, invitationId, tokenHash, status.admin_user_id, status.admin_email,
    status.email_confirmed_at, status.bootstrap_completed_at,
  );
  await env.TENANT_SECRET_STORE.delete(`pending-invite:${job.firm_id}`);
  return true;
}

async function processOneAdminConfirmation(env, workerId) {
  const rows = await controlPlane.claimAdmin(env, workerId);
  const job = Array.isArray(rows) ? rows[0] : rows;
  if (!job) return;
  try {
    const encrypted = await env.TENANT_SECRET_STORE.get(job.secret_bundle_ref);
    if (!encrypted) throw new ProvisioningError("TENANT_SECRET_BUNDLE_MISSING", false);
    const secrets = await decryptJson(encrypted, env.TENANT_SECRET_ENCRYPTION_KEY);
    const project = {
      projectUrl: job.project_url,
      serviceKey: secrets.service_key,
      publishableKey: job.publishable_key,
      ref: job.project_ref,
    };
    const existingInvitation = job.invitation_id
      ? { invitation_id: job.invitation_id, token_hash: job.token_hash, expires_at: job.expires_at }
      : null;
    if (existingInvitation && await confirmAdminIfReady(env, job, project, existingInvitation.invitation_id, existingInvitation.token_hash)) return;
    const invite = await ensureInvitation(env, job, project, existingInvitation);
    if (await confirmAdminIfReady(env, job, project, invite.invitation_id, invite.token_hash)) return;
    await controlPlane.releaseAdmin(env, job.job_id, workerId, job.lease_token);
  } catch (error) {
    await controlPlane.releaseAdmin(env, job.job_id, workerId, job.lease_token).catch(() => {});
    throw error;
  }
}

async function processJob(env, job, workerId) {
  let state = "CLAIMED";
  let project = null;
  try {
    await verifyOrigin(env, job);
    const release = await loadRelease(env, job);
    await recordStep(env, job, workerId, "CLAIMED", "PROJECT_CREATING", "PROJECT_CREATE");
    state = "PROJECT_CREATING";
    project = await ensureProject(env, job, workerId);
    await recordStep(env, job, workerId, "PROJECT_CREATING", "PROJECT_READY", "PROJECT_READY", project.ref);
    state = "PROJECT_READY";
    await recordStep(env, job, workerId, "PROJECT_READY", "TEMPLATE_INSTALLING", "TEMPLATE_INSTALL", project.ref);
    state = "TEMPLATE_INSTALLING";
    await applyMigrations(env, project.ref, release);
    const tenantFirmId = await tenantInitializeFirm(project, job);
    const registeredTenantFirm = await controlPlane.registerTenantFirm(env, { p_job_id: job.job_id, p_worker_id: workerId, p_lease_token: job.lease_token, p_tenant_firm_id: tenantFirmId });
    if (registeredTenantFirm !== true) throw new ProvisioningError("TENANT_FIRM_REGISTRATION_REJECTED", false);
    await recordStep(env, job, workerId, "TEMPLATE_INSTALLING", "CONFIGURING", "CONFIGURE", project.ref);
    state = "CONFIGURING";
    await configureRuntime(env, job, project, release);
    await recordStep(env, job, workerId, "CONFIGURING", "VERIFYING", "VERIFY", project.ref);
    state = "VERIFYING";
    await verifyTenant(env, job, project);
    await recordStep(env, job, workerId, "VERIFYING", "AWAITING_ADMIN", "AWAITING_ADMIN", project.ref);
    state = "AWAITING_ADMIN";
  } catch (error) {
    const code = error?.code || "UNEXPECTED_PROVISIONING_ERROR";
    const next = error?.retryable === false ? "MANUAL_REVIEW" : "RETRYABLE_FAILED";
    if (state !== "AWAITING_ADMIN") {
      await recordStep(env, job, workerId, state, next, "FAILED", project?.ref || null, code).catch(() => {});
    }
    throw error;
  }
}

async function run(env) {
  requireEnvironment(env);
  const workerId = env.WORKER_ID || "tekgo-provisioner";
  const rows = await controlPlane.claim(env, workerId);
  const job = Array.isArray(rows) ? rows[0] : rows;
  if (job) await processJob(env, job, workerId);
  await processOneAdminConfirmation(env, workerId);
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === "/health") return Response.json({ ok: true, provisioning_enabled: env.PROVISIONING_ENABLED === "true" });
    return new Response("Not found", { status: 404 });
  },
  async scheduled(_controller, env, ctx) {
    if (env.PROVISIONING_ENABLED !== "true") return;
    ctx.waitUntil(run(env).catch((error) => {
      // Never log credentials, request bodies, invitation tokens or provider responses.
      console.error(JSON.stringify({ event: "provisioning_run_failed", code: error.code || "UNEXPECTED_PROVISIONING_ERROR" }));
    }));
  },
};
