import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info, x-tekgo-monitor-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};

const response = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), { status, headers: corsHeaders });

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return response(405, { error: "Method not allowed" });

  const controlUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const authorization = req.headers.get("Authorization");
  const monitorSecret = req.headers.get("x-tekgo-monitor-secret");
  if (!controlUrl || !anonKey || !serviceKey) {
    return response(500, { error: "Verification service is not configured." });
  }

  try {
    const input = await req.json();
    const firmId = String(input?.firm_id || "");
    if (!/^[0-9a-f-]{36}$/i.test(firmId)) {
      return response(400, { error: "A valid firm reference is required." });
    }

    // Scheduled checks use a Vault-backed service secret. The secret is
    // validated through a service-role-only RPC; browser requests still
    // require a signed-in platform owner.
    let scheduledCall = false;
    if (monitorSecret) {
      const scheduledCheck = await fetch(controlUrl + "/rest/v1/rpc/owner_validate_monitor_secret", {
        method: "POST",
        headers: {
          apikey: serviceKey,
          Authorization: "Bearer " + serviceKey,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ p_secret: monitorSecret }),
      });
      if (!scheduledCheck.ok || await scheduledCheck.json() !== true) {
        return response(401, { error: "Scheduled monitoring authentication failed." });
      }
      scheduledCall = true;
    }

    let targetHeaders: Record<string, string>;
    if (scheduledCall) {
      targetHeaders = {
        apikey: serviceKey,
        Authorization: "Bearer " + serviceKey,
        "Content-Type": "application/json",
      };
    } else {
      if (!authorization) return response(401, { error: "Owner sign-in is required." });
      targetHeaders = {
        apikey: anonKey,
        Authorization: authorization,
        "Content-Type": "application/json",
      };
      const userCheck = await fetch(controlUrl + "/auth/v1/user", {
        headers: { apikey: anonKey, Authorization: authorization },
      });
      if (!userCheck.ok) return response(401, { error: "Owner sign-in has expired. Sign in again." });

      const ownerCheck = await fetch(controlUrl + "/rest/v1/rpc/owner_is_platform_owner", {
        method: "POST",
        headers: targetHeaders,
        body: "{}",
      });
      if (!ownerCheck.ok || await ownerCheck.json() !== true) {
        return response(403, { error: "Platform owner access is required." });
      }
    }

    const targetRpc = scheduledCall
      ? "owner_get_tenant_verification_target_for_monitor"
      : "owner_get_tenant_verification_target";
    const targetResponse = await fetch(controlUrl + "/rest/v1/rpc/" + targetRpc, {
      method: "POST",
      headers: targetHeaders,
      body: JSON.stringify({ p_firm_id: firmId }),
    });
    if (!targetResponse.ok) return response(400, { error: "The firm has no registered Supabase connection." });
    const targets = await targetResponse.json();
    const target = Array.isArray(targets) ? targets[0] : targets;
    if (!target?.project_ref || !target?.project_url || !target?.publishable_key) {
      return response(400, { error: "The firm connection details are incomplete." });
    }
    if (target.project_url !== "https://" + target.project_ref + ".supabase.co") {
      return response(400, { error: "The registered project URL does not match its project reference." });
    }

    const tenantHeaders = {
      apikey: target.publishable_key,
    };
    const checks: Record<string, unknown> = {};
    let databaseReachable = false;
    try {
      const api = await fetch(target.project_url + "/rest/v1/", {
        headers: { ...tenantHeaders, Accept: "application/openapi+json" },
      });
      databaseReachable = api.ok;
      checks.database = { ok: databaseReachable, http_status: api.status };
    } catch {
      checks.database = { ok: false, error: "REST API could not be reached." };
    }

    // Probe each expected relation directly with limit=0. This confirms that
    // PostgREST exposes the required table without reading tenant rows or
    // depending on whether the OpenAPI document is enabled for anonymous users.
    const requiredTables = ["firm_accounts", "firm_members", "matter_cases", "case_documents"];
    const tableChecks = await Promise.all(requiredTables.map(async (name) => {
      try {
        const table = await fetch(
          target.project_url + "/rest/v1/" + name + "?select=*&limit=0",
          { headers: tenantHeaders },
        );
        return { table: name, ok: table.ok, http_status: table.status };
      } catch {
        return { table: name, ok: false, error: "Table endpoint could not be reached." };
      }
    }));
    const missingTables = tableChecks.filter((item) => !item.ok).map((item) => item.table);
    // Some projects deny the OpenAPI root to publishable-key requests while
    // allowing the required zero-row relation probes. Those successful probes
    // are sufficient evidence that PostgREST and the tenant database respond.
    databaseReachable = databaseReachable || tableChecks.every((item) => item.ok);
    checks.database = {
      ok: databaseReachable,
      http_status: databaseReachable ? 200 : (checks.database as any)?.http_status,
      detail: "Database reachability is confirmed by the API root or all required zero-row table probes.",
    };
    checks.schema = {
      ok: databaseReachable && missingTables.length === 0,
      required_tables: requiredTables,
      table_checks: tableChecks,
      missing_tables: missingTables,
      detail: "Each table was probed with limit=0; no tenant rows were returned.",
    };
    checks.template = {
      ok: typeof target.template_version === "string" && /^\d+\.\d+\.\d+$/.test(target.template_version.trim()),
      template_version: target.template_version || null,
    };

    try {
      const auth = await fetch(target.project_url + "/auth/v1/settings", { headers: tenantHeaders });
      checks.auth = { ok: auth.ok, http_status: auth.status };
    } catch {
      checks.auth = { ok: false, error: "Auth endpoint could not be reached." };
    }

    try {
      const storage = await fetch(target.project_url + "/storage/v1/bucket", { headers: tenantHeaders });
      checks.storage = {
        ok: storage.ok || storage.status === 401 || storage.status === 403,
        http_status: storage.status,
        detail: "Storage service endpoint reachable; bucket contents were not read.",
      };
    } catch {
      checks.storage = { ok: false, error: "Storage endpoint could not be reached." };
    }

    const verified = ["database", "schema", "template", "auth", "storage"]
      .every((name) => (checks[name] as any)?.ok === true);
    const report = {
      checks,
      verified,
      template_version: target.template_version,
      checked_at: new Date().toISOString(),
      privacy: "Schema and service endpoints only. No tenant records, documents, or file contents were read.",
      security_scope: "The existing multi-firm separation template was not changed or re-audited by this connection check.",
    };

    const record = await fetch(controlUrl + "/rest/v1/rpc/owner_record_tenant_connection_check", {
      method: "POST",
      headers: {
        apikey: serviceKey,
        Authorization: "Bearer " + serviceKey,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        p_firm_id: firmId,
        p_project_ref: target.project_ref,
        p_connection_status: verified ? "verified" : "failed",
        p_report: report,
      }),
    });
    if (!record.ok) {
      const detail = await record.text();
      console.error("Could not save connection result", record.status, detail);
      return response(502, { error: "Connection was checked but its result could not be saved." });
    }

    return response(200, { firm_id: firmId, project_ref: target.project_ref, status: verified ? "verified" : "failed", report });
  } catch (error) {
    console.error("Tenant connection verification failed", error);
    return response(500, { error: "Tenant connection verification could not be completed." });
  }
});
