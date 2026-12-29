// Public browser configuration. Supabase publishable keys are public by design.
// Firm access codes select a tenant; they do not grant data access. Authentication,
// active membership and each project's RLS/storage policies remain authoritative.
window.$$$ = (selector) => document.querySelectorAll(selector);
(() => {
  const { createClient } = window.supabase || {};
  if (!createClient) {
    window.tekGoSupabaseError = "Supabase could not be loaded. Refresh the page and try again.";
    return;
  }

  // One application URL. The user's firm access key selects the isolated backend.
  // Keep each project's auth storage key stable so existing sessions can be restored.
  const tenants = {
    tekgo: {
      id: "tekgo",
      name: "TEK Legal Chambers",
      accessCode: "54dc7bb592c3e50e07cca25d",
      url: "https://uqmvyivngvmmdafwiyuy.supabase.co",
      key: "sb_publishable_HSasnq2x2t456fKAbMDIxQ_NS8ywcFT",
      storagePrefix: "tekgo",
    },
    lefikeng: {
      id: "lefikeng",
      name: "Lefikeng Group Pty Ltd",
      accessCode: "5bf01123e9dcc8939e783a34",
      url: "https://crbqhkiwfxpnhlciwuah.supabase.co",
      key: "sb_publishable_LtXDwMPulLQ88NswUVi8xg_BKnhIUl7",
      storagePrefix: "lefikeng",
    },
  };

  const selectionKey = "tekgo_selected_tenant";
  let activeTenant = null;
  let activeClients = null;
  const normalizeCode = (value) => String(value || "").trim().toLowerCase().replace(/\s+/g, "");

  function activate(tenant) {
    if (!tenant) return null;
    activeTenant = tenant;
    activeClients = {
      remembered: createClient(tenant.url, tenant.key, {
        auth: {
          autoRefreshToken: true,
          detectSessionInUrl: true,
          persistSession: true,
          storage: window.localStorage,
          storageKey: tenant.storagePrefix + "-auth",
        },
      }),
      temporary: createClient(tenant.url, tenant.key, {
        auth: {
          autoRefreshToken: true,
          detectSessionInUrl: true,
          persistSession: true,
          storage: window.sessionStorage,
          storageKey: tenant.storagePrefix + "-temporary-auth",
        },
      }),
    };
    window.localStorage.setItem(selectionKey, tenant.id);
    return activeClients;
  }

  function selectByAccessCode(code) {
    const normalized = normalizeCode(code);
    const tenant = Object.values(tenants).find((item) => normalizeCode(item.accessCode) === normalized);
    return activate(tenant);
  }

  function restore() {
    const queryTenant = new URLSearchParams(window.location.search).get("tenant");
    const tenantId = queryTenant || window.localStorage.getItem(selectionKey);
    return activate(tenantId ? tenants[tenantId] : null);
  }

  function clearSelection() {
    window.localStorage.removeItem(selectionKey);
    activeTenant = null;
    activeClients = null;
  }

  window.tekGoSupabaseClients = {
    selectByAccessCode,
    restore,
    clearSelection,
    getActiveTenant: () => activeTenant ? { id: activeTenant.id, name: activeTenant.name } : null,
    get remembered() { return activeClients?.remembered || null; },
    get temporary() { return activeClients?.temporary || null; },
  };
})();
