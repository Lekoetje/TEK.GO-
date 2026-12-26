-- Tenant-side first administrator bootstrap.
-- Apply only to a clean, independent tenant project after the base schema exists.
-- The central control plane stores its own invitation record; the provisioning
-- worker mirrors only the token hash/email/expiry into this tenant project.
-- No platform-owner identity or central control-plane credential is stored here.

begin;

create table if not exists public.firm_admin_invitations (
  id uuid primary key default gen_random_uuid(),
  central_invitation_id uuid not null unique,
  firm_id uuid not null references public.firm_accounts(id) on delete restrict,
  email text not null check (email=lower(btrim(email))),
  token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  expires_at timestamptz not null,
  consumed_at timestamptz,
  consumed_by uuid references auth.users(id) on delete restrict,
  revoked_at timestamptz,
  created_at timestamptz not null default now(),
  check (expires_at > created_at),
  check ((consumed_at is null) = (consumed_by is null))
);

create unique index if not exists firm_admin_invitation_one_pending_idx
  on public.firm_admin_invitations(firm_id)
  where consumed_at is null and revoked_at is null;

alter table public.firm_admin_invitations enable row level security;
revoke all on table public.firm_admin_invitations from public,anon,authenticated,service_role;
grant select,insert,update on table public.firm_admin_invitations to service_role;

create table if not exists private.firm_first_admin_audit (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null,
  actor_user_id uuid not null,
  actor_email text not null,
  previous_role text,
  new_role text not null check (new_role='admin'),
  invitation_id uuid not null,
  created_at timestamptz not null default now()
);
alter table private.firm_first_admin_audit enable row level security;
revoke all on table private.firm_first_admin_audit from public,anon,authenticated,service_role;
create index if not exists firm_first_admin_audit_firm_time_idx
  on private.firm_first_admin_audit(firm_id,created_at desc);


create or replace function public.install_firm_admin_invitation(
  p_central_invitation_id uuid,p_firm_id uuid,p_email text,p_token_hash text,p_expires_at timestamptz
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if (select auth.role()) is distinct from 'service_role' then raise exception 'Service role required'; end if;
  if p_central_invitation_id is null or p_firm_id is null then raise exception 'Invitation identifiers required'; end if;
  if p_email is null or lower(btrim(p_email))<>p_email then raise exception 'Invitation email must be normalized'; end if;
  if p_token_hash is null or length(p_token_hash)<>64 or p_token_hash ~ '[^0-9a-f]' then raise exception 'Invalid invitation token hash'; end if;

  -- A retry after successful bootstrap must be idempotent, even if the original invite has since expired.
  if exists (
    select 1
    from public.firm_admin_invitations i
    join public.firm_accounts f on f.id=i.firm_id and f.status='active'
    join public.firm_members m on m.user_id=i.consumed_by and m.firm_id=i.firm_id
    join auth.users u on u.id=i.consumed_by and lower(u.email::text)=i.email and u.email_confirmed_at is not null
    where i.central_invitation_id=p_central_invitation_id
      and i.firm_id=p_firm_id
      and i.email=p_email
      and i.token_hash=p_token_hash
      and i.consumed_at is not null
      and i.revoked_at is null
      and m.role='admin'
      and m.active is true
  ) then
    return true;
  end if;

  if p_expires_at is null or p_expires_at<=now() or p_expires_at>now()+interval '7 days' then raise exception 'Invalid invitation expiry'; end if;
  if not exists(select 1 from public.firm_accounts f where f.id=p_firm_id and f.status='provisioning') then
    raise exception 'Tenant firm is not in provisioning state';
  end if;

  update public.firm_admin_invitations
  set revoked_at=clock_timestamp()
  where firm_id=p_firm_id and central_invitation_id<>p_central_invitation_id
    and consumed_at is null and revoked_at is null;
  insert into public.firm_admin_invitations(central_invitation_id,firm_id,email,token_hash,expires_at)
  values(p_central_invitation_id,p_firm_id,p_email,p_token_hash,p_expires_at)
  on conflict(central_invitation_id) do update
    set email=excluded.email,token_hash=excluded.token_hash,expires_at=excluded.expires_at,revoked_at=null
    where public.firm_admin_invitations.consumed_at is null;
  if not exists(select 1 from public.firm_admin_invitations i
    where i.central_invitation_id=p_central_invitation_id and i.firm_id=p_firm_id
      and i.token_hash=p_token_hash and i.consumed_at is null and i.revoked_at is null) then
    raise exception 'Tenant invitation could not be installed';
  end if;
  return true;
end;
$function$;

revoke all on function public.install_firm_admin_invitation(uuid,uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
grant execute on function public.install_firm_admin_invitation(uuid,uuid,text,text,timestamptz) to service_role;

create or replace function public.bootstrap_first_firm_admin(p_invitation_token text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
  v_email text;
  v_email_confirmed_at timestamptz;
  v_inv public.firm_admin_invitations%rowtype;
  v_firm_status text;
  v_existing_role text;
  v_existing_active boolean;
  v_existing_firm_id uuid;
begin
  if v_user_id is null then raise exception 'Sign in before completing administrator setup' using errcode='42501'; end if;
  if p_invitation_token is null or length(p_invitation_token)<32 or length(p_invitation_token)>256 then
    raise exception 'Invitation is invalid or expired';
  end if;

  select u.email::text,u.email_confirmed_at into v_email,v_email_confirmed_at
  from auth.users u where u.id=v_user_id;
  if v_email is null or v_email_confirmed_at is null then
    raise exception 'Verify your email before completing administrator setup';
  end if;

  select * into v_inv
  from public.firm_admin_invitations i
  where i.token_hash=encode(extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256'),'hex')
  for update;
  if not found then raise exception 'Invitation is invalid or expired'; end if;

  if v_inv.consumed_at is not null then
    if v_inv.consumed_by=v_user_id then return true; end if;
    raise exception 'Invitation has already been used';
  end if;
  if v_inv.revoked_at is not null or v_inv.expires_at<=clock_timestamp() then raise exception 'Invitation is invalid or expired'; end if;
  if lower(btrim(v_email))<>v_inv.email then raise exception 'This invitation belongs to a different email address'; end if;

  -- Serialize first-admin bootstrap operations for this firm.
  select f.status into v_firm_status
  from public.firm_accounts f
  where f.id=v_inv.firm_id
  for update;
  if not found then raise exception 'Firm not found'; end if;
  if v_firm_status<>'provisioning' then raise exception 'Firm is not awaiting its first administrator'; end if;

  perform 1 from public.firm_members m
  where m.firm_id=v_inv.firm_id and m.active is true and m.role='admin'
  for update;
  if found then raise exception 'This firm already has an active administrator'; end if;

  select m.role,m.active,m.firm_id into v_existing_role,v_existing_active,v_existing_firm_id
  from public.firm_members m where m.user_id=v_user_id
  for update;
  if found then
    if v_existing_firm_id <> v_inv.firm_id then raise exception 'Account is registered to a different firm'; end if;
    if v_existing_active is true then raise exception 'Account is already active'; end if;
    update public.firm_members
      set role='admin',active=true
      where user_id=v_user_id and firm_id=v_inv.firm_id and active is false;
  else
    insert into public.firm_members(user_id,firm_id,role,active)
    values(v_user_id,v_inv.firm_id,'admin',true);
  end if;

  update public.firm_accounts set status='active' where id=v_inv.firm_id and status='provisioning';
  if not found then raise exception 'Firm activation state changed; retry onboarding'; end if;

  update public.firm_admin_invitations
  set consumed_at=clock_timestamp(),consumed_by=v_user_id
  where id=v_inv.id and consumed_at is null;
  if not found then raise exception 'Invitation was consumed by another request'; end if;

  insert into private.firm_first_admin_audit(
    firm_id,actor_user_id,actor_email,previous_role,new_role,invitation_id
  ) values (
    v_inv.firm_id,v_user_id,lower(btrim(v_email)),v_existing_role,'admin',v_inv.id
  );

  return true;
end;
$function$;



create or replace function public.set_tekgo_reminder_cron_secret(p_secret text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_secret_id uuid;
begin
  if (select auth.role()) is distinct from 'service_role' then raise exception 'Service role required'; end if;
  if p_secret is null or length(p_secret)<32 or length(p_secret)>256 then raise exception 'Invalid reminder HMAC secret'; end if;
  select id into v_secret_id from vault.decrypted_secrets where name='tekgo_reminder_cron_hmac';
  if v_secret_id is null then
    perform vault.create_secret(p_secret,'tekgo_reminder_cron_hmac','TEK.Go calendar reminder HMAC secret');
  else
    perform vault.update_secret(v_secret_id,p_secret,'tekgo_reminder_cron_hmac','TEK.Go calendar reminder HMAC secret');
  end if;
  return true;
end;
$function$;

revoke all on function public.set_tekgo_reminder_cron_secret(text) from public,anon,authenticated,service_role;
grant execute on function public.set_tekgo_reminder_cron_secret(text) to service_role;

create or replace function public.get_first_admin_bootstrap_status(p_central_invitation_id uuid)
returns table (
  bootstrap_complete boolean,
  admin_user_id uuid,
  admin_email text,
  email_confirmed_at timestamptz,
  firm_id uuid,
  bootstrap_completed_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $function$
  select (
      i.consumed_at is not null
      and u.email_confirmed_at is not null
      and exists(
        select 1 from public.firm_members m
        where m.user_id=i.consumed_by and m.firm_id=i.firm_id
          and m.role='admin' and m.active is true
      )
    ),
    i.consumed_by,u.email::text,u.email_confirmed_at,i.firm_id,i.consumed_at
  from public.firm_admin_invitations i
  left join auth.users u on u.id=i.consumed_by
  where i.central_invitation_id=p_central_invitation_id;
$function$;

revoke all on function public.get_first_admin_bootstrap_status(uuid) from public,anon,authenticated,service_role;
grant execute on function public.get_first_admin_bootstrap_status(uuid) to service_role;

revoke all on function public.bootstrap_first_firm_admin(text) from public,anon,service_role;
grant execute on function public.bootstrap_first_firm_admin(text) to authenticated;

commit;
 then raise exception 'Invalid invitation token hash'; end if;

  -- A retry after successful bootstrap must be idempotent, even if the original invite has since expired.
  if exists (
    select 1
    from public.firm_admin_invitations i
    join public.firm_accounts f on f.id=i.firm_id and f.status='active'
    join public.firm_members m on m.user_id=i.consumed_by and m.firm_id=i.firm_id
    join auth.users u on u.id=i.consumed_by and lower(u.email::text)=i.email and u.email_confirmed_at is not null
    where i.central_invitation_id=p_central_invitation_id
      and i.firm_id=p_firm_id
      and i.email=p_email
      and i.token_hash=p_token_hash
      and i.consumed_at is not null
      and i.revoked_at is null
      and m.role='admin'
      and m.active is true
  ) then
    return true;
  end if;

  if p_expires_at is null or p_expires_at<=now() or p_expires_at>now()+interval '7 days' then raise exception 'Invalid invitation expiry'; end if;
  if not exists(select 1 from public.firm_accounts f where f.id=p_firm_id and f.status='provisioning') then
    raise exception 'Tenant firm is not in provisioning state';
  end if;
  update public.firm_admin_invitations
  set revoked_at=clock_timestamp()
  where firm_id=p_firm_id and central_invitation_id<>p_central_invitation_id
    and consumed_at is null and revoked_at is null;
  insert into public.firm_admin_invitations(central_invitation_id,firm_id,email,token_hash,expires_at)
  values(p_central_invitation_id,p_firm_id,p_email,p_token_hash,p_expires_at)
  on conflict(central_invitation_id) do update
    set email=excluded.email,token_hash=excluded.token_hash,expires_at=excluded.expires_at,revoked_at=null
    where public.firm_admin_invitations.consumed_at is null;
  if not exists(select 1 from public.firm_admin_invitations i
    where i.central_invitation_id=p_central_invitation_id and i.firm_id=p_firm_id
      and i.token_hash=p_token_hash and i.consumed_at is null and i.revoked_at is null) then
    raise exception 'Tenant invitation could not be installed';
  end if;
  return true;
end;
$function$;

revoke all on function public.install_firm_admin_invitation(uuid,uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
grant execute on function public.install_firm_admin_invitation(uuid,uuid,text,text,timestamptz) to service_role;

create or replace function public.bootstrap_first_firm_admin(p_invitation_token text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
  v_email text;
  v_email_confirmed_at timestamptz;
  v_inv public.firm_admin_invitations%rowtype;
  v_firm_status text;
  v_existing_role text;
  v_existing_active boolean;
  v_existing_firm_id uuid;
begin
  if v_user_id is null then raise exception 'Sign in before completing administrator setup' using errcode='42501'; end if;
  if p_invitation_token is null or length(p_invitation_token)<32 or length(p_invitation_token)>256 then
    raise exception 'Invitation is invalid or expired';
  end if;

  select u.email::text,u.email_confirmed_at into v_email,v_email_confirmed_at
  from auth.users u where u.id=v_user_id;
  if v_email is null or v_email_confirmed_at is null then
    raise exception 'Verify your email before completing administrator setup';
  end if;

  select * into v_inv
  from public.firm_admin_invitations i
  where i.token_hash=encode(extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256'),'hex')
  for update;
  if not found then raise exception 'Invitation is invalid or expired'; end if;

  if v_inv.consumed_at is not null then
    if v_inv.consumed_by=v_user_id then return true; end if;
    raise exception 'Invitation has already been used';
  end if;
  if v_inv.revoked_at is not null or v_inv.expires_at<=clock_timestamp() then raise exception 'Invitation is invalid or expired'; end if;
  if lower(btrim(v_email))<>v_inv.email then raise exception 'This invitation belongs to a different email address'; end if;

  -- Serialize first-admin bootstrap operations for this firm.
  select f.status into v_firm_status
  from public.firm_accounts f
  where f.id=v_inv.firm_id
  for update;
  if not found then raise exception 'Firm not found'; end if;
  if v_firm_status<>'provisioning' then raise exception 'Firm is not awaiting its first administrator'; end if;

  perform 1 from public.firm_members m
  where m.firm_id=v_inv.firm_id and m.active is true and m.role='admin'
  for update;
  if found then raise exception 'This firm already has an active administrator'; end if;

  select m.role,m.active,m.firm_id into v_existing_role,v_existing_active,v_existing_firm_id
  from public.firm_members m where m.user_id=v_user_id
  for update;
  if found then
    if v_existing_firm_id <> v_inv.firm_id then raise exception 'Account is registered to a different firm'; end if;
    if v_existing_active is true then raise exception 'Account is already active'; end if;
    update public.firm_members
      set role='admin',active=true
      where user_id=v_user_id and firm_id=v_inv.firm_id and active is false;
  else
    insert into public.firm_members(user_id,firm_id,role,active)
    values(v_user_id,v_inv.firm_id,'admin',true);
  end if;

  update public.firm_accounts set status='active' where id=v_inv.firm_id and status='provisioning';
  if not found then raise exception 'Firm activation state changed; retry onboarding'; end if;

  update public.firm_admin_invitations
  set consumed_at=clock_timestamp(),consumed_by=v_user_id
  where id=v_inv.id and consumed_at is null;
  if not found then raise exception 'Invitation was consumed by another request'; end if;

  insert into private.firm_first_admin_audit(
    firm_id,actor_user_id,actor_email,previous_role,new_role,invitation_id
  ) values (
    v_inv.firm_id,v_user_id,lower(btrim(v_email)),v_existing_role,'admin',v_inv.id
  );

  return true;
end;
$function$;



create or replace function public.set_tekgo_reminder_cron_secret(p_secret text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_secret_id uuid;
begin
  if (select auth.role()) is distinct from 'service_role' then raise exception 'Service role required'; end if;
  if p_secret is null or length(p_secret)<32 or length(p_secret)>256 then raise exception 'Invalid reminder HMAC secret'; end if;
  select id into v_secret_id from vault.decrypted_secrets where name='tekgo_reminder_cron_hmac';
  if v_secret_id is null then
    perform vault.create_secret(p_secret,'tekgo_reminder_cron_hmac','TEK.Go calendar reminder HMAC secret');
  else
    perform vault.update_secret(v_secret_id,p_secret,'tekgo_reminder_cron_hmac','TEK.Go calendar reminder HMAC secret');
  end if;
  return true;
end;
$function$;

revoke all on function public.set_tekgo_reminder_cron_secret(text) from public,anon,authenticated,service_role;
grant execute on function public.set_tekgo_reminder_cron_secret(text) to service_role;

create or replace function public.get_first_admin_bootstrap_status(p_central_invitation_id uuid)
returns table (
  bootstrap_complete boolean,
  admin_user_id uuid,
  admin_email text,
  email_confirmed_at timestamptz,
  firm_id uuid
)
language sql
stable
security definer
set search_path = ''
as $function$
  select (
      i.consumed_at is not null
      and u.email_confirmed_at is not null
      and exists(
        select 1 from public.firm_members m
        where m.user_id=i.consumed_by and m.firm_id=i.firm_id
          and m.role='admin' and m.active is true
      )
    ),
    i.consumed_by,u.email::text,u.email_confirmed_at,i.firm_id
  from public.firm_admin_invitations i
  left join auth.users u on u.id=i.consumed_by
  where i.central_invitation_id=p_central_invitation_id;
$function$;

revoke all on function public.get_first_admin_bootstrap_status(uuid) from public,anon,authenticated,service_role;
grant execute on function public.get_first_admin_bootstrap_status(uuid) to service_role;

revoke all on function public.bootstrap_first_firm_admin(text) from public,anon,service_role;
grant execute on function public.bootstrap_first_firm_admin(text) to authenticated;

commit;
