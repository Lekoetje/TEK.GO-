-- Run once in the dedicated TEK.Go control-plane project's SQL Editor as postgres.
-- First create the designated platform-owner Auth user and verify its email.
-- Replace the UUID below with that user's exact auth.users.id. Never use an email lookup
-- or a browser-callable bootstrap RPC to grant the first platform-owner identity.

do $bootstrap$
declare
  v_owner_user_id uuid := 'REPLACE_WITH_VERIFIED_OWNER_AUTH_USER_UUID'::uuid;
begin
  if not exists (
    select 1 from auth.users
    where id=v_owner_user_id and email_confirmed_at is not null
  ) then
    raise exception 'Verified platform-owner Auth user not found';
  end if;
  insert into control.platform_owners(user_id)
  values(v_owner_user_id)
  on conflict(user_id) do nothing;
end;
$bootstrap$;
