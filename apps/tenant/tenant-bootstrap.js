import { validateControlPlaneConfig, validateTenantRoute } from "./tenant-route.js";

window.TEKGO_TENANT_CONFIG_REQUIRED = true;

export async function bootstrapTenant() {
  const createClient = window.supabase?.createClient;
  if (!createClient) throw new Error("Supabase client library is unavailable.");
  const config = window.TEKGO_CONTROL_PLANE_CONFIG;
  if (!validateControlPlaneConfig(config)) throw new Error("Tenant routing service is not configured.");
  const control = createClient(config.url, config.publishableKey, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
  const invitationToken = new URLSearchParams(window.location.search).get("admin_invite");
  window.TEKGO_ADMIN_INVITATION_TOKEN = invitationToken;
  const { data, error } = await control.rpc("tenant_route_lookup", {
    p_canonical_origin: window.location.origin,
    p_invitation_token: invitationToken,
  });
  if (error) throw new Error("This firm address is not registered or is not active.");
  const row = Array.isArray(data) ? data[0] : data;
  const tenant = validateTenantRoute(row, window.location.origin);
  if (!tenant) throw new Error("The firm configuration is invalid or does not match this address.");
  window.TEKGO_TENANT_CONFIG = tenant;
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
