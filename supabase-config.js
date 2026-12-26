// Public browser configuration only. Never put a service_role key or database password here.
// The legacy root app continues to use its test/pitch project until the tenant app is cut over.
window.$$$ = (selector) => document.querySelectorAll(selector);
(() => {
  const { createClient } = window.supabase || {};
  if (!createClient) { window.tekGoSupabaseError = "Supabase could not be loaded. Refresh the page and try again."; return; }
  if (window.tekGoBootstrapError) { window.tekGoSupabaseError = window.tekGoBootstrapError; return; }
  const tenant = window.TEKGO_TENANT_CONFIG;
  const projectUrl = tenant?.projectUrl || "https://uqmvyivngvmmdafwiyuy.supabase.co";
  const publishableKey = tenant?.publishableKey || "sb_publishable_HSasnq2x2t456fKAbMDIxQ_NS8ywcFT";
  window.tekGoSupabaseClients = {
    remembered: createClient(projectUrl, publishableKey, {
      auth: {
        autoRefreshToken: true,
        detectSessionInUrl: true,
        persistSession: true,
        storage: window.localStorage,
        storageKey: tenant ? "tekgo-tenant-auth" : "tekgo-auth",
      },
    }),
  };
})();
