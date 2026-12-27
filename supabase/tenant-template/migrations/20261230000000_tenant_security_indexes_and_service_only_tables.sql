begin;

create index if not exists case_folders_created_by_idx
  on public.case_folders (created_by);
create index if not exists firm_admin_invitations_consumed_by_idx
  on public.firm_admin_invitations (consumed_by);
create index if not exists firm_backup_runs_firm_id_idx
  on public.firm_backup_runs (firm_id);
create index if not exists firm_backup_runs_started_by_idx
  on public.firm_backup_runs (started_by);
create index if not exists firm_dropbox_connections_connected_by_idx
  on public.firm_dropbox_connections (connected_by);
create index if not exists firm_dropbox_oauth_states_firm_id_idx
  on public.firm_dropbox_oauth_states (firm_id);
create index if not exists firm_dropbox_oauth_states_user_id_idx
  on public.firm_dropbox_oauth_states (user_id);

-- These records are accessed only by trusted server-side Edge Functions/RPCs.
-- RLS remains enabled; remove unnecessary Data API table privileges.
revoke all on table public.firm_backup_runs from anon, authenticated;
revoke all on table public.firm_dropbox_connections from anon, authenticated;
revoke all on table public.firm_dropbox_oauth_states from anon, authenticated;

commit;
