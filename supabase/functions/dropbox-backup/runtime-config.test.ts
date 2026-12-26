import { isValidDropboxRuntimeConfig, type DropboxRuntimeConfig } from "./runtime-config.ts";

const valid: DropboxRuntimeConfig = {
  supabaseUrl: "https://example.supabase.co",
  serviceKey: "service-role-secret",
  anonKey: "publishable-key",
  appKey: "dropbox-app-key",
  appSecret: "dropbox-app-secret",
  redirectUri: "https://example.supabase.co/functions/v1/dropbox-backup",
  encryptionKey: btoa("x".repeat(32)),
  appOrigin: "https://tek-go.example",
  originId: "tekgo-primary",
};

function assert(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

Deno.test("accepts complete canonical Dropbox runtime configuration", () => {
  assert(isValidDropboxRuntimeConfig(valid), "valid runtime configuration rejected");
});

Deno.test("rejects missing server secrets and invalid URLs", () => {
  assert(!isValidDropboxRuntimeConfig({ ...valid, serviceKey: "" }), "missing service key accepted");
  assert(!isValidDropboxRuntimeConfig({ ...valid, anonKey: "" }), "missing anon key accepted");
  assert(!isValidDropboxRuntimeConfig({ ...valid, supabaseUrl: "http://example.supabase.co" }), "HTTP Supabase URL accepted");
  assert(!isValidDropboxRuntimeConfig({ ...valid, redirectUri: "https://example.supabase.co" }), "redirect URI without callback path accepted");
  assert(!isValidDropboxRuntimeConfig({ ...valid, redirectUri: "https://user:pass@example.supabase.co/functions/v1/callback" }), "credential-bearing redirect URI accepted");
});

Deno.test("rejects malformed encryption keys and identical privileged/public keys", () => {
  assert(!isValidDropboxRuntimeConfig({ ...valid, encryptionKey: "not-base64" }), "malformed encryption key accepted");
  assert(!isValidDropboxRuntimeConfig({ ...valid, encryptionKey: btoa("short") }), "short encryption key accepted");
  assert(!isValidDropboxRuntimeConfig({ ...valid, serviceKey: "same", anonKey: "same" }), "identical service and anon keys accepted");
});
