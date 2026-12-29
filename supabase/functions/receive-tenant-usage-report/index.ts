import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const json = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json(405, { error: "Method not allowed" });
  const controlUrl = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!controlUrl || !serviceKey) return json(500, { error: "Reporting receiver is not configured." });

  const authorization = req.headers.get("Authorization") || "";
  const token = authorization.replace(/^Bearer\s+/i, "").trim();
  if (token.length < 40 || token.length > 256) return json(401, { error: "A valid reporting token is required." });

  const headers = {
    apikey: serviceKey,
    Authorization: "Bearer " + serviceKey,
    "Content-Type": "application/json",
  };

  try {
    const validation = await fetch(controlUrl + "/rest/v1/rpc/validate_tenant_usage_token", {
      method: "POST",
      headers,
      body: JSON.stringify({ p_token: token }),
    });
    if (!validation.ok) return json(503, { error: "Reporting token validation is unavailable." });
    const firmId = await validation.json();
    if (typeof firmId !== "string" || !/^[0-9a-f-]{36}$/i.test(firmId)) {
      return json(401, { error: "Reporting token is invalid or revoked." });
    }

    const input = await req.json();
    const allowedFields = new Set(["member_count", "file_count", "storage_bytes", "last_backup_status", "last_backup_at", "successful_backups_30d", "failed_backups_30d"]);
    if (!input || typeof input !== "object" || Array.isArray(input) ||
        Object.keys(input).some((key) => !allowedFields.has(key))) {
      return json(400, { error: "Only the documented aggregate usage fields are accepted." });
    }
    const integer = (value: unknown, max: number) =>
      Number.isSafeInteger(value) && Number(value) >= 0 && Number(value) <= max;
    const memberCount = input?.member_count;
    const fileCount = input?.file_count;
    const storageBytes = input?.storage_bytes;
    const successful = input?.successful_backups_30d;
    const failed = input?.failed_backups_30d;
    const backupStatus = input?.last_backup_status;
    const allowedStatuses = ["succeeded", "failed", "running", "none", "unknown"];
    const backupAt = input?.last_backup_at == null ? null : String(input.last_backup_at);

    if (!integer(memberCount, 100000) ||
        !integer(fileCount, 1000000000) ||
        !integer(storageBytes, Number.MAX_SAFE_INTEGER) ||
        !integer(successful, 1000000) ||
        !integer(failed, 1000000) ||
        !allowedStatuses.includes(backupStatus) ||
        (backupAt !== null && (Number.isNaN(Date.parse(backupAt)) || backupAt.length > 40))) {
      return json(400, { error: "The aggregate usage report contains invalid values." });
    }

    const saved = await fetch(controlUrl + "/rest/v1/rpc/record_tenant_usage_report", {
      method: "POST",
      headers,
      body: JSON.stringify({
        p_firm_id: firmId,
        p_member_count: memberCount,
        p_file_count: fileCount,
        p_storage_bytes: storageBytes,
        p_last_backup_status: backupStatus,
        p_last_backup_at: backupAt,
        p_successful_backups_30d: successful,
        p_failed_backups_30d: failed,
      }),
    });
    if (!saved.ok) {
      console.error("Unable to save tenant aggregate report", saved.status, await saved.text());
      return json(502, { error: "The usage report could not be stored." });
    }
    return json(200, { accepted: true, reported_at: new Date().toISOString() });
  } catch (error) {
    console.error("Tenant usage report failed", error);
    return json(500, { error: "The usage report could not be processed." });
  }
});
