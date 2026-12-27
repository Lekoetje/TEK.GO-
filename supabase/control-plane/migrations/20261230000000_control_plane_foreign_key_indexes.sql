begin;
create index if not exists platform_audit_events_actor_user_id_idx on control.platform_audit_events (actor_user_id);
create index if not exists platform_firms_created_by_idx on control.platform_firms (created_by);
create index if not exists provisioning_jobs_cost_approved_by_idx on control.provisioning_jobs (cost_approved_by);
create index if not exists provisioning_jobs_requested_by_idx on control.provisioning_jobs (requested_by);
create index if not exists provisioning_jobs_requested_template_version_idx on control.provisioning_jobs (requested_template_version);
create index if not exists release_validation_runs_recorded_by_idx on control.release_validation_runs (recorded_by);
create index if not exists tenant_admin_invitations_created_by_idx on control.tenant_admin_invitations (created_by);
commit;
