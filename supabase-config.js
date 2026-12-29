// Public browser configuration. Never put a Supabase secret/service_role key here.
window.$$$ = (selector) => document.querySelectorAll(selector);
(() => {
  const { createClient } = window.supabase || {};
  if (!createClient) { window.tekGoSupabaseError = "Supabase could not be loaded. Refresh the page and try again."; return; }

  // Keep each firm's data in its own Supabase project.
  const host = window.location.hostname.toLowerCase();
  const tenants = {
    "go.lekoetjeteboho.workers.dev": {
      url: "https://crbqhkiwfxpnhlciwuah.supabase.co",
      key: "sb_publishable_LtXDwMPulLQ88NswUVi8xg_BKnhIUl7",
    },
    "tek-go.lekoetjeteboho.workers.dev": {
      url: "https://uqmvyivngvmmdafwiyuy.supabase.co",
      key: "sb_publishable_HSasnq2x2t456fKAbMDIxQ_NS8ywcFT",
    },
  };
  const selected = tenants[host] || tenants["tek-go.lekoetjeteboho.workers.dev"];

  window.tekGoSupabaseClients = {
    remembered: createClient(selected.url, selected.key, {
      auth: {
        autoRefreshToken: true,
        detectSessionInUrl: true,
        persistSession: true,
        storage: window.localStorage,
        storageKey: "tekgo-auth",
      },
    }),
    temporary: createClient(selected.url, selected.key, {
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
