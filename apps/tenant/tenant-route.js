export function validateTenantRoute(route, currentOrigin) {
  if (!route || typeof route !== "object") return null;
  const { project_url, publishable_key, canonical_origin, origin_id, template_version, bootstrap_required } = route;
  if (typeof currentOrigin !== "string" || !currentOrigin.startsWith("https://")) return null;
  if (canonical_origin !== currentOrigin) return null;
  if (typeof project_url !== "string" || !/^https:\/\//.test(project_url)) return null;
  try {
    const project = new URL(project_url);
    if (project.origin !== project_url || project.pathname !== "/" || project.search || project.hash || project.username || project.password) return null;
  } catch { return null; }
  if (typeof publishable_key !== "string" || publishable_key.length < 20) return null;
  if (typeof origin_id !== "string" || !/^[a-z0-9][a-z0-9._-]{2,63}$/.test(origin_id)) return null;
  if (typeof template_version !== "string" || !/^\d+\.\d+\.\d+$/.test(template_version)) return null;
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
  if (!config || typeof config !== "object") return false;
  if (typeof config.url !== "string" || typeof config.publishableKey !== "string") return false;
  if (config.publishableKey.length < 20) return false;
  try {
    const url = new URL(config.url);
    return url.protocol === "https:" && url.origin === config.url && url.pathname === "/" &&
      !url.search && !url.hash && !url.username && !url.password;
  } catch { return false; }
}
