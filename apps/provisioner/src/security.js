export function normalizeCanonicalOrigin(value) {
  if (typeof value !== "string" || !value) return null;
  try {
    const url = new URL(value);
    if (url.protocol !== "https:" || url.origin !== value || url.pathname !== "/" ||
        url.search || url.hash || url.username || url.password) return null;
    return url.origin;
  } catch {
    return null;
  }
}

export function dnsTxtMatches(answer, expectedToken) {
  if (!Array.isArray(answer) || typeof expectedToken !== "string" || !expectedToken) return false;
  return answer.some((record) => {
    if (typeof record?.data !== "string") return false;
    const value = record.data.replace(/^"|"$/g, "").replace(/\\032/g, " ").trim();
    return value === expectedToken;
  });
}

export async function sha256Hex(input) {
  const bytes = typeof input === "string" ? new TextEncoder().encode(input) : input;
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

export function isInvitationExpired(invite, now = Date.now()) {
  const expiresAt = Date.parse(invite?.expires_at || "");
  return !Number.isFinite(expiresAt) || expiresAt <= now;
}

export function isSupabaseProjectRef(value) {
  return typeof value === "string" && /^[a-z]{20}$/.test(value);
}

export function selectCronGatewayToken(keys, publishableKey) {
  const legacyAnon = Array.isArray(keys)
    ? keys.find((key) => key?.name === "anon" || key?.type === "anon" || key?.type === "legacy_anon")
    : null;
  const legacyToken = legacyAnon?.api_key || legacyAnon?.key || null;
  const token = legacyToken || publishableKey || null;
  if (!token) throw new Error("No tenant cron gateway token is available");
  const verifyJwt = /^[A-Za-z0-9_-]+[.][A-Za-z0-9_-]+[.][A-Za-z0-9_-]+$/.test(token);
  return { token, verifyJwt, source: legacyToken ? "legacy_anon" : "publishable" };
}

export function projectName(slug, jobId) {
  const safeSlug = String(slug || "").toLowerCase().replace(/[^a-z0-9-]/g, "-").replace(/-+/g, "-").replace(/^-|-$/g, "").slice(0, 42);
  const suffix = String(jobId || "").replace(/-/g, "").slice(0, 8).toLowerCase();
  if (!safeSlug || suffix.length !== 8) throw new Error("Invalid firm slug or provisioning job ID");
  return `tekgo-${safeSlug}-${suffix}`.slice(0, 63);
}

export function randomHex(bytes = 32) {
  const data = crypto.getRandomValues(new Uint8Array(bytes));
  return [...data].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function decodeBase64(value) {
  return Uint8Array.from(atob(value), (c) => c.charCodeAt(0));
}
function encodeBase64(value) {
  let binary = "";
  for (const b of value) binary += String.fromCharCode(b);
  return btoa(binary);
}

async function encryptionKey(encodedKey) {
  const raw = decodeBase64(encodedKey);
  if (raw.length !== 32) throw new Error("TENANT_SECRET_ENCRYPTION_KEY must decode to 32 bytes");
  return crypto.subtle.importKey("raw", raw, "AES-GCM", false, ["encrypt", "decrypt"]);
}

export async function encryptJson(value, encodedKey) {
  const key = await encryptionKey(encodedKey);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const plaintext = new TextEncoder().encode(JSON.stringify(value));
  const ciphertext = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, key, plaintext);
  return `v1.${encodeBase64(iv)}.${encodeBase64(new Uint8Array(ciphertext))}`;
}

export async function decryptJson(value, encodedKey) {
  if (typeof value !== "string" || !value.startsWith("v1.")) throw new Error("Unsupported encrypted tenant secret bundle");
  const [, ivPart, cipherPart] = value.split(".");
  if (!ivPart || !cipherPart) throw new Error("Malformed encrypted tenant secret bundle");
  const key = await encryptionKey(encodedKey);
  const plaintext = await crypto.subtle.decrypt({ name: "AES-GCM", iv: decodeBase64(ivPart) }, key, decodeBase64(cipherPart));
  return JSON.parse(new TextDecoder().decode(plaintext));
}

export async function hmacSha256Hex(secret, message) {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = new Uint8Array(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(message)));
  return Array.from(signature, (byte) => byte.toString(16).padStart(2, "0")).join("");
}
