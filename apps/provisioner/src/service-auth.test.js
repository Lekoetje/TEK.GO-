import assert from "node:assert/strict";
import test from "node:test";
import { controlPlane } from "./control-plane.js";
import { tenantRequest, tenantRpc } from "./index.js";

async function captureFetch(t, callback, responseBody = "true") {
  const originalFetch = globalThis.fetch;
  let captured;
  globalThis.fetch = async (url, options) => {
    captured = { url: String(url), options };
    return new Response(responseBody, {
      status: 200,
      headers: { "Content-Type": "application/json" },
    });
  };
  try {
    await callback();
    return captured;
  } finally {
    globalThis.fetch = originalFetch;
  }
}

test("control-plane secret key is sent as apikey, never as a bearer JWT", async (t) => {
  const secret = "sb_secret_control_plane_test";
  const captured = await captureFetch(t, () =>
    controlPlane.claim({
      CONTROL_PLANE_SUPABASE_URL: "https://abcdefghijklmnopqrst.supabase.co",
      CONTROL_PLANE_SUPABASE_SECRET_KEY: secret,
    }, "worker-test")
  );

  assert.equal(captured.options.headers.apikey, secret);
  assert.equal(captured.options.headers.Authorization, undefined);
});

test("tenant RPC and REST requests use the service key only in apikey", async (t) => {
  const secret = "sb_secret_tenant_test";
  const rpc = await captureFetch(t, () =>
    tenantRpc("https://abcdefghijklmnopqrst.supabase.co", secret, "test_rpc", {})
  );
  assert.equal(rpc.options.headers.apikey, secret);
  assert.equal(rpc.options.headers.Authorization, undefined);

  const rest = await captureFetch(t, () =>
    tenantRequest("https://abcdefghijklmnopqrst.supabase.co", secret, "/rest/v1/firm_accounts")
  , "[]");
  assert.equal(rest.options.headers.apikey, secret);
  assert.equal(rest.options.headers.Authorization, undefined);
});

test("first-admin confirmation forwards the tenant completion timestamp", async (t) => {
  const env = {
    CONTROL_PLANE_SUPABASE_URL: "https://abcdefghijklmnopqrst.supabase.co",
    CONTROL_PLANE_SUPABASE_SECRET_KEY: "sb_secret_control_plane_test",
  };
  const completedAt = "2026-12-26T07:00:00.500Z";
  const captured = await captureFetch(t, () =>
    controlPlane.confirmAdmin(
      env,
      "11111111-1111-4111-8111-111111111111",
      "a".repeat(64),
      "22222222-2222-4222-8222-222222222222",
      "admin@firm.test",
      "2026-12-26T07:00:00.000Z",
      completedAt,
    )
  );
  const body = JSON.parse(captured.options.body);
  assert.equal(body.p_bootstrap_completed_at, completedAt);
  assert.equal(captured.options.headers.apikey, env.CONTROL_PLANE_SUPABASE_SECRET_KEY);
  assert.equal(captured.options.headers.Authorization, undefined);
});
