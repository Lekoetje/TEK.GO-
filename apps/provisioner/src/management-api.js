async function managementRequest(env, path, options = {}) {
  const response = await fetch(`https://api.supabase.com/v1${path}`, {
    ...options,
    headers: {
      Authorization: `Bearer ${env.SUPABASE_MANAGEMENT_TOKEN}`,
      ...(options.body instanceof FormData ? {} : { "Content-Type": "application/json" }),
      ...(options.headers || {}),
    },
  });
  if (!response.ok) throw new Error(`SUPABASE_MANAGEMENT_${response.status}`);
  if (response.status === 204) return null;
  return response.json();
}

export const managementApi = {
  listProjects: (env) => managementRequest(env, "/projects"),
  createProject: (env, body) => managementRequest(env, "/projects", { method: "POST", body: JSON.stringify(body) }),
  getProject: (env, ref) => managementRequest(env, `/projects/${encodeURIComponent(ref)}`),
  getApiKeys: (env, ref) => managementRequest(env, `/projects/${encodeURIComponent(ref)}/api-keys?reveal=true`),
  createApiKey: (env, ref, body) => managementRequest(env, `/projects/${encodeURIComponent(ref)}/api-keys`, { method: "POST", body: JSON.stringify(body) }),
  listMigrations: (env, ref) => managementRequest(env, `/projects/${encodeURIComponent(ref)}/database/migrations`),
  applyMigration: (env, ref, name, query) => managementRequest(env, `/projects/${encodeURIComponent(ref)}/database/migrations`, {
    method: "POST", body: JSON.stringify({ name, query }),
  }),
  patchAuthConfig: (env, ref, body) => managementRequest(env, `/projects/${encodeURIComponent(ref)}/config/auth`, { method: "PATCH", body: JSON.stringify(body) }),
  setSecrets: (env, ref, secrets) => managementRequest(env, `/projects/${encodeURIComponent(ref)}/secrets`, { method: "POST", body: JSON.stringify(secrets) }),
  deployFunction: async (env, ref, slug, files, metadata) => {
    const form = new FormData();
    form.set("metadata", JSON.stringify(metadata));
    for (const file of files) form.append("file", new Blob([file.content]), file.path);
    return managementRequest(env, `/projects/${encodeURIComponent(ref)}/functions/deploy?slug=${encodeURIComponent(slug)}`, { method: "POST", body: form });
  },
};
