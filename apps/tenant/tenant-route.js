const PROJECT_HOST = /^[a-z]{20}\\.supabase\\.co$/;
const PUBLISHABLE_KEY = /^sb_publishable_[A-Za-z0-9_-]{20,}$/;
const LEGACY_ANON_JWT = /^[A-Za-z0-9_-]+[.][A-Za-z0-9_-]+[.][A-Za-z0-9_-]+$/;

function validPublicKey(value) {
  return typeof value === "string" && (PUBLISHABLE_KEY.test(value) || LEGACY_ANON_JWT.test(value));
}

export function validateTenantRoute(route, currentOrigin) {
  if (!route || typeof route !== "object" || typeof currentOrigin !== "string") return null;
  const { project_url, publishable_key, canonical_origin, origin_id, template_version, bootstrap_required } = route;
  try {
    const current = new URL(currentOrigin);
    if (current.protocol !== "https:" || current.origin !== currentOrigin || current.pathname !== "/" ||
        current.search || current.hash || current.username || current.password) return null;
  } catch { return null; }
  if (canonical_origin !== currentOrigin) return null;
  if (typeof project_url !== "string") return null;
  try {
    const project = new URL(project_url);
    if (project.origin !== project_url || !PROJECT_HOST.test(project.hostname) || project.pathname !== "/" ||
        project.search || project.hash || project.username || project.password) return null;
  } catch { return null; }
  if (!validPublicKey(publishable_key)) return null;
  if (typeof origin_id !== "string" || !/^[a-z0-9][a-z0-9._-]{2,63}$/.test(origin_id)) return null;
  if (typeof template_version !== "string" || !/^\\d+\\.\\d+\\.\\d+$/.test(template_version)) return null;
  if (typeof bootstrap_required !== "boolean") return null;
  return Object.freeze({
    projectUrl: project_url,
    publishableKey: publishable_key,
    canonicalOrigin: canonical_origin,
    originId: origin_id,
    templateVersion: template_version,
    bootstrapRequired: bootstrap_required,
  });
}

export function validateControlPlaneConfig(config) {
  if (!config || typeof config !== "object" || typeof config.url !== "string" || !validPublicKey(config.publishableKey)) return false;
  try {
    const url = new URL(config.url);
    return url.protocol === "https:" && url.origin === config.url && PROJECT_HOST.test(url.hostname) &&
      url.pathname === "/" && !url.search && !url.hash && !url.username && !url.password;
  } catch { return false; }
}
