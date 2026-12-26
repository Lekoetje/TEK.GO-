-- TEK.Go: bind single-origin Dropbox OAuth states to a stable trusted origin ID.
-- Artifact only. Do NOT execute against Supabase without separate migration approval.
-- Transitional single-origin mode: TEKGO_ORIGIN_ID must be set to tekgo-primary.
-- Future multi-origin routing belongs in the central control-plane registry.

begin;

alter table public.firm_dropbox_oauth_states
  add column if not exists origin_id text not null default 'tekgo-primary';

alter table public.firm_dropbox_oauth_states
  add constraint firm_dropbox_oauth_states_origin_id_format
  check (origin_id ~ '^[a-z0-9][a-z0-9._-]{2,63}$');

-- PostgreSQL cannot change a function's OUT/RETURNS TABLE row type with
-- CREATE OR REPLACE. Drop and recreate the existing two-column RPC so the
-- third origin_id column is part of its declared return type.
drop function if exists public.consume_firm_dropbox_oauth_state(text);

create function public.consume_firm_dropbox_oauth_state(
  p_state_hash text
)
returns table (
  firm_id uuid,
  user_id uuid,
  origin_id text
)
language sql
security invoker
set search_path = ''
as $function$
  delete from public.firm_dropbox_oauth_states as oauth_state
  where oauth_state.state_hash = p_state_hash
    and oauth_state.expires_at > pg_catalog.clock_timestamp()
  returning oauth_state.firm_id, oauth_state.user_id, oauth_state.origin_id;
$function$;

revoke all on function public.consume_firm_dropbox_oauth_state(text)
  from public, anon, authenticated, service_role;

grant execute on function public.consume_firm_dropbox_oauth_state(text)
  to service_role;

comment on function public.consume_firm_dropbox_oauth_state(text) is
  'Atomically consumes one unexpired Dropbox OAuth state and returns its trusted origin ID; executable only by service_role.';

commit;
