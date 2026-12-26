// Public routing configuration only. Never place a Supabase secret/service-role key here.
// Populate these two values during the dedicated tenant-frontend deployment.
window.TEKGO_CONTROL_PLANE_CONFIG = Object.freeze({
  url: "",
  publishableKey: "",
});
window.TEKGO_FEATURES = Object.freeze({ dropboxBackup: false });
