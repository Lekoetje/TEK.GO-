import { consumeOAuthState, OAuthStateConsumptionError } from "./oauth-state.ts";

function assert(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}
function response(rows: unknown, status = 200): Response {
  return new Response(JSON.stringify(rows), { status, headers: { "Content-Type": "application/json" } });
}
const row = { firm_id: "11111111-1111-4111-8111-111111111111", user_id: "22222222-2222-4222-8222-222222222222", origin_id: "tekgo-primary" };
const headers = { apikey: "test-service-key", Authorization: "Bearer test-service-key", "Content-Type": "application/json" };

Deno.test("one valid state returns exactly one initiating firm and user", async () => {
  const result = await consumeOAuthState("https://example.test/rest/v1/rpc/consume_firm_dropbox_oauth_state", headers, "hash", async (_input, init) => {
    assert(init?.method === "POST", "RPC must use POST");
    assert(JSON.parse(String(init?.body)).p_state_hash === "hash", "RPC must send the hash");
    return response([row]);
  });
  assert(result.firm_id === row.firm_id && result.user_id === row.user_id && result.origin_id === row.origin_id, "unexpected state result");
});

Deno.test("simultaneous callbacks: only one callback receives a consumed state", async () => {
  let consumed = false;
  const atomicMock = async (): Promise<Response> => {
    // Models the database DELETE ... RETURNING winner: the first invocation
    // consumes the unique state before another invocation can observe it.
    if (consumed) return response([]);
    consumed = true;
    return response([row]);
  };
  const results = await Promise.allSettled([
    consumeOAuthState("https://example.test/rpc", headers, "same-hash", atomicMock),
    consumeOAuthState("https://example.test/rpc", headers, "same-hash", atomicMock),
  ]);
  const successes = results.filter(result => result.status === "fulfilled").length;
  const failures = results.filter(result => result.status === "rejected").length;
  assert(successes === 1 && failures === 1, "exactly one concurrent callback must proceed");
});

Deno.test("replayed state is rejected", async () => {
  try {
    await consumeOAuthState("https://example.test/rpc", headers, "replay", async () => response([]));
    throw new Error("replay unexpectedly accepted");
  } catch (error) {
    assert(error instanceof OAuthStateConsumptionError && error.status === 400, "replay must be rejected as invalid/consumed");
  }
});

Deno.test("expired state is rejected by an empty database result", async () => {
  try {
    await consumeOAuthState("https://example.test/rpc", headers, "expired", async () => response([]));
    throw new Error("expired state unexpectedly accepted");
  } catch (error) {
    assert(error instanceof OAuthStateConsumptionError && error.status === 400, "expired state must be rejected");
  }
});

Deno.test("invalid or missing state is rejected", async () => {
  try {
    await consumeOAuthState("https://example.test/rpc", headers, "", async () => response([row]));
    throw new Error("empty state unexpectedly accepted");
  } catch (error) {
    assert(error instanceof OAuthStateConsumptionError && error.status === 400, "empty state must be rejected");
  }
});

Deno.test("database HTTP and network failures fail closed", async () => {
  for (const fetcher of [
    async () => response({ message: "database unavailable" }, 500),
    async () => { throw new Error("network down"); },
  ]) {
    try {
      await consumeOAuthState("https://example.test/rpc", headers, "hash", fetcher);
      throw new Error("database failure unexpectedly accepted");
    } catch (error) {
      assert(error instanceof OAuthStateConsumptionError && error.status === 503, "database failure must fail closed");
    }
  }
});

Deno.test("unexpected multiple rows fail closed", async () => {
  try {
    await consumeOAuthState("https://example.test/rpc", headers, "duplicate", async () => response([row, row]));
    throw new Error("multiple rows unexpectedly accepted");
  } catch (error) {
    assert(error instanceof OAuthStateConsumptionError && error.status === 503, "multiple rows must fail closed");
  }
});

Deno.test("state without a trusted origin ID fails closed", async () => {
  try {
    await consumeOAuthState("https://example.test/rpc", headers, "missing-origin", async () =>
      response([{ firm_id: row.firm_id, user_id: row.user_id }]));
    throw new Error("state without origin ID unexpectedly accepted");
  } catch (error) {
    assert(error instanceof OAuthStateConsumptionError && error.status === 503, "missing origin ID must fail closed");
  }
});
