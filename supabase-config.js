// Public browser configuration. Never put a Supabase secret/service_role key here.
window.$$$ = (selector) => document.querySelectorAll(selector);
(() => {
  const { createClient } = window.supabase || {};
  if (!createClient) { window.tekGoSupabaseError = "Supabase could not be loaded. Refresh the page and try again."; return; }
  const projectUrl = "https://uqmvyivngvmmdafwiyuy.supabase.co";
  const publishableKey = "sb_publishable_HSasnq2x2t456fKAbMDIxQ_NS8ywcFT";
  window.tekGoSupabaseClients = {
    remembered: createClient(projectUrl, publishableKey, {
      auth: {
        autoRefreshToken: true,
        detectSessionInUrl: true,
        persistSession: true,
        storage: window.localStorage,
        storageKey: "tekgo-auth",
      },
    }),
    temporary: createClient(projectUrl, publishableKey, {
      auth: {
        autoRefreshToken: true,
        detectSessionInUrl: true,
        persistSession: true,
        storage: window.sessionStorage,
        storageKey: "tekgo-temporary-auth",
      },
    }),
  };
})();
