import {
  decryptJson, dnsTxtMatches, encryptJson, isSupabaseProjectRef,
  hmacSha256Hex, isInvitationExpired, normalizeCanonicalOrigin, projectName, randomHex, selectCronGatewayToken, sha256Hex,
} from "./security.js";

function assert(condition, message) {
  if (!condition) throw new Error(message);
}

Deno.test("canonical origin validation is strict", () => {
  assert(normalizeCanonicalOrigin("https://firm.example") === "https://firm.example", "valid origin rejected");
  for (const value of ["http://firm.example", "https://firm.example/", "https://firm.example/path", "https://firm.example?x=1", "https://user:pass@firm.example", "not a URL"]) {
    assert(normalizeCanonicalOrigin(value) === null, `invalid origin accepted: ${value}`);
  }
});

Deno.test("DNS TXT challenge requires an exact value", () => {
  assert(dnsTxtMatches([{ data: '"abc123"' }], "abc123"), "quoted DNS TXT value not normalized");
  assert(!dnsTxtMatches([{ data: '"abc123-extra"' }], "abc123"), "partial DNS token accepted");
  assert(!dnsTxtMatches([], "abc123"), "empty DNS answer accepted");
});

Deno.test("cron gateway uses a legacy anon JWT when available", () => {
  const legacy = "eyJhbGciOiJIUzI1NiJ9.eyJyb2xlIjoiYW5vbiJ9.signature";
  const selected = selectCronGatewayToken([
    { name: "default", type: "publishable", api_key: "sb_publishable_example" },
    { name: "anon", type: "legacy", api_key: legacy },
  ], "sb_publishable_example");
  assert(selected.token === legacy && selected.verifyJwt && selected.source === "legacy_anon", "legacy anon JWT was not selected");
});

Deno.test("cron gateway falls back to publishable key with HMAC-only gateway mode", () => {
  const selected = selectCronGatewayToken([
    { name: "default", type: "publishable", api_key: "sb_publishable_example" },
    { name: "tekgo-provisioner", type: "secret", api_key: "sb_secret_example" },
  ], "sb_publishable_example");
  assert(selected.token === "sb_publishable_example" && !selected.verifyJwt && selected.source === "publishable", "modern publishable fallback was not selected");
});

Deno.test("project references and deterministic names are validated", () => {
  assert(isSupabaseProjectRef("abcdefghijklmnopqrst"), "valid project ref rejected");
  assert(!isSupabaseProjectRef("abc-def"), "invalid project ref accepted");
  assert(projectName("firm-name", "12345678-1234-1234-1234-123456789012") === "tekgo-firm-name-12345678", "project name not deterministic");
});

Deno.test("SHA-256 and encrypted secret bundles round-trip", async () => {
  assert(await sha256Hex("abc") === "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "SHA-256 mismatch");
  const key = btoa(String.fromCharCode(...new Uint8Array(32).fill(7)));
  const value = { service_key: "not-a-real-key", firm_id: "test" };
  const encrypted = await encryptJson(value, key);
  assert(!encrypted.includes("not-a-real-key"), "plaintext secret leaked into ciphertext");
  const restored = await decryptJson(encrypted, key);
  assert(restored.service_key === value.service_key && restored.firm_id === value.firm_id, "secret bundle did not round-trip");
});

Deno.test("random invitation token has the required hex length", () => {
  const token = randomHex(32);
  assert(/^[0-9a-f]{64}$/.test(token), "invalid invitation token");
});

Deno.test("first-admin invitation expiry is fail-closed and clock-aware", () => {
  const now = Date.parse("2026-12-26T07:00:00.000Z");
  assert(isInvitationExpired({ expires_at: "2026-12-26T06:59:59.000Z" }, now), "expired invitation was treated as active");
  assert(!isInvitationExpired({ expires_at: "2026-12-26T07:00:01.000Z" }, now), "active invitation was treated as expired");
  assert(isInvitationExpired({ expires_at: "not-a-date" }, now), "malformed expiry was accepted");
  assert(isInvitationExpired(null, now), "missing invitation was accepted");
});

Deno.test("HMAC helper emits lowercase SHA-256 hex compatible with the tenant verifier", async () => {
  const signature = await hmacSha256Hex("key", "The quick brown fox jumps over the lazy dog");
  assert(signature === "f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8", "HMAC-SHA256 output mismatch");
});
