import "jsr:@supabase/functions-js/edge-runtime.d.ts";
const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const resendKey = Deno.env.get("RESEND_API_KEY")!;
const fromEmail = Deno.env.get("TEKGO_FROM_EMAIL")!;
const headers = { apikey: serviceKey, Authorization: "Bearer " + serviceKey, "Content-Type": "application/json" };

function escapeHtml(value: unknown): string {
  return String(value ?? "").replace(/[&<>"']/g, (ch) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
  })[ch]!);
}
async function updateReminder(id: string, values: Record<string, unknown>) {
  const response = await fetch(supabaseUrl + "/rest/v1/calendar_reminders?id=eq." + encodeURIComponent(id), {
    method: "PATCH", headers: { ...headers, Prefer: "return=minimal" }, body: JSON.stringify(values),
  });
  if (!response.ok) throw new Error("Could not update reminder " + id + ": " + await response.text());
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });
  const timestamp = req.headers.get("x-tekgo-cron-timestamp") ?? "";
  const signature = req.headers.get("x-tekgo-cron-signature") ?? "";
  if (!supabaseUrl || !serviceKey || !resendKey || !fromEmail) return Response.json({ error: "Email sender secrets are not configured." }, { status: 503 });
  if (!/^\d{10,}$/.test(timestamp) || !/^[0-9a-f]{64}$/i.test(signature)) return new Response("Unauthorized", { status: 401 });

  try {
    const authResponse = await fetch(supabaseUrl + "/rest/v1/rpc/verify_tekgo_reminder_cron", {
      method: "POST", headers, body: JSON.stringify({ p_timestamp: timestamp, p_signature: signature }),
    });
    if (!authResponse.ok) {
      console.error("Cron signature verification service unavailable:", authResponse.status);
      return new Response("Authentication unavailable", { status: 503 });
    }
    if (await authResponse.json() !== true) return new Response("Unauthorized", { status: 401 });

    const claim = await fetch(supabaseUrl + "/rest/v1/rpc/claim_due_calendar_reminders", {
      method: "POST", headers, body: JSON.stringify({ p_limit: 100 }),
    });
    if (!claim.ok) throw new Error("Could not claim reminders: " + await claim.text());
    const reminders = await claim.json() as Array<Record<string, unknown>>;
    let sent = 0;
    let failed = 0;

    for (const reminder of reminders) {
      const id = String(reminder.id);
      try {
        const eventResponse = await fetch(
          supabaseUrl + "/rest/v1/calendar_events?id=eq." + encodeURIComponent(String(reminder.event_id)) + "&select=title,event_date,event_type,notes",
          { headers },
        );
        if (!eventResponse.ok) throw new Error(await eventResponse.text());
        const events = await eventResponse.json();
        const event = events[0];
        if (!event) {
          await updateReminder(id, { status: "failed", claimed_at: null, last_error: "Linked event no longer exists." });
          failed++;
          continue;
        }
        const kind = reminder.reminder_type === "day_before" ? "tomorrow" : "today";
        const subject = "TEK.Go reminder: " + event.title + " is " + kind;
        const html = '<div style="font-family:Arial,sans-serif;max-width:600px;margin:auto;color:#152b43">' +
          '<div style="background:#071a31;color:white;padding:18px 22px;font-size:22px;font-weight:bold">TEK.Go</div>' +
          '<div style="padding:22px;border:1px solid #dce5ef">' +
          '<p>This is your calendar reminder. Your event is ' + kind + '.</p>' +
          '<h2 style="margin-bottom:8px">' + escapeHtml(event.title) + '</h2>' +
          '<p><strong>Date:</strong> ' + escapeHtml(event.event_date) + '</p>' +
          '<p><strong>Type:</strong> ' + escapeHtml(event.event_type) + '</p>' +
          (event.notes ? '<p><strong>Notes:</strong> ' + escapeHtml(event.notes) + '</p>' : '') +
          '<p style="color:#718198;font-size:12px;margin-top:28px">This reminder was sent to the registered email of the member who created the event.</p>' +
          '</div></div>';

        const emailResponse = await fetch("https://api.resend.com/emails", {
          method: "POST",
          headers: { Authorization: "Bearer " + resendKey, "Content-Type": "application/json" },
          body: JSON.stringify({ from: fromEmail, to: [String(reminder.recipient_email)], subject, html, headers: { "X-Entity-Ref-ID": id } }),
        });
        if (!emailResponse.ok) throw new Error("Resend error: " + await emailResponse.text());
        await updateReminder(id, { status: "sent", sent_at: new Date().toISOString(), claimed_at: null, last_error: null });
        sent++;
      } catch (error) {
        await updateReminder(id, { status: "failed", claimed_at: null, last_error: String(error instanceof Error ? error.message : error).slice(0, 1500) });
        failed++;
      }
    }
    return Response.json({ claimed: reminders.length, sent, failed });
  } catch (error) {
    console.error("Reminder worker failed:", error);
    return Response.json({ error: "Reminder processing failed." }, { status: 500 });
  }
});