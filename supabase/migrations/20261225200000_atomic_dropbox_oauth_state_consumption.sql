-- TEK.Go: atomic, single-use Dropbox OAuth state consumption.
-- Artifact only. Do NOT execute against Supabase without separate migration approval.
-- Target branch: feat/owner-dashboard-navigation
-- Project: uqmvyivngvmmdafwiyuy
--
-- firm_dropbox_oauth_states.state_hash is the table primary key.
-- DELETE ... RETURNING is the single atomic consume operation. PostgreSQL row
-- locking ensures competing callbacks cannot both return the same state.
-- clock_timestamp() returns the actual wall-clock time when evaluated; unlike
-- statement_timestamp(), it is not fixed at statement start.

begin;

create or replace function public.consume_firm_dropbox_oauth_state(
  p_state_hash text
)
returns table (
  firm_id uuid,
  user_id uuid
)
language sql
security invoker
set search_path = ''
as $function$
  delete from public.firm_dropbox_oauth_states as oauth_state
  where oauth_state.state_hash = p_state_hash
    and oauth_state.expires_at > pg_catalog.clock_timestamp()
  returning oauth_state.firm_id, oauth_state.user_id;
$function$;

-- PostgreSQL grants EXECUTE to PUBLIC by default. Remove all inherited and
-- explicit API-role access, then grant only the trusted Edge Function role.
revoke all on function public.consume_firm_dropbox_oauth_state(text)
  from public, anon, authenticated, service_role;

grant execute on function public.consume_firm_dropbox_oauth_state(text)
  to service_role;

comment on function public.consume_firm_dropbox_oauth_state(text) is
  'Atomically consumes one unexpired Dropbox OAuth state; executable only by service_role.';

commit;
