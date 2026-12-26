export class OAuthStateConsumptionError extends Error {
  status: number;
  constructor(message: string, status: number) {
    super(message);
    this.name = "OAuthStateConsumptionError";
    this.status = status;
  }
}

type OAuthState = { firm_id: string; user_id: string; origin_id: string };
type FetchLike = (input: RequestInfo | URL, init?: RequestInit) => Promise<Response>;

/**
 * Consume a Dropbox OAuth state through the single-use database RPC.
 * A missing row means invalid, expired, or already consumed state (HTTP 400).
 * Transport, PostgREST, and response-integrity failures fail closed (HTTP 503).
 */
export async function consumeOAuthState(
  rpcUrl: string,
  headers: Record<string, string>,
  stateHash: string,
  fetcher: FetchLike = fetch,
): Promise<OAuthState> {
  if (!stateHash) {
    throw new OAuthStateConsumptionError("Dropbox OAuth state is invalid, expired, or already used.", 400);
  }

  let response: Response;
  try {
    response = await fetcher(rpcUrl, {
      method: "POST",
      headers,
      body: JSON.stringify({ p_state_hash: stateHash }),
    });
  } catch {
    throw new OAuthStateConsumptionError("Could not validate Dropbox authorization state. Please try again.", 503);
  }

  if (!response.ok) {
    throw new OAuthStateConsumptionError("Could not validate Dropbox authorization state. Please try again.", 503);
  }

  let rows: unknown;
  try {
    rows = await response.json();
  } catch {
    throw new OAuthStateConsumptionError("Dropbox authorization state response was invalid.", 503);
  }

  if (!Array.isArray(rows)) {
    throw new OAuthStateConsumptionError("Dropbox authorization state response was invalid.", 503);
  }
  if (rows.length === 0) {
    throw new OAuthStateConsumptionError("Dropbox OAuth state is invalid, expired, or already used.", 400);
  }
  if (rows.length !== 1) {
    throw new OAuthStateConsumptionError("Dropbox authorization state integrity check failed.", 503);
  }

  const row = rows[0] as Record<string, unknown>;
  if (typeof row.firm_id !== "string" || typeof row.user_id !== "string" || typeof row.origin_id !== "string") {
    throw new OAuthStateConsumptionError("Dropbox authorization state response was invalid.", 503);
  }

  return { firm_id: row.firm_id, user_id: row.user_id, origin_id: row.origin_id };
}
