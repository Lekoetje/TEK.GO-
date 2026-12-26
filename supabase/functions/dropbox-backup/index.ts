import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { consumeOAuthState, OAuthStateConsumptionError } from "./oauth-state.ts";
import { isValidOriginConfig } from "./origin-config.ts";
import { isFirmScopedStoragePath } from "./backup-path.ts";
import { isValidDropboxRuntimeConfig } from "./runtime-config.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;
const APP_KEY = Deno.env.get("DROPBOX_APP_KEY")!;
const APP_SECRET = Deno.env.get("DROPBOX_APP_SECRET")!;
const REDIRECT_URI = Deno.env.get("DROPBOX_REDIRECT_URI")!;
const ENCRYPTION_KEY = Deno.env.get("BACKUP_ENCRYPTION_KEY")!;
const APP_ORIGIN = Deno.env.get("TEKGO_APP_ORIGIN") || "";
const ORIGIN_ID = Deno.env.get("TEKGO_ORIGIN_ID") || "";
const DB = SUPABASE_URL + "/rest/v1/";
const serviceHeaders = { apikey: SERVICE_KEY, "Content-Type": "application/json" };
const RUNTIME_CONFIG_VALID = isValidDropboxRuntimeConfig({
  supabaseUrl: SUPABASE_URL, serviceKey: SERVICE_KEY, anonKey: ANON_KEY,
  appKey: APP_KEY, appSecret: APP_SECRET, redirectUri: REDIRECT_URI,
  encryptionKey: ENCRYPTION_KEY, appOrigin: APP_ORIGIN, originId: ORIGIN_ID,
});
const cors = { "Access-Control-Allow-Origin": APP_ORIGIN, "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-retry-count, traceparent, tracestate, baggage", "Access-Control-Allow-Methods": "GET, POST, PUT, PATCH, DELETE, OPTIONS", "Vary": "Origin" };
function json(data: unknown, status = 200) { return new Response(JSON.stringify(data), { status, headers: { ...cors, "Content-Type": "application/json" } }); }
function b64(bytes: Uint8Array) { return btoa(String.fromCharCode(...bytes)); }
function fromB64(s: string) { return Uint8Array.from(atob(s), c => c.charCodeAt(0)); }
async function sha(s: string) { return b64(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)))); }
async function aesKey() {
  if (!ENCRYPTION_KEY) throw new Error("Backup encryption key is not configured.");
  const raw = fromB64(ENCRYPTION_KEY);
  if (raw.length !== 32) throw new Error("Backup encryption key must be a 32-byte base64 value.");
  return crypto.subtle.importKey("raw", raw, "AES-GCM", false, ["encrypt", "decrypt"]);
}
async function encrypt(value: string) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const cipher = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, await aesKey(), new TextEncoder().encode(value));
  return b64(iv) + "." + b64(new Uint8Array(cipher));
}
async function decrypt(value: string) {
  const [iv, cipher] = value.split(".");
  const plain = await crypto.subtle.decrypt({ name: "AES-GCM", iv: fromB64(iv) }, await aesKey(), fromB64(cipher));
  return new TextDecoder().decode(plain);
}
async function userFromRequest(req: Request) {
  const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
  if (!token) throw new AuthorizationError("Please sign in again.", 401);
  const r = await fetch(SUPABASE_URL + "/auth/v1/user", { headers: { apikey: ANON_KEY, Authorization: "Bearer " + token } });
  if (!r.ok) throw new AuthorizationError("Your sign-in session is invalid.", 401);
  return await r.json();
}
class RequestError extends Error {
  status = 400;
  constructor(message: string) { super(message); this.name = "RequestError"; }
}
class AuthorizationError extends Error {
  status: number;
  constructor(message: string, status = 403) { super(message); this.name = "AuthorizationError"; this.status = status; }
}
async function requireActiveFirmAdmin(userId: string, expectedFirmId?: string) {
  const firmFilter = expectedFirmId ? "&firm_id=eq." + encodeURIComponent(expectedFirmId) : "";
  const memberResp = await fetch(DB + "firm_members?user_id=eq." + encodeURIComponent(userId) + firmFilter + "&active=eq.true&select=firm_id,role", { headers: serviceHeaders });
  if (!memberResp.ok) throw new AuthorizationError("Could not verify firm membership.", 503);
  const members = await memberResp.json();
  if (!members.length) throw new AuthorizationError("An active firm membership is required.");
  const member = members[0];
  if (member.role !== "admin") throw new AuthorizationError("Only an active firm administrator can manage Dropbox.");
  if (expectedFirmId && member.firm_id !== expectedFirmId) throw new AuthorizationError("This Dropbox authorization does not belong to your firm.");
  const firmResp = await fetch(DB + "firm_accounts?id=eq." + encodeURIComponent(member.firm_id) + "&select=id,status", { headers: serviceHeaders });
  if (!firmResp.ok) throw new AuthorizationError("Could not verify firm status.", 503);
  const firms = await firmResp.json();
  if (!firms.length || firms[0].status !== "active") throw new AuthorizationError("This firm is not active.");
  return { firm_id: member.firm_id as string, role: member.role as string };
}
async function requireExistingAuthUser(userId: string) {
  const r = await fetch(SUPABASE_URL + "/auth/v1/admin/users/" + encodeURIComponent(userId), { headers: serviceHeaders });
  if (!r.ok) throw new AuthorizationError("The Dropbox authorization account is no longer available.");
  const data = await r.json();
  const account = data.user || data;
  if (account.id !== userId || (account.banned_until && new Date(account.banned_until).getTime() > Date.now())) {
    throw new AuthorizationError("The Dropbox authorization account is no longer active.");
  }
}
async function dropboxToken(code: string) {
  const body = new URLSearchParams({ code, grant_type: "authorization_code", redirect_uri: REDIRECT_URI });
  const r = await fetch("https://api.dropbox.com/oauth2/token", { method: "POST", headers: { Authorization: "Basic " + btoa(APP_KEY + ":" + APP_SECRET), "Content-Type": "application/x-www-form-urlencoded" }, body });
  const data = await r.json();
  if (!r.ok) throw new Error("Dropbox authorization failed: " + (data.error_description || data.error || "Unknown error"));
  if (!data.refresh_token) throw new Error("Dropbox did not issue a long-term refresh token. Disconnect and reconnect, choosing the requested permissions.");
  return data;
}
async function refreshDropboxToken(refreshToken: string) {
  const body = new URLSearchParams({ grant_type: "refresh_token", refresh_token: refreshToken });
  const r = await fetch("https://api.dropbox.com/oauth2/token", { method: "POST", headers: { Authorization: "Basic " + btoa(APP_KEY + ":" + APP_SECRET), "Content-Type": "application/x-www-form-urlencoded" }, body });
  const data = await r.json();
  if (!r.ok || !data.access_token) throw new Error("Could not refresh the Dropbox connection. Please reconnect Dropbox.");
  return data.access_token as string;
}
async function dbRows(table: string, firmId: string) {
  const all: any[] = [];
  for (let start = 0; ; start += 1000) {
    const url = DB + table + "?firm_id=eq." + encodeURIComponent(firmId) + "&select=*";
    const r = await fetch(url, { headers: { ...serviceHeaders, Range: start + "-" + (start + 999), Prefer: "count=none" } });
    if (!r.ok) throw new Error("Could not export " + table + ": " + await r.text());
    const rows = await r.json();
    all.push(...rows);
    if (rows.length < 1000) break;
    if (all.length > 50000) throw new Error("This firm has too many records for one backup. Contact support for a staged backup.");
  }
  return all;
}
async function dropboxApi(access: string, endpoint: string, body?: unknown) {
  const r = await fetch("https://api.dropboxapi.com/2/" + endpoint, { method: "POST", headers: { Authorization: "Bearer " + access, "Content-Type": "application/json" }, body: body === undefined ? undefined : JSON.stringify(body) });
  const text = await r.text();
  if (!r.ok && !text.includes("path/conflict/folder")) throw new Error("Dropbox " + endpoint + " failed: " + text.slice(0, 500));
  return text ? JSON.parse(text) : {};
}
async function ensureFolder(access: string, path: string) {
  try { await dropboxApi(access, "files/create_folder_v2", { path, autorename: false }); }
  catch (e) { if (!(e instanceof Error) || !e.message.includes("path/conflict/folder")) throw e; }
}
async function uploadDropbox(access: string, path: string, bytes: Uint8Array, contentType = "application/octet-stream") {
  if (bytes.byteLength > 150 * 1024 * 1024) throw new Error("A document is larger than Dropbox's single-upload limit. This backup was stopped safely.");
  const uploadBody = new ArrayBuffer(bytes.byteLength);
  new Uint8Array(uploadBody).set(bytes);
  const r = await fetch("https://content.dropboxapi.com/2/files/upload", {
    method: "POST",
    headers: { Authorization: "Bearer " + access, "Content-Type": "application/octet-stream", "Dropbox-API-Arg": JSON.stringify({ path, mode: "add", autorename: true, mute: true, strict_conflict: false }) },
    body: uploadBody,
  });
  if (!r.ok) throw new Error("Dropbox could not save " + path + ": " + (await r.text()).slice(0, 500));
  return await r.json();
}
async function storageFile(firmId: string, path: string) {
  if (!isFirmScopedStoragePath(firmId, path)) {
    throw new Error("A stored document path does not belong to this firm. Backup stopped to protect tenant isolation.");
  }
  const encoded = path.split("/").map(encodeURIComponent).join("/");
  const r = await fetch(SUPABASE_URL + "/storage/v1/object/authenticated/case-files/" + encoded, { headers: { apikey: SERVICE_KEY } });
  if (!r.ok) throw new Error("Could not read stored document " + path + ": " + r.status);
  return new Uint8Array(await r.arrayBuffer());
}
async function updateRun(id: string, patch: Record<string, unknown>) {
  const r = await fetch(DB + "firm_backup_runs?id=eq." + encodeURIComponent(id), { method: "PATCH", headers: { ...serviceHeaders, Prefer: "return=minimal" }, body: JSON.stringify(patch) });
  if (!r.ok) throw new Error("Could not update backup status.");
}
async function runBackup(firmId: string, userId: string, options: { scope?: string; case_ids?: string[] }) {
  const scope = options.scope === "selected" ? "selected" : "full";
  const selectedIds = [...new Set((Array.isArray(options.case_ids) ? options.case_ids : []).filter((id): id is string => typeof id === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(id)))];
  if (options.scope !== "selected" && options.scope !== "full") throw new RequestError("Choose a valid backup scope.");
  if (scope === "selected" && !selectedIds.length) throw new RequestError("Select at least one case file for a selected backup.");
  const connResp = await fetch(DB + "firm_dropbox_connections?firm_id=eq." + encodeURIComponent(firmId) + "&select=encrypted_refresh_token", { headers: serviceHeaders });
  const connections = await connResp.json();
  if (!connResp.ok || !connections.length) throw new Error("Connect this firm's Dropbox before starting a backup.");
  const access = await refreshDropboxToken(await decrypt(connections[0].encrypted_refresh_token));
  const firmResp = await fetch(DB + "firm_accounts?id=eq." + encodeURIComponent(firmId) + "&select=id,name,slug,status,created_at", { headers: serviceHeaders });
  const firms = await firmResp.json();
  if (!firmResp.ok || !firms.length) throw new Error("Could not identify this firm.");
  const firm = firms[0];
  const stamp = new Date().toISOString().replace(/[:.]/g, "-");
  const root = "/TEK.Go Backups/" + String(firm.slug || firm.id).replace(/[^a-zA-Z0-9_-]/g, "-");
  const dest = root + "/" + stamp;
  const ins = await fetch(DB + "firm_backup_runs", { method: "POST", headers: { ...serviceHeaders, Prefer: "return=representation" }, body: JSON.stringify({ firm_id: firmId, started_by: userId, status: "started", dropbox_path: dest }) });
  const created = await ins.json();
  if (!ins.ok || !created.length) throw new Error("Could not start the backup record.");
  const runId = created[0].id;
  let fileCount = 0, recordCount = 0;
  try {
    await ensureFolder(access, "/TEK.Go Backups");
    await ensureFolder(access, root);
    await ensureFolder(access, dest);
    const tables = scope === "selected" ? ["matter_cases", "case_folders", "case_documents", "calendar_events", "calendar_reminders"] : ["matter_cases", "case_folders", "case_documents", "calendar_events", "calendar_reminders", "activity_logs", "firm_members"];
    const exports: Record<string, any[]> = {};
    for (const table of tables) exports[table] = await dbRows(table, firmId);
    if (scope === "selected") {
      exports.matter_cases = exports.matter_cases.filter(row => selectedIds.includes(row.id));
      if (exports.matter_cases.length !== selectedIds.length) throw new Error("One or more selected case files do not belong to this firm.");
      const folderIds = new Set(exports.matter_cases.map(row => row.folder_id).filter(Boolean));
      exports.case_folders = exports.case_folders.filter(row => folderIds.has(row.id));
      exports.case_documents = exports.case_documents.filter(row => selectedIds.includes(row.case_id));
      exports.calendar_events = exports.calendar_events.filter(row => selectedIds.includes(row.case_id));
      const eventIds = new Set(exports.calendar_events.map(row => row.id));
      exports.calendar_reminders = exports.calendar_reminders.filter(row => eventIds.has(row.event_id));
    }
    for (const [table, rows] of Object.entries(exports)) {
      recordCount += rows.length;
      const bytes = new TextEncoder().encode(JSON.stringify({ table, firm_id: firmId, exported_at: new Date().toISOString(), rows }, null, 2));
      await uploadDropbox(access, dest + "/" + table + ".json", bytes, "application/json");
      fileCount++;
    }
    const docs = exports.case_documents || [];
    const docFolder = dest + "/documents";
    await ensureFolder(access, docFolder);
    let downloaded = 0;
    for (const doc of docs) {
      if (!doc.storage_path) continue;
      const bytes = await storageFile(firmId, doc.storage_path);
      const safeName = String(doc.file_name || doc.id).normalize("NFC").replace(/[^a-zA-Z0-9._ -]/g, "_").slice(0, 120);
      const path = docFolder + "/" + String(doc.id) + "-" + safeName;
      await uploadDropbox(access, path, bytes, "application/octet-stream");
      downloaded++;
      fileCount++;
    }
    const manifest = { product: "TEK.Go", format_version: 1, scope, selected_case_ids: scope === "selected" ? selectedIds : undefined, firm: { id: firm.id, name: firm.name, slug: firm.slug }, backup_started_at: new Date().toISOString(), records: Object.fromEntries(Object.entries(exports).map(([k,v]) => [k,v.length])), documents_in_storage: downloaded, note: "Firm data export. Authentication passwords and Dropbox credentials are not included." };
    await uploadDropbox(access, dest + "/manifest.json", new TextEncoder().encode(JSON.stringify(manifest, null, 2)), "application/json");
    fileCount++;
    await updateRun(runId, { status: "completed", files_backed_up: fileCount, records_backed_up: recordCount, completed_at: new Date().toISOString(), error_message: null });
    return { success: true, path: dest, files_backed_up: fileCount, records_backed_up: recordCount };
  } catch (e) {
    await updateRun(runId, { status: "failed", files_backed_up: fileCount, records_backed_up: recordCount, completed_at: new Date().toISOString(), error_message: e instanceof Error ? e.message.slice(0, 1000) : "Backup failed." });
    throw e;
  }
}

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("Origin");
  if (!RUNTIME_CONFIG_VALID || !isValidOriginConfig(APP_ORIGIN, ORIGIN_ID)) return new Response("Dropbox service configuration is incomplete or invalid.", { status: 503 });
  if (req.method === "OPTIONS") {
    if (origin !== APP_ORIGIN) return new Response("Origin is not allowed.", { status: 403 });
    return new Response("ok", { headers: cors });
  }
  try {
    if ((origin && origin !== APP_ORIGIN) || (req.method === "POST" && !origin)) {
      return json({ error: "This request did not come from the registered TEK.Go app." }, 403);
    }
    const url = new URL(req.url);
    if (req.method === "GET" && url.searchParams.has("code")) {
      const state = url.searchParams.get("state") || "";
      const code = url.searchParams.get("code") || "";
      if (!state || state.length > 128 || !code || code.length > 4096) return new Response("Dropbox OAuth state is invalid, expired, or already used.", { status: 400 });
      const stateHash = await sha(state);
      // The database atomically deletes and returns the state only if it is
      // unexpired according to database time. No callback may reuse the row.
      const saved = await consumeOAuthState(
        DB + "rpc/consume_firm_dropbox_oauth_state",
        serviceHeaders,
        stateHash,
      );
      if (saved.origin_id !== ORIGIN_ID) {
        return new Response("Dropbox authorization origin is invalid or no longer active.", { status: 400 });
      }
      // OAuth state identifies the initiating firm, user and trusted app origin;
      // it is not continuing authorization.
      await requireExistingAuthUser(saved.user_id);
      await requireActiveFirmAdmin(saved.user_id, saved.firm_id);
      const token = await dropboxToken(code);
      const accountResp = await fetch("https://api.dropboxapi.com/2/users/get_current_account", { method: "POST", headers: { Authorization: "Bearer " + token.access_token } });
      const account = await accountResp.json();
      if (!accountResp.ok) throw new Error("Could not read the Dropbox account details.");
      // Revalidate immediately before the privileged connection upsert.
      await requireExistingAuthUser(saved.user_id);
      await requireActiveFirmAdmin(saved.user_id, saved.firm_id);
      const up = await fetch(DB + "firm_dropbox_connections?on_conflict=firm_id", { method: "POST", headers: { ...serviceHeaders, Prefer: "resolution=merge-duplicates,return=minimal" }, body: JSON.stringify({ firm_id: saved.firm_id, dropbox_account_id: account.account_id, dropbox_account_name: account.name?.display_name || "", encrypted_refresh_token: await encrypt(token.refresh_token), connected_by: saved.user_id, connected_at: new Date().toISOString(), updated_at: new Date().toISOString() }) });
      if (!up.ok) throw new Error("Could not save the Dropbox connection.");
      return Response.redirect(APP_ORIGIN + "/?dropbox=connected", 302);
    }
    if (req.method !== "POST") return json({ error: "Use POST for TEK.Go actions." }, 405);
    const user = await userFromRequest(req);
    // All Dropbox actions include connection metadata or backup history; require
    // a current active firm administrator before any action-specific work.
    const member = await requireActiveFirmAdmin(user.id);
    const firmId = member.firm_id;
    const body = await req.json();
    if (!body || typeof body !== "object" || Array.isArray(body)) throw new RequestError("Invalid Dropbox request.");
    if (body.action === "connect") {
      const state = b64(crypto.getRandomValues(new Uint8Array(32))).replace(/=+$/, "").replace(/\+/g, "-").replace(/\//g, "_");
      const saved = await fetch(DB + "firm_dropbox_oauth_states", { method: "POST", headers: { ...serviceHeaders, Prefer: "return=minimal" }, body: JSON.stringify({ state_hash: await sha(state), firm_id: firmId, user_id: user.id, origin_id: ORIGIN_ID, expires_at: new Date(Date.now() + 10 * 60 * 1000).toISOString() }) });
      if (!saved.ok) throw new Error("Could not start secure Dropbox authorization.");
      const auth = new URL("https://www.dropbox.com/oauth2/authorize");
      auth.searchParams.set("client_id", APP_KEY);
      auth.searchParams.set("response_type", "code");
      auth.searchParams.set("token_access_type", "offline");
       auth.searchParams.set("force_reapprove", "true");
       auth.searchParams.set("scope", "account_info.read files.content.write files.content.read files.metadata.read files.metadata.write");
      auth.searchParams.set("redirect_uri", REDIRECT_URI);
      auth.searchParams.set("state", state);
      return json({ authorization_url: auth.toString() });
    }
    if (body.action === "status") {
      const r = await fetch(DB + "firm_dropbox_connections?firm_id=eq." + encodeURIComponent(firmId) + "&select=dropbox_account_name,connected_at", { headers: serviceHeaders });
      if (!r.ok) throw new Error("Could not read Dropbox connection status.");
      const rows = await r.json();
      const runsResp = await fetch(DB + "firm_backup_runs?firm_id=eq." + encodeURIComponent(firmId) + "&select=id,status,dropbox_path,files_backed_up,records_backed_up,error_message,started_at,completed_at&order=started_at.desc&limit=5", { headers: serviceHeaders });
      const runs = await runsResp.json();
      return json({ connected: !!rows.length, account_name: rows[0]?.dropbox_account_name || null, connected_at: rows[0]?.connected_at || null, recent_backups: runsResp.ok ? runs : [] });
    }
    if (body.action === "backup") {
      if (body.approved !== true) throw new RequestError("Backup requires your explicit approval.");
      return json(await runBackup(firmId, user.id, { scope: body.scope, case_ids: body.case_ids }));
    }
    if (body.action === "disconnect") {
      const r = await fetch(DB + "firm_dropbox_connections?firm_id=eq." + encodeURIComponent(firmId), { method: "DELETE", headers: serviceHeaders });
      if (!r.ok) throw new Error("Could not disconnect Dropbox.");
      return json({ disconnected: true });
    }
    throw new RequestError("Unknown action.");
  } catch (error) {
    if (error instanceof RequestError || error instanceof AuthorizationError || error instanceof OAuthStateConsumptionError) {
      return json({ error: error.message }, error.status);
    }
    // Provider/database response bodies may contain sensitive implementation
    // details. Keep diagnostic logs minimal and return a generic server error.
    console.error("Dropbox request failed:", error instanceof Error ? error.name : "UnknownError");
    return json({ error: "Dropbox request could not be completed. Please try again or contact support." }, 500);
  }
});