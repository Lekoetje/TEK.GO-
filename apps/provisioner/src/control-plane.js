async function rpc(env, name, args) {
  const base = env.CONTROL_PLANE_SUPABASE_URL.replace(/\/$/, "");
  const response = await fetch(`${base}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: {
      apikey: env.CONTROL_PLANE_SUPABASE_SECRET_KEY,
      Authorization: `Bearer ${env.CONTROL_PLANE_SUPABASE_SECRET_KEY}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(args),
  });
  if (!response.ok) throw new Error(`CONTROL_RPC_${name.toUpperCase()}_${response.status}`);
  return response.json();
}

export const controlPlane = {
  claim: (env, workerId) => rpc(env, "claim_provisioning_job", { p_worker_id: workerId, p_lease_seconds: 600 }),
  markOrigin: (env, firmId, originId, token) => rpc(env, "mark_tenant_origin_verified", { p_firm_id: firmId, p_origin_id: originId, p_verification_token: token }),
  registerProject: (env, args) => rpc(env, "register_tenant_project", args),
  registerTenantFirm: (env, args) => rpc(env, "register_tenant_firm", args),
  recordStep: (env, args) => rpc(env, "record_provisioning_step", args),
  claimAdmin: (env, workerId) => rpc(env, "claim_admin_confirmation_job", { p_worker_id: workerId, p_lease_seconds: 300 }),
  releaseAdmin: (env, jobId, workerId, lease) => rpc(env, "release_admin_confirmation_job", { p_job_id: jobId, p_worker_id: workerId, p_lease_token: lease }),
  createInvitation: (env, firmId, email, tokenHash, expiresAt) => rpc(env, "create_tenant_admin_invitation", {
    p_firm_id: firmId, p_email: email, p_token_hash: tokenHash, p_expires_at: expiresAt,
  }),
  confirmAdmin: (env, invitationId, tokenHash, userId, email, confirmedAt) => rpc(env, "confirm_tenant_admin_bootstrap", {
    p_invitation_id: invitationId, p_token_hash: tokenHash, p_admin_user_id: userId,
    p_confirmed_email: email, p_email_confirmed_at: confirmedAt,
  }),
};
