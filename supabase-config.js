// Public browser configuration. Never put a Supabase secret/service_role key here.
window.$$$ = (selector) => document.querySelectorAll(selector);
(() => {
  const { createClient } = window.supabase || {};
  if (!createClient) {
    window.tekGoSupabaseError = "Supabase could not be loaded. Refresh the page and try again.";
    return;
  }

  // Each deployment hostname is pinned to exactly one firm's Supabase project.
  // Unknown hosts fail closed; they must never silently fall back to another firm's data.
  const host = window.location.hostname.toLowerCase();
  const tenants = {
    "go.lekoetjeteboho.workers.dev": {
      url: "https://crbqhkiwfxpnhlciwuah.supabase.co",
      key: "sb_publishable_LtXDwMPulLQ88NswUVi8xg_BKnhIUl7",
      storagePrefix: "lefikeng",
    },
    "tek-go.lekoetjeteboho.workers.dev": {
      url: "https://uqmvyivngvmmdafwiyuy.supabase.co",
      key: "sb_publishable_HSasnq2x2t456fKAbMDIxQ_NS8ywcFT",
      storagePrefix: "tekgo",
    },
  };
  const selected = tenants[host];
  if (!selected) {
    window.tekGoSupabaseError = "This TEK.Go address is not assigned to a firm backend.";
    return;
  }

  window.tekGoSupabaseClients = {
    remembered: createClient(selected.url, selected.key, {
      auth: {
        autoRefreshToken: true,
        detectSessionInUrl: true,
        persistSession: true,
        storage: window.localStorage,
        storageKey: selected.storagePrefix + "-auth",
      },
    }),
    temporary: createClient(selected.url, selected.key, {
      auth: {
        autoRefreshToken: true,
        detectSessionInUrl: true,
        persistSession: true,
        storage: window.sessionStorage,
        storageKey: selected.storagePrefix + "-temporary-auth",
      },
    }),
  };
})();
