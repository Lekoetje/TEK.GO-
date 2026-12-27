import { validateControlPlaneConfig, validateTenantRoute } from "./tenant-route.js";

window.TEKGO_TENANT_CONFIG_REQUIRED = true;
window.$ = (selector) => document.querySelectorAll(selector);
window.$$ = (selector) => document.querySelectorAll(selector);

export async function bootstrapTenant() {
  const createClient = window.supabase?.createClient;
  if (!createClient) throw new Error("Supabase client library is unavailable.");
  const config = window.TEKGO_CONTROL_PLANE_CONFIG;
  if (!validateControlPlaneConfig(config)) throw new Error("Tenant routing service is not configured.");
  const control = createClient(config.url, config.publishableKey, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
  const params = new URLSearchParams(window.location.search);
  const queryToken = params.get("admin_invite");
  if (queryToken) window.sessionStorage.setItem("tekgo-admin-invite", queryToken);
  const invitationToken = queryToken || window.sessionStorage.getItem("tekgo-admin-invite");
  const { data, error } = await control.rpc("tenant_route_lookup", {
    p_canonical_origin: window.location.origin,
    p_invitation_token: invitationToken,
  });
  if (error) throw new Error("This firm address is not registered or is not active.");
  const row = Array.isArray(data) ? data[0] : data;
  const tenant = validateTenantRoute(row, window.location.origin);
  if (!tenant) throw new Error("The firm configuration is invalid or does not match this address.");
  if (tenant.bootstrapRequired && !invitationToken) throw new Error("A valid first-administrator invitation is required to initialize this firm.");
  window.TEKGO_TENANT_CONFIG = tenant;
  window.TEKGO_ADMIN_INVITATION_TOKEN = tenant.bootstrapRequired ? invitationToken : null;
  if (!tenant.bootstrapRequired) { window.sessionStorage.removeItem("tekgo-admin-invite"); window.sessionStorage.removeItem("tekgo-admin-invite-user"); }
  if (params.has("admin_invite")) { params.delete("admin_invite"); const cleanUrl = window.location.pathname + (params.toString() ? "?" + params.toString() : "") + window.location.hash; window.history.replaceState(null, "", cleanUrl); }
  window.tekGoSupabaseClients = {
    remembered: createClient(tenant.projectUrl, tenant.publishableKey, {
      auth: {
        autoRefreshToken: true,
        detectSessionInUrl: true,
        persistSession: true,
        storage: window.localStorage,
        storageKey: "tekgo-tenant-auth",
      },
    }),
  };
  window.dispatchEvent(new CustomEvent("tekgo:tenant-ready", { detail: { templateVersion: tenant.templateVersion } }));
  return tenant;
}

window.tekGoTenantReady = bootstrapTenant().catch(error => {
  window.tekGoBootstrapError = error instanceof Error ? error.message : "Tenant configuration failed.";
  document.documentElement.dataset.tekgoBootstrap = "failed";
  throw error;
});
