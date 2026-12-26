-- TEK.Go: first firm administrator bootstrap.
-- Artifact only. Do NOT execute against Supabase without separate migration approval.
-- Target branch: feat/owner-dashboard-navigation
-- Project: uqmvyivngvmmdafwiyuy
--
-- The audit table is intentionally private and has no client grants.
-- Both RPCs are SECURITY DEFINER only to read Auth/private data and perform the
-- atomic operation; caller authorization is checked inside each function.

begin;

create table if not exists private.owner_first_admin_audit (
  id uuid primary key default gen_random_uuid(),
  actor_user_id uuid not null,
  actor_email text,
  firm_id uuid not null,
  firm_name text not null,
  candidate_user_id uuid not null,
  candidate_email text,
  previous_role text not null,
  new_role text not null check (new_role = 'admin'),
  created_at timestamptz not null default now()
);

alter table private.owner_first_admin_audit enable row level security;

-- No API role, including service_role, receives direct access to the audit log.
revoke all on table private.owner_first_admin_audit
  from public, anon, authenticated, service_role;

create index if not exists owner_first_admin_audit_firm_created_idx
  on private.owner_first_admin_audit (firm_id, created_at desc);

create or replace function public.owner_list_pending_registrations()
returns table (
  firm_id uuid,
  firm_name text,
  firm_status text,
  user_id uuid,
  email text,
  full_name text,
  role text,
  active boolean,
  email_confirmed_at timestamptz,
  has_active_admin boolean,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null or not private.is_platform_owner() then
    raise exception 'Platform owner access required'
      using errcode = '42501';
  end if;

  return query
    select
      f.id,
      f.name,
      f.status,
      m.user_id,
      u.email::text,
      nullif(u.raw_user_meta_data ->> 'full_name', ''),
      m.role,
      m.active,
      u.email_confirmed_at,
      exists (
        select 1
        from public.firm_members active_admin
        where active_admin.firm_id = f.id
          and active_admin.active is true
          and active_admin.role = 'admin'
      ),
      m.created_at
    from public.firm_members m
    join public.firm_accounts f on f.id = m.firm_id
    join auth.users u on u.id = m.user_id
    where m.active is false
    order by f.name, u.email, m.created_at;
end;
$function$;

create or replace function public.owner_appoint_first_firm_admin(
  p_firm_id uuid,
  p_user_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor_id uuid := auth.uid();
  v_actor_email text;
  v_firm_name text;
  v_firm_status text;
  v_candidate_firm_id uuid;
  v_candidate_role text;
  v_candidate_active boolean;
  v_candidate_email text;
  v_email_confirmed_at timestamptz;
  v_previous_role text;
begin
  if v_actor_id is null or not private.is_platform_owner() then
    raise exception 'Platform owner access required'
      using errcode = '42501';
  end if;

  if p_firm_id is null or p_user_id is null then
    raise exception 'Firm and candidate are required'
      using errcode = '22004';
  end if;

  -- Serialize all first-admin appointments for this firm.
  select f.name, f.status
    into v_firm_name, v_firm_status
  from public.firm_accounts f
  where f.id = p_firm_id
  for update;

  if not found then
    raise exception 'Firm not found';
  end if;
  if v_firm_status <> 'active' then
    raise exception 'Firm must be active before appointing its first administrator';
  end if;

  -- Lock the candidate membership after locking the firm row.
  select m.firm_id, m.role, m.active, u.email::text, u.email_confirmed_at
    into v_candidate_firm_id, v_candidate_role, v_candidate_active,
         v_candidate_email, v_email_confirmed_at
  from public.firm_members m
  join auth.users u on u.id = m.user_id
  where m.user_id = p_user_id
  for update of m;

  if not found then
    raise exception 'Candidate membership not found';
  end if;
  if v_candidate_firm_id <> p_firm_id then
    raise exception 'Candidate does not belong to the selected firm';
  end if;
  if v_email_confirmed_at is null then
    raise exception 'Candidate must verify their email before appointment';
  end if;
  if v_candidate_active is true then
    raise exception 'Candidate is already active';
  end if;

  -- Lock any existing active administrator row and reject if one exists.
  perform 1
  from public.firm_members existing_admin
  where existing_admin.firm_id = p_firm_id
    and existing_admin.active is true
    and existing_admin.role = 'admin'
  for update;

  if found then
    raise exception 'This firm already has an active administrator';
  end if;

  update public.firm_members
  set role = 'admin',
      active = true
  where user_id = p_user_id
    and firm_id = p_firm_id
    and active is false
  returning role into v_previous_role;

  if not found then
    raise exception 'Candidate membership changed; refresh and try again';
  end if;

  select u.email::text
    into v_actor_email
  from auth.users u
  where u.id = v_actor_id;

  -- This insert is in the same transaction as activation. Any audit error
  -- aborts the function call and rolls the membership update back.
  insert into private.owner_first_admin_audit (
    actor_user_id,
    actor_email,
    firm_id,
    firm_name,
    candidate_user_id,
    candidate_email,
    previous_role,
    new_role
  ) values (
    v_actor_id,
    v_actor_email,
    p_firm_id,
    v_firm_name,
    p_user_id,
    v_candidate_email,
    coalesce(v_candidate_role, 'unknown'),
    'admin'
  );

  return true;
end;
$function$;

-- Public-schema RPCs are executable only by authenticated clients. Explicitly
-- revoke inherited/default execution from PUBLIC, anon and service_role; then
-- grant authenticated. Both functions retain their internal platform-owner
-- authorization checks. No firm_members or activity_logs grants are changed.
revoke all on function public.owner_list_pending_registrations()
  from public, anon, service_role;
revoke all on function public.owner_appoint_first_firm_admin(uuid, uuid)
  from public, anon, service_role;

grant execute on function public.owner_list_pending_registrations()
  to authenticated;
grant execute on function public.owner_appoint_first_firm_admin(uuid, uuid)
  to authenticated;

commit;
