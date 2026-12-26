-- TEK.Go central control-plane foundation.
-- This migration belongs ONLY in a new, dedicated control-plane Supabase project.
-- Never apply it to the existing shared test/pitch project uqmvyivngvmmdafwiyuy.
-- No tenant data, project service-role keys, database passwords or OAuth secrets are stored here.

begin;

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create schema if not exists control;
revoke all on schema control from public, anon, authenticated;
grant usage on schema control to service_role;

create table control.platform_owners (
  user_id uuid primary key references auth.users(id) on delete restrict,
  created_at timestamptz not null default now()
);

create table control.platform_firms (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 2 and 120),
  slug text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  admin_email text not null check (admin_email = lower(btrim(admin_email))),
  status text not null default 'provisioning'
    check (status in ('provisioning','active','suspended','failed')),
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table control.tenant_projects (
  firm_id uuid primary key references control.platform_firms(id) on delete restrict,
  project_ref text not null unique,
  project_url text not null,
  publishable_key text not null,
  region text not null,
  template_version text not null,
  project_status text not null default 'creating'
    check (project_status in ('creating','ready','error','suspended')),
  secret_bundle_ref text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (project_url ~ '^https://[^/?#]+$'),
  check (length(publishable_key) > 10),
  check (length(secret_bundle_ref) > 0)
);

create table control.tenant_origins (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references control.platform_firms(id) on delete restrict,
  origin_id text not null check (origin_id ~ '^[a-z0-9][a-z0-9._-]{2,63}$'),
  canonical_origin text not null unique,
  status text not null default 'pending'
    check (status in ('pending','verified','disabled')),
  verification_method text,
  verification_token_hash text,
  verification_token text,
  verified_at timestamptz,
  created_at timestamptz not null default now(),
  check (canonical_origin ~ '^https://[^/?#@]+
  unique (firm_id, origin_id)
);

create table control.tenant_licenses (
  firm_id uuid primary key references control.platform_firms(id) on delete restrict,
  plan_code text not null,
  status text not null default 'pending'
    check (status in ('pending','trial','active','past_due','cancelled','suspended')),
  starts_at timestamptz,
  ends_at timestamptz,
  updated_at timestamptz not null default now()
);

create table control.release_versions (
  template_version text primary key,
  manifest_sha256 text not null check (manifest_sha256 ~ '^[0-9a-f]{64}$'),
  release_state text not null default 'draft'
    check (release_state in ('draft','testing','approved','retired')),
  minimum_platform_version text not null,
  bundle_key text,
  bundle_sha256 text,
  published_at timestamptz,
  created_at timestamptz not null default now()
);

create table control.release_validation_runs (
  id uuid primary key default gen_random_uuid(),
  template_version text not null references control.release_versions(template_version) on delete restrict,
  manifest_sha256 text not null check (manifest_sha256 ~ '^[0-9a-f]{64}$'),
  test_suite text not null check (test_suite in ('deno_unit','tenant_app_syntax','schema_sql','tenant_bootstrap','oauth_state','clean_supabase','auth_config','storage','edge_functions','backup_restore')),
  result text not null check (result in ('passed','failed')),
  report_sha256 text not null check (report_sha256 ~ '^[0-9a-f]{64}$'),
  recorded_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
create index release_validation_version_suite_idx
  on control.release_validation_runs(template_version,manifest_sha256,test_suite,created_at desc);

create table control.provisioning_jobs (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null unique references control.platform_firms(id) on delete restrict,
  idempotency_key uuid not null unique,
  request_fingerprint text not null,
  cost_quote_amount numeric(12,2),
  cost_quote_currency text,
  cost_quote_recurrence text,
  cost_quote_reference text,
  cost_quoted_at timestamptz,
  cost_quote_expires_at timestamptz,
  cost_approved_at timestamptz,
  cost_approved_by uuid references auth.users(id) on delete restrict,
  requested_by uuid not null references auth.users(id) on delete restrict,
  requested_template_version text not null references control.release_versions(template_version),
  requested_region text not null,
  state text not null default 'REQUESTED'
    check (state in ('REQUESTED','CLAIMED','PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING','AWAITING_ADMIN','ACTIVE','RETRYABLE_FAILED','MANUAL_REVIEW','SUSPENDED')),
  current_step text not null default 'VALIDATE',
  attempt_count integer not null default 0 check (attempt_count >= 0),
  worker_id text,
  lease_token uuid,
  lease_expires_at timestamptz,
  safe_error_code text,
  resource_ref text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((worker_id is null) = (lease_token is null)),
  check ((lease_token is null) = (lease_expires_at is null)),
  check ((cost_quote_amount is null and cost_quote_currency is null and cost_quote_recurrence is null and cost_quoted_at is null and cost_quote_expires_at is null) or
         (cost_quote_amount >= 0 and cost_quote_currency ~ '^[A-Z]{3}$' and cost_quote_recurrence in ('hourly','monthly') and cost_quoted_at is not null and cost_quote_expires_at > cost_quoted_at)),
  check ((cost_approved_at is null) = (cost_approved_by is null))
);

create index provisioning_jobs_claim_idx
  on control.provisioning_jobs (state, created_at)
  where state in ('REQUESTED','RETRYABLE_FAILED');

create table control.provisioning_events (
  id bigint generated always as identity primary key,
  job_id uuid not null references control.provisioning_jobs(id) on delete restrict,
  actor_kind text not null check (actor_kind in ('owner','worker','system')),
  actor_id text,
  from_state text,
  to_state text,
  step text not null,
  outcome text not null check (outcome in ('started','completed','failed','retry','manual_review')),
  safe_error_code text,
  resource_ref text,
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata)='object'),
  created_at timestamptz not null default now()
);
create index provisioning_events_job_time_idx
  on control.provisioning_events (job_id, created_at desc);

create table control.tenant_admin_invitations (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references control.platform_firms(id) on delete restrict,
  email text not null check (email = lower(btrim(email))),
  token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  expires_at timestamptz not null,
  consumed_at timestamptz,
  admin_user_id uuid,
  admin_email_confirmed_at timestamptz,
  bootstrap_completed_at timestamptz,
  revoked_at timestamptz,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  check (expires_at > created_at)
);
create unique index tenant_admin_invitation_one_pending_idx
  on control.tenant_admin_invitations (firm_id)
  where consumed_at is null and revoked_at is null;

create table control.platform_audit_events (
  id bigint generated always as identity primary key,
  actor_user_id uuid references auth.users(id) on delete set null,
  firm_id uuid references control.platform_firms(id) on delete set null,
  action text not null check (char_length(action) between 1 and 100),
  outcome text not null check (outcome in ('success','denied','failed')),
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata)='object'),
  created_at timestamptz not null default now()
);
create index platform_audit_firm_time_idx
  on control.platform_audit_events (firm_id, created_at desc);

-- Control-plane tables are never directly exposed to browser roles.
do $$
declare t record;
begin
  for t in select tablename from pg_tables where schemaname='control' loop
    execute format('alter table control.%I enable row level security', t.tablename);
    execute format('revoke all on table control.%I from public, anon, authenticated', t.tablename);
    execute format('grant all on table control.%I to service_role', t.tablename);
  end loop;
end
$$;

create or replace function control.is_platform_owner()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1 from control.platform_owners po
    where po.user_id = (select auth.uid())
      and coalesce((select auth.jwt()->>'aal'),'aal1') = 'aal2'
  );
$function$;
revoke all on function control.is_platform_owner() from public, anon, authenticated, service_role;
grant execute on function control.is_platform_owner() to postgres, service_role;

create or replace function public.owner_create_firm_request(
  p_name text,
  p_slug text,
  p_admin_email text,
  p_region text,
  p_template_version text,
  p_canonical_origin text,
  p_idempotency_key uuid
)
returns table (firm_id uuid, job_id uuid, canonical_origin text, verification_token text)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_name text := btrim(coalesce(p_name,''));
  v_slug text := lower(btrim(coalesce(p_slug,'')));
  v_email text := lower(btrim(coalesce(p_admin_email,'')));
  v_fingerprint text;
  v_origin text := lower(btrim(coalesce(p_canonical_origin,'')));
  v_origin_token text;
  v_existing control.provisioning_jobs%rowtype;
  v_firm_id uuid;
  v_job_id uuid;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if char_length(v_name) < 2 or char_length(v_name) > 120 then raise exception 'Invalid firm name'; end if;
  if v_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$' then raise exception 'Invalid firm slug'; end if;
  if v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then raise exception 'Invalid administrator email'; end if;
  if p_region is null or btrim(p_region)='' then raise exception 'A project region is required'; end if;
  if v_origin !~ '^https://[^/?#@]+$' then raise exception 'Canonical origin must be an HTTPS origin without path, query, fragment or credentials'; end if;
  if p_idempotency_key is null then raise exception 'An idempotency key is required'; end if;
  if not exists (select 1 from control.release_versions rv where rv.template_version=p_template_version and rv.release_state='approved') then
    raise exception 'The requested template release is not approved';
  end if;
  v_fingerprint := pg_catalog.md5(concat_ws('|',v_name,v_slug,v_email,p_region,p_template_version,v_origin));
  select * into v_existing from control.provisioning_jobs j where j.idempotency_key=p_idempotency_key;
  if found then
    if v_existing.request_fingerprint <> v_fingerprint then raise exception 'Idempotency key was already used for a different request'; end if;
    return query
      select v_existing.firm_id,v_existing.id,o.canonical_origin,o.verification_token
      from control.tenant_origins o where o.firm_id=v_existing.firm_id and o.origin_id='tekgo-primary';
    return;
  end if;
  v_firm_id := gen_random_uuid();
  insert into control.platform_firms(id,name,slug,admin_email,status,created_by)
  values(v_firm_id,v_name,v_slug,v_email,'provisioning',(select auth.uid()));
  insert into control.tenant_licenses(firm_id,plan_code,status)
  values(v_firm_id,'pending','pending');
  v_origin_token := gen_random_uuid()::text;
  insert into control.tenant_origins(firm_id,origin_id,canonical_origin,status,verification_method,verification_token_hash,verification_token)
  values(v_firm_id,'tekgo-primary',v_origin,'pending','dns_txt',
    encode(extensions.digest(convert_to(v_origin_token,'UTF8'),'sha256'),'hex'),v_origin_token);
  insert into control.provisioning_jobs(firm_id,idempotency_key,request_fingerprint,requested_by,requested_template_version,requested_region)
  values(v_firm_id,p_idempotency_key,v_fingerprint,(select auth.uid()),p_template_version,btrim(p_region))
  returning id into v_job_id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,to_state,step,outcome,metadata)
  values(v_job_id,'owner',(select auth.uid())::text,'REQUESTED','VALIDATE','completed',
    jsonb_build_object('firm_slug',v_slug,'template_version',p_template_version,'region',p_region));
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),v_firm_id,'firm.provisioning.requested','success',jsonb_build_object('job_id',v_job_id,'slug',v_slug));
  return query select v_firm_id,v_job_id,v_origin,v_origin_token;
end;
$function$;

create or replace function public.owner_list_platform_firms()
returns table (
  firm_id uuid,
  job_id uuid,
  name text,
  slug text,
  admin_email text,
  canonical_origin text,
  origin_status text,
  firm_status text,
  project_ref text,
  project_status text,
  template_version text,
  license_status text,
  provisioning_state text,
  current_step text,
  attempt_count integer,
  cost_quote_amount numeric(12,2),
  cost_quote_currency text,
  cost_quote_recurrence text,
  cost_quote_reference text,
  cost_quote_expires_at timestamptz,
  cost_approved_at timestamptz,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  return query
  select f.id,pj.id,f.name,f.slug,f.admin_email,o.canonical_origin,o.status,f.status,tp.project_ref,tp.project_status,tp.template_version,
         coalesce(l.status,'pending'),pj.state,pj.current_step,pj.attempt_count,pj.cost_quote_amount,pj.cost_quote_currency,pj.cost_quote_recurrence,pj.cost_quote_reference,pj.cost_quote_expires_at,pj.cost_approved_at,f.created_at
  from control.platform_firms f
  left join control.tenant_projects tp on tp.firm_id=f.id
  left join control.tenant_origins o on o.firm_id=f.id and o.origin_id='tekgo-primary'
  left join control.tenant_licenses l on l.firm_id=f.id
  left join control.provisioning_jobs pj on pj.firm_id=f.id
  order by f.created_at desc;
end;
$function$;



create or replace function public.owner_register_template_release(
  p_template_version text,p_manifest_sha256 text,p_minimum_platform_version text,p_bundle_key text,p_bundle_sha256 text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_template_version !~ '^\\d+\\.\\d+\\.\\d+
returns table (
  template_version text,
  manifest_sha256 text,
  minimum_platform_version text,
  published_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  return query
  select rv.template_version,rv.manifest_sha256,rv.minimum_platform_version,rv.published_at
  from control.release_versions rv
  where rv.release_state='approved'
  order by rv.published_at desc nulls last,rv.template_version desc;
end;
$function$;

create or replace function public.owner_set_platform_firm_status(p_firm_id uuid,p_status text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_old text;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('active','suspended') then raise exception 'Invalid firm status'; end if;
  select status into v_old from control.platform_firms where id=p_firm_id for update;
  if not found then raise exception 'Firm not found'; end if;
  if p_status='active' then
    if not exists (
      select 1 from control.tenant_projects tp
      join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
      join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
      join control.tenant_admin_invitations i on i.firm_id=tp.firm_id and i.bootstrap_completed_at is not null and i.consumed_at is not null and i.admin_user_id is not null and i.admin_email_confirmed_at is not null
      where tp.firm_id=p_firm_id and tp.project_status in ('ready','suspended')
    ) then raise exception 'Firm is not eligible for activation'; end if;
  end if;
  update control.platform_firms set status=p_status,updated_at=now() where id=p_firm_id;
  update control.tenant_projects
    set project_status=case when p_status='suspended' then 'suspended' when project_status='suspended' then 'ready' else project_status end,
        updated_at=now()
    where firm_id=p_firm_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'firm.status.changed','success',jsonb_build_object('from',v_old,'to',p_status));
  return true;
end;
$function$;

create or replace function public.tenant_route_lookup(p_canonical_origin text,p_invitation_token text default null)
returns table (
  project_url text,
  publishable_key text,
  canonical_origin text,
  origin_id text,
  template_version text,
  bootstrap_required boolean
)
language sql
stable
security definer
set search_path = ''
as $function$
  select tp.project_url,tp.publishable_key,o.canonical_origin,o.origin_id,tp.template_version,(f.status='provisioning')
  from control.platform_firms f
  join control.tenant_projects tp on tp.firm_id=f.id and tp.project_status='ready'
  join control.tenant_origins o on o.firm_id=f.id and o.status='verified'
  join control.tenant_licenses l on l.firm_id=f.id and l.status in ('trial','active')
  where o.canonical_origin=p_canonical_origin
    and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    and (
      f.status='active'
      or (f.status='provisioning' and p_invitation_token is not null
        and length(p_invitation_token) between 32 and 256
        and exists (
          select 1 from control.tenant_admin_invitations i
          where i.firm_id=f.id
            and i.token_hash=encode(extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256'),'hex')
            and i.expires_at>clock_timestamp() and i.consumed_at is null and i.revoked_at is null
        )
      )
    )
  order by o.verified_at desc
  limit 1;
$function$;


create or replace function public.owner_set_provisioning_cost_quote(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text,p_reference text,p_expires_at timestamptz
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_amount is null or p_amount<0 then raise exception 'Invalid infrastructure cost quote'; end if;
  if p_currency !~ '^[A-Z]{3}$' then raise exception 'Currency must be a three-letter uppercase code'; end if;
  if p_recurrence is null or p_recurrence not in ('hourly','monthly') then raise exception 'Cost recurrence must be hourly or monthly'; end if;
  if p_reference is null or char_length(btrim(p_reference))<3 or char_length(btrim(p_reference))>160 then raise exception 'Quote reference is required'; end if;
  if p_expires_at<=now() or p_expires_at>now()+interval '48 hours' then raise exception 'Quote expiry must be within 48 hours'; end if;
  update control.provisioning_jobs
  set cost_quote_amount=p_amount,cost_quote_currency=p_currency,cost_quote_recurrence=p_recurrence,cost_quote_reference=btrim(p_reference),
      cost_quoted_at=now(),cost_quote_expires_at=p_expires_at,
      cost_approved_at=case when p_amount=0 then now() else null end,
      cost_approved_by=case when p_amount=0 then (select auth.uid()) else null end,
      updated_at=now()
  where id=p_job_id and state in ('REQUESTED','RETRYABLE_FAILED') and resource_ref is null;
  if not found then raise exception 'Provisioning job cannot accept a cost quote in its current state'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  select (select auth.uid()),j.firm_id,'provisioning.cost_quoted','success',
    jsonb_build_object('job_id',j.id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',btrim(p_reference),'auto_approved',p_amount=0)
  from control.provisioning_jobs j where j.id=p_job_id;
  return true;
end;
$function$;

create or replace function public.owner_approve_provisioning_cost(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  select * into v_job from control.provisioning_jobs where id=p_job_id for update;
  if not found then raise exception 'Provisioning job not found'; end if;
  if v_job.cost_quoted_at is null or v_job.cost_quote_expires_at<=now() then raise exception 'Infrastructure cost quote is missing or expired'; end if;
  if p_amount is null or p_currency is null or p_recurrence is null or v_job.cost_quote_amount<>p_amount or v_job.cost_quote_currency<>p_currency or v_job.cost_quote_recurrence<>p_recurrence then raise exception 'Approval does not match the current cost quote'; end if;
  if v_job.state not in ('REQUESTED','RETRYABLE_FAILED') or v_job.resource_ref is not null then raise exception 'Provisioning has already started'; end if;
  if v_job.cost_quote_amount=0 then return true; end if;
  update control.provisioning_jobs set cost_approved_at=now(),cost_approved_by=(select auth.uid()),updated_at=now() where id=p_job_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),v_job.firm_id,'provisioning.cost_approved','success',
    jsonb_build_object('job_id',p_job_id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',v_job.cost_quote_reference));
  return true;
end;
$function$;

create or replace function public.claim_provisioning_job(p_worker_id text,p_lease_seconds integer default 180)
returns table (
  job_id uuid,firm_id uuid,admin_email text,project_region text,template_version text,
  lease_token uuid,attempt_count integer
)
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype; v_token uuid;
begin
  if p_worker_id is null or btrim(p_worker_id)='' then raise exception 'Worker ID required'; end if;
  if p_lease_seconds < 30 or p_lease_seconds > 900 then raise exception 'Lease duration out of range'; end if;
  select * into v_job
  from control.provisioning_jobs j
  where j.state in ('REQUESTED','RETRYABLE_FAILED','CLAIMED','PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING')
    and j.cost_quoted_at is not null
    and j.cost_quote_expires_at > clock_timestamp()
    and (j.cost_quote_amount=0 or (j.cost_approved_at is not null and j.cost_approved_by is not null))
    and exists (select 1 from control.tenant_licenses l where l.firm_id=j.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=clock_timestamp()) and (l.ends_at is null or l.ends_at>clock_timestamp()))
    and (j.lease_expires_at is null or j.lease_expires_at < clock_timestamp())
  order by j.created_at
  for update skip locked
  limit 1;
  if not found then return; end if;
  v_token := gen_random_uuid();
  update control.provisioning_jobs
  set state='CLAIMED',worker_id=p_worker_id,lease_token=v_token,
      lease_expires_at=clock_timestamp()+make_interval(secs=>p_lease_seconds),
      attempt_count=attempt_count+1,updated_at=clock_timestamp()
  where id=v_job.id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome)
  values(v_job.id,'worker',p_worker_id,v_job.state,'CLAIMED',v_job.current_step,'started');
  return query
  select v_job.id,v_job.firm_id,f.admin_email,v_job.requested_region,
         v_job.requested_template_version,v_token,v_job.attempt_count+1
  from control.platform_firms f where f.id=v_job.firm_id;
end;
$function$;

create or replace function public.record_provisioning_step(
  p_job_id uuid,
  p_worker_id text,
  p_lease_token uuid,
  p_expected_state text,
  p_new_state text,
  p_step text,
  p_safe_error_code text default null,
  p_resource_ref text default null,
  p_metadata jsonb default '{}'::jsonb
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_firm_id uuid; v_changed integer; v_outcome text;
begin
  if p_new_state not in ('PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING','AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then
    raise exception 'Invalid provisioning state transition';
  end if;
  if jsonb_typeof(coalesce(p_metadata,'{}'::jsonb)) <> 'object' then raise exception 'Metadata must be an object'; end if;
  if p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then
    null;
  elsif not (
    (p_expected_state='CLAIMED' and p_new_state='PROJECT_CREATING') or
    (p_expected_state='PROJECT_CREATING' and p_new_state='PROJECT_READY') or
    (p_expected_state='PROJECT_READY' and p_new_state='TEMPLATE_INSTALLING') or
    (p_expected_state='TEMPLATE_INSTALLING' and p_new_state='CONFIGURING') or
    (p_expected_state='CONFIGURING' and p_new_state='VERIFYING') or
    (p_expected_state='VERIFYING' and p_new_state='AWAITING_ADMIN')
  ) then
    raise exception 'Invalid provisioning state transition';
  end if;

  if exists (select 1 from jsonb_object_keys(coalesce(p_metadata,'{}'::jsonb)) as key_row(key_name) where lower(key_name) ~ '(secret|password|token|credential|api_key|service_role)') then raise exception 'Sensitive values are not permitted in provisioning metadata'; end if;
  if p_safe_error_code is not null and p_safe_error_code !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid safe error code'; end if;
  if p_step is null or p_step !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid provisioning step'; end if;
  if p_new_state='AWAITING_ADMIN' and not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=(select j.firm_id from control.provisioning_jobs j where j.id=p_job_id)
      and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.provisioning_jobs
  set state=p_new_state,current_step=p_step,safe_error_code=p_safe_error_code,
      resource_ref=p_resource_ref,updated_at=clock_timestamp(),
      worker_id=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else worker_id end,
      lease_token=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_token end,
      lease_expires_at=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_expires_at end
  where id=p_job_id and worker_id=p_worker_id and lease_token=p_lease_token
    and lease_expires_at > clock_timestamp() and state=p_expected_state
  returning firm_id into v_firm_id;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then return false; end if;
  v_outcome := case when p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then 'failed' else 'completed' end;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,safe_error_code,resource_ref,metadata)
  values(p_job_id,'worker',p_worker_id,p_expected_state,p_new_state,p_step,v_outcome,p_safe_error_code,p_resource_ref,coalesce(p_metadata,'{}'::jsonb));
  if p_new_state='MANUAL_REVIEW' then
    update control.platform_firms set status='failed',updated_at=now() where id=v_firm_id;
  end if;
  return true;
end;
$function$;

create or replace function public.owner_set_tenant_license(
  p_firm_id uuid,p_plan_code text,p_status text,p_ends_at timestamptz default null
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('pending','trial','active','past_due','cancelled','suspended') then raise exception 'Invalid license status'; end if;
  if p_plan_code is null or btrim(p_plan_code)='' then raise exception 'Plan code required'; end if;
  update control.tenant_licenses set plan_code=btrim(p_plan_code),status=p_status,ends_at=p_ends_at,updated_at=now() where firm_id=p_firm_id;
  if not found then raise exception 'Firm license not found'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'license.updated','success',jsonb_build_object('plan',p_plan_code,'status',p_status,'ends_at',p_ends_at));
  return true;
end;
$function$;


create or replace function public.mark_tenant_origin_verified(
  p_firm_id uuid,p_origin_id text,p_verification_token text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if p_verification_token is null or length(p_verification_token)<32 or length(p_verification_token)>256 then return false; end if;
  update control.tenant_origins
  set status='verified',verified_at=clock_timestamp(),verification_token=null,verification_token_hash=null
  where firm_id=p_firm_id and origin_id=p_origin_id and status='pending'
    and verification_token_hash=encode(extensions.digest(convert_to(p_verification_token,'UTF8'),'sha256'),'hex');
  if found then
    insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
    values(null,p_firm_id,'tenant.origin_verified','success',
      jsonb_build_object('origin_id',p_origin_id,'canonical_origin',
        (select canonical_origin from control.tenant_origins where firm_id=p_firm_id and origin_id=p_origin_id)));
    return true;
  end if;
  return exists(select 1 from control.tenant_origins
    where firm_id=p_firm_id and origin_id=p_origin_id and status='verified' and verified_at is not null);
end;
$function$;

create or replace function public.create_tenant_admin_invitation(
  p_firm_id uuid,p_email text,p_token_hash text,p_expires_at timestamptz
)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare v_created_by uuid; v_invitation_id uuid;
begin
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then raise exception 'Invalid invitation token hash'; end if;
  if p_expires_at <= now() or p_expires_at > now()+interval '7 days' then raise exception 'Invitation expiry is outside the allowed window'; end if;
  select j.requested_by into v_created_by from control.provisioning_jobs j where j.firm_id=p_firm_id and j.state='AWAITING_ADMIN';
  if v_created_by is null then raise exception 'Firm is not awaiting its first administrator'; end if;
  if lower(btrim(p_email)) <> (select f.admin_email from control.platform_firms f where f.id=p_firm_id) then raise exception 'Invitation email does not match the designated administrator'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=p_firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.tenant_admin_invitations set revoked_at=now()
  where firm_id=p_firm_id and consumed_at is null and revoked_at is null and expires_at<=now();
  insert into control.tenant_admin_invitations(firm_id,email,token_hash,expires_at,created_by)
  values(p_firm_id,lower(btrim(p_email)),p_token_hash,p_expires_at,v_created_by)
  returning id into v_invitation_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values(v_created_by,p_firm_id,'tenant.admin_invited','success',jsonb_build_object('invitation_id',v_invitation_id,'email',lower(btrim(p_email))));
  return v_invitation_id;
end;
$function$;

create or replace function public.confirm_tenant_admin_bootstrap(
  p_invitation_id uuid,p_token_hash text,p_admin_user_id uuid,p_confirmed_email text,p_email_confirmed_at timestamptz
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare v_inv control.tenant_admin_invitations%rowtype; v_job_id uuid;
begin
  select * into v_inv from control.tenant_admin_invitations where id=p_invitation_id for update;
  if not found then raise exception 'Invitation not found'; end if;
  if v_inv.consumed_at is not null then return coalesce(v_inv.admin_user_id=p_admin_user_id and v_inv.bootstrap_completed_at is not null,false); end if;
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' or v_inv.revoked_at is not null or v_inv.expires_at<=now() or v_inv.token_hash<>p_token_hash then raise exception 'Invitation is invalid or expired'; end if;
  if p_admin_user_id is null or p_email_confirmed_at is null then raise exception 'Verified tenant administrator is required'; end if;
  if lower(btrim(coalesce(p_confirmed_email,''))) <> v_inv.email then raise exception 'Verified Auth email does not match the invitation'; end if;
  if p_email_confirmed_at > now() or p_email_confirmed_at < v_inv.created_at then raise exception 'Invalid email verification timestamp'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    where tp.firm_id=v_inv.firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant project or origin is not ready'; end if;
  select id into v_job_id from control.provisioning_jobs where firm_id=v_inv.firm_id and state='AWAITING_ADMIN' for update;
  if v_job_id is null then raise exception 'Tenant is not awaiting first-admin bootstrap'; end if;
  update control.tenant_admin_invitations set consumed_at=now(),admin_user_id=p_admin_user_id,admin_email_confirmed_at=p_email_confirmed_at,bootstrap_completed_at=now() where id=p_invitation_id;
  update control.provisioning_jobs set state='ACTIVE',current_step='FIRST_ADMIN_BOOTSTRAPPED',updated_at=now() where id=v_job_id;
  update control.platform_firms set status='active',updated_at=now() where id=v_inv.firm_id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,metadata)
  values(v_job_id,'system','tenant-bootstrap','AWAITING_ADMIN','ACTIVE','FIRST_ADMIN_BOOTSTRAPPED','completed',jsonb_build_object('invitation_id',p_invitation_id,'tenant_admin_user_id',p_admin_user_id));
  insert into control.platform_audit_events(firm_id,action,outcome,metadata)
  values(v_inv.firm_id,'tenant.first_admin_bootstrapped','success',jsonb_build_object('invitation_id',p_invitation_id));
  return true;
end;
$function$;

-- The central control-plane worker is trusted only through service_role RPC grants.
revoke all on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) from public,anon,authenticated,service_role;
revoke all on function public.owner_list_platform_firms() from public,anon,authenticated,service_role;
revoke all on function public.owner_list_approved_releases() from public,anon,authenticated,service_role;
revoke all on function public.owner_register_template_release(text,text,text,text,text) from public,anon,authenticated,service_role;
revoke all on function public.owner_approve_template_release(text) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_platform_firm_status(uuid,text) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_tenant_license(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) from public,anon,authenticated,service_role;
revoke all on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.mark_tenant_origin_verified(uuid,text,text) from public,anon,authenticated,service_role;
revoke all on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.tenant_route_lookup(text,text) from public,anon,authenticated,service_role;
revoke all on function public.claim_provisioning_job(text,integer) from public,anon,authenticated,service_role;
revoke all on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) from public,anon,authenticated,service_role;

grant execute on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) to authenticated;
grant execute on function public.owner_list_platform_firms() to authenticated;
grant execute on function public.owner_list_approved_releases() to authenticated;
grant execute on function public.owner_register_template_release(text,text,text,text,text) to authenticated;
grant execute on function public.owner_approve_template_release(text) to authenticated;
grant execute on function public.owner_set_platform_firm_status(uuid,text) to authenticated;
grant execute on function public.owner_set_tenant_license(uuid,text,text,timestamptz) to authenticated;
grant execute on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) to authenticated;
grant execute on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) to authenticated;
grant execute on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) to service_role;
grant execute on function public.mark_tenant_origin_verified(uuid,text,text) to service_role;
grant execute on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) to service_role;
grant execute on function public.tenant_route_lookup(text,text) to anon,authenticated;
grant execute on function public.claim_provisioning_job(text,integer) to service_role;
grant execute on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) to service_role;

commit;
 and canonical_origin=lower(canonical_origin)),
  check ((verification_token is null) = (verification_token_hash is null)),
  check (status <> 'pending' or verification_token_hash is not null),
  check (status <> 'verified' or (verified_at is not null and verification_token_hash is null)),
  unique (firm_id, origin_id)
);

create table control.tenant_licenses (
  firm_id uuid primary key references control.platform_firms(id) on delete restrict,
  plan_code text not null,
  status text not null default 'pending'
    check (status in ('pending','trial','active','past_due','cancelled','suspended')),
  starts_at timestamptz,
  ends_at timestamptz,
  updated_at timestamptz not null default now()
);

create table control.release_versions (
  template_version text primary key,
  manifest_sha256 text not null check (manifest_sha256 ~ '^[0-9a-f]{64}$'),
  release_state text not null default 'draft'
    check (release_state in ('draft','testing','approved','retired')),
  minimum_platform_version text not null,
  published_at timestamptz,
  created_at timestamptz not null default now()
);

create table control.provisioning_jobs (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null unique references control.platform_firms(id) on delete restrict,
  idempotency_key uuid not null unique,
  request_fingerprint text not null,
  cost_quote_amount numeric(12,2),
  cost_quote_currency text,
  cost_quote_recurrence text,
  cost_quote_reference text,
  cost_quoted_at timestamptz,
  cost_quote_expires_at timestamptz,
  cost_approved_at timestamptz,
  cost_approved_by uuid references auth.users(id) on delete restrict,
  requested_by uuid not null references auth.users(id) on delete restrict,
  requested_template_version text not null references control.release_versions(template_version),
  requested_region text not null,
  state text not null default 'REQUESTED'
    check (state in ('REQUESTED','CLAIMED','PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING','AWAITING_ADMIN','ACTIVE','RETRYABLE_FAILED','MANUAL_REVIEW','SUSPENDED')),
  current_step text not null default 'VALIDATE',
  attempt_count integer not null default 0 check (attempt_count >= 0),
  worker_id text,
  lease_token uuid,
  lease_expires_at timestamptz,
  safe_error_code text,
  resource_ref text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((worker_id is null) = (lease_token is null)),
  check ((lease_token is null) = (lease_expires_at is null)),
  check ((cost_quote_amount is null and cost_quote_currency is null and cost_quote_recurrence is null and cost_quoted_at is null and cost_quote_expires_at is null) or
         (cost_quote_amount >= 0 and cost_quote_currency ~ '^[A-Z]{3}$' and cost_quote_recurrence in ('hourly','monthly') and cost_quoted_at is not null and cost_quote_expires_at > cost_quoted_at)),
  check ((cost_approved_at is null) = (cost_approved_by is null))
);

create index provisioning_jobs_claim_idx
  on control.provisioning_jobs (state, created_at)
  where state in ('REQUESTED','RETRYABLE_FAILED');

create table control.provisioning_events (
  id bigint generated always as identity primary key,
  job_id uuid not null references control.provisioning_jobs(id) on delete restrict,
  actor_kind text not null check (actor_kind in ('owner','worker','system')),
  actor_id text,
  from_state text,
  to_state text,
  step text not null,
  outcome text not null check (outcome in ('started','completed','failed','retry','manual_review')),
  safe_error_code text,
  resource_ref text,
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata)='object'),
  created_at timestamptz not null default now()
);
create index provisioning_events_job_time_idx
  on control.provisioning_events (job_id, created_at desc);

create table control.tenant_admin_invitations (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references control.platform_firms(id) on delete restrict,
  email text not null check (email = lower(btrim(email))),
  token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  expires_at timestamptz not null,
  consumed_at timestamptz,
  admin_user_id uuid,
  admin_email_confirmed_at timestamptz,
  bootstrap_completed_at timestamptz,
  revoked_at timestamptz,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  check (expires_at > created_at)
);
create unique index tenant_admin_invitation_one_pending_idx
  on control.tenant_admin_invitations (firm_id)
  where consumed_at is null and revoked_at is null;

create table control.platform_audit_events (
  id bigint generated always as identity primary key,
  actor_user_id uuid references auth.users(id) on delete set null,
  firm_id uuid references control.platform_firms(id) on delete set null,
  action text not null check (char_length(action) between 1 and 100),
  outcome text not null check (outcome in ('success','denied','failed')),
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata)='object'),
  created_at timestamptz not null default now()
);
create index platform_audit_firm_time_idx
  on control.platform_audit_events (firm_id, created_at desc);

-- Control-plane tables are never directly exposed to browser roles.
do $$
declare t record;
begin
  for t in select tablename from pg_tables where schemaname='control' loop
    execute format('alter table control.%I enable row level security', t.tablename);
    execute format('revoke all on table control.%I from public, anon, authenticated', t.tablename);
    execute format('grant all on table control.%I to service_role', t.tablename);
  end loop;
end
$$;

create or replace function control.is_platform_owner()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1 from control.platform_owners po
    where po.user_id = (select auth.uid())
      and coalesce((select auth.jwt()->>'aal'),'aal1') = 'aal2'
  );
$function$;
revoke all on function control.is_platform_owner() from public, anon, authenticated, service_role;
grant execute on function control.is_platform_owner() to postgres, service_role;

create or replace function public.owner_create_firm_request(
  p_name text,
  p_slug text,
  p_admin_email text,
  p_region text,
  p_template_version text,
  p_canonical_origin text,
  p_idempotency_key uuid
)
returns table (firm_id uuid, job_id uuid, canonical_origin text, verification_token text)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_name text := btrim(coalesce(p_name,''));
  v_slug text := lower(btrim(coalesce(p_slug,'')));
  v_email text := lower(btrim(coalesce(p_admin_email,'')));
  v_fingerprint text;
  v_origin text := lower(btrim(coalesce(p_canonical_origin,'')));
  v_origin_token text;
  v_existing control.provisioning_jobs%rowtype;
  v_firm_id uuid;
  v_job_id uuid;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if char_length(v_name) < 2 or char_length(v_name) > 120 then raise exception 'Invalid firm name'; end if;
  if v_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$' then raise exception 'Invalid firm slug'; end if;
  if v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then raise exception 'Invalid administrator email'; end if;
  if p_region is null or btrim(p_region)='' then raise exception 'A project region is required'; end if;
  if v_origin !~ '^https://[^/?#@]+$' then raise exception 'Canonical origin must be an HTTPS origin without path, query, fragment or credentials'; end if;
  if p_idempotency_key is null then raise exception 'An idempotency key is required'; end if;
  if not exists (select 1 from control.release_versions rv where rv.template_version=p_template_version and rv.release_state='approved') then
    raise exception 'The requested template release is not approved';
  end if;
  v_fingerprint := pg_catalog.md5(concat_ws('|',v_name,v_slug,v_email,p_region,p_template_version,v_origin));
  select * into v_existing from control.provisioning_jobs j where j.idempotency_key=p_idempotency_key;
  if found then
    if v_existing.request_fingerprint <> v_fingerprint then raise exception 'Idempotency key was already used for a different request'; end if;
    return query
      select v_existing.firm_id,v_existing.id,o.canonical_origin,o.verification_token
      from control.tenant_origins o where o.firm_id=v_existing.firm_id and o.origin_id='tekgo-primary';
    return;
  end if;
  v_firm_id := gen_random_uuid();
  insert into control.platform_firms(id,name,slug,admin_email,status,created_by)
  values(v_firm_id,v_name,v_slug,v_email,'provisioning',(select auth.uid()));
  insert into control.tenant_licenses(firm_id,plan_code,status)
  values(v_firm_id,'pending','pending');
  v_origin_token := gen_random_uuid()::text;
  insert into control.tenant_origins(firm_id,origin_id,canonical_origin,status,verification_method,verification_token_hash,verification_token)
  values(v_firm_id,'tekgo-primary',v_origin,'pending','dns_txt',
    encode(extensions.digest(convert_to(v_origin_token,'UTF8'),'sha256'),'hex'),v_origin_token);
  insert into control.provisioning_jobs(firm_id,idempotency_key,request_fingerprint,requested_by,requested_template_version,requested_region)
  values(v_firm_id,p_idempotency_key,v_fingerprint,(select auth.uid()),p_template_version,btrim(p_region))
  returning id into v_job_id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,to_state,step,outcome,metadata)
  values(v_job_id,'owner',(select auth.uid())::text,'REQUESTED','VALIDATE','completed',
    jsonb_build_object('firm_slug',v_slug,'template_version',p_template_version,'region',p_region));
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),v_firm_id,'firm.provisioning.requested','success',jsonb_build_object('job_id',v_job_id,'slug',v_slug));
  return query select v_firm_id,v_job_id,v_origin,v_origin_token;
end;
$function$;

create or replace function public.owner_list_platform_firms()
returns table (
  firm_id uuid,
  job_id uuid,
  name text,
  slug text,
  admin_email text,
  canonical_origin text,
  origin_status text,
  firm_status text,
  project_ref text,
  project_status text,
  template_version text,
  license_status text,
  provisioning_state text,
  current_step text,
  attempt_count integer,
  cost_quote_amount numeric(12,2),
  cost_quote_currency text,
  cost_quote_recurrence text,
  cost_quote_reference text,
  cost_quote_expires_at timestamptz,
  cost_approved_at timestamptz,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  return query
  select f.id,pj.id,f.name,f.slug,f.admin_email,o.canonical_origin,o.status,f.status,tp.project_ref,tp.project_status,tp.template_version,
         coalesce(l.status,'pending'),pj.state,pj.current_step,pj.attempt_count,pj.cost_quote_amount,pj.cost_quote_currency,pj.cost_quote_recurrence,pj.cost_quote_reference,pj.cost_quote_expires_at,pj.cost_approved_at,f.created_at
  from control.platform_firms f
  left join control.tenant_projects tp on tp.firm_id=f.id
  left join control.tenant_origins o on o.firm_id=f.id and o.origin_id='tekgo-primary'
  left join control.tenant_licenses l on l.firm_id=f.id
  left join control.provisioning_jobs pj on pj.firm_id=f.id
  order by f.created_at desc;
end;
$function$;


create or replace function public.owner_list_approved_releases()
returns table (
  template_version text,
  manifest_sha256 text,
  minimum_platform_version text,
  published_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  return query
  select rv.template_version,rv.manifest_sha256,rv.minimum_platform_version,rv.published_at
  from control.release_versions rv
  where rv.release_state='approved'
  order by rv.published_at desc nulls last,rv.template_version desc;
end;
$function$;

create or replace function public.owner_set_platform_firm_status(p_firm_id uuid,p_status text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_old text;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('active','suspended') then raise exception 'Invalid firm status'; end if;
  select status into v_old from control.platform_firms where id=p_firm_id for update;
  if not found then raise exception 'Firm not found'; end if;
  if p_status='active' then
    if not exists (
      select 1 from control.tenant_projects tp
      join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
      join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
      join control.tenant_admin_invitations i on i.firm_id=tp.firm_id and i.bootstrap_completed_at is not null and i.consumed_at is not null and i.admin_user_id is not null and i.admin_email_confirmed_at is not null
      where tp.firm_id=p_firm_id and tp.project_status in ('ready','suspended')
    ) then raise exception 'Firm is not eligible for activation'; end if;
  end if;
  update control.platform_firms set status=p_status,updated_at=now() where id=p_firm_id;
  update control.tenant_projects
    set project_status=case when p_status='suspended' then 'suspended' when project_status='suspended' then 'ready' else project_status end,
        updated_at=now()
    where firm_id=p_firm_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'firm.status.changed','success',jsonb_build_object('from',v_old,'to',p_status));
  return true;
end;
$function$;

create or replace function public.tenant_route_lookup(p_canonical_origin text,p_invitation_token text default null)
returns table (
  project_url text,
  publishable_key text,
  canonical_origin text,
  origin_id text,
  template_version text,
  bootstrap_required boolean
)
language sql
stable
security definer
set search_path = ''
as $function$
  select tp.project_url,tp.publishable_key,o.canonical_origin,o.origin_id,tp.template_version,(f.status='provisioning')
  from control.platform_firms f
  join control.tenant_projects tp on tp.firm_id=f.id and tp.project_status='ready'
  join control.tenant_origins o on o.firm_id=f.id and o.status='verified'
  join control.tenant_licenses l on l.firm_id=f.id and l.status in ('trial','active')
  where o.canonical_origin=p_canonical_origin
    and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    and (
      f.status='active'
      or (f.status='provisioning' and p_invitation_token is not null
        and length(p_invitation_token) between 32 and 256
        and exists (
          select 1 from control.tenant_admin_invitations i
          where i.firm_id=f.id
            and i.token_hash=encode(extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256'),'hex')
            and i.expires_at>clock_timestamp() and i.consumed_at is null and i.revoked_at is null
        )
      )
    )
  order by o.verified_at desc
  limit 1;
$function$;


create or replace function public.owner_set_provisioning_cost_quote(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text,p_reference text,p_expires_at timestamptz
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_amount is null or p_amount<0 then raise exception 'Invalid infrastructure cost quote'; end if;
  if p_currency !~ '^[A-Z]{3}$' then raise exception 'Currency must be a three-letter uppercase code'; end if;
  if p_recurrence is null or p_recurrence not in ('hourly','monthly') then raise exception 'Cost recurrence must be hourly or monthly'; end if;
  if p_reference is null or char_length(btrim(p_reference))<3 or char_length(btrim(p_reference))>160 then raise exception 'Quote reference is required'; end if;
  if p_expires_at<=now() or p_expires_at>now()+interval '48 hours' then raise exception 'Quote expiry must be within 48 hours'; end if;
  update control.provisioning_jobs
  set cost_quote_amount=p_amount,cost_quote_currency=p_currency,cost_quote_recurrence=p_recurrence,cost_quote_reference=btrim(p_reference),
      cost_quoted_at=now(),cost_quote_expires_at=p_expires_at,
      cost_approved_at=case when p_amount=0 then now() else null end,
      cost_approved_by=case when p_amount=0 then (select auth.uid()) else null end,
      updated_at=now()
  where id=p_job_id and state in ('REQUESTED','RETRYABLE_FAILED') and resource_ref is null;
  if not found then raise exception 'Provisioning job cannot accept a cost quote in its current state'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  select (select auth.uid()),j.firm_id,'provisioning.cost_quoted','success',
    jsonb_build_object('job_id',j.id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',btrim(p_reference),'auto_approved',p_amount=0)
  from control.provisioning_jobs j where j.id=p_job_id;
  return true;
end;
$function$;

create or replace function public.owner_approve_provisioning_cost(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  select * into v_job from control.provisioning_jobs where id=p_job_id for update;
  if not found then raise exception 'Provisioning job not found'; end if;
  if v_job.cost_quoted_at is null or v_job.cost_quote_expires_at<=now() then raise exception 'Infrastructure cost quote is missing or expired'; end if;
  if p_amount is null or p_currency is null or p_recurrence is null or v_job.cost_quote_amount<>p_amount or v_job.cost_quote_currency<>p_currency or v_job.cost_quote_recurrence<>p_recurrence then raise exception 'Approval does not match the current cost quote'; end if;
  if v_job.state not in ('REQUESTED','RETRYABLE_FAILED') or v_job.resource_ref is not null then raise exception 'Provisioning has already started'; end if;
  if v_job.cost_quote_amount=0 then return true; end if;
  update control.provisioning_jobs set cost_approved_at=now(),cost_approved_by=(select auth.uid()),updated_at=now() where id=p_job_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),v_job.firm_id,'provisioning.cost_approved','success',
    jsonb_build_object('job_id',p_job_id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',v_job.cost_quote_reference));
  return true;
end;
$function$;

create or replace function public.claim_provisioning_job(p_worker_id text,p_lease_seconds integer default 180)
returns table (
  job_id uuid,firm_id uuid,admin_email text,project_region text,template_version text,
  lease_token uuid,attempt_count integer
)
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype; v_token uuid;
begin
  if p_worker_id is null or btrim(p_worker_id)='' then raise exception 'Worker ID required'; end if;
  if p_lease_seconds < 30 or p_lease_seconds > 900 then raise exception 'Lease duration out of range'; end if;
  select * into v_job
  from control.provisioning_jobs j
  where j.state in ('REQUESTED','RETRYABLE_FAILED','CLAIMED','PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING')
    and j.cost_quoted_at is not null
    and j.cost_quote_expires_at > clock_timestamp()
    and (j.cost_quote_amount=0 or (j.cost_approved_at is not null and j.cost_approved_by is not null))
    and exists (select 1 from control.tenant_licenses l where l.firm_id=j.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=clock_timestamp()) and (l.ends_at is null or l.ends_at>clock_timestamp()))
    and (j.lease_expires_at is null or j.lease_expires_at < clock_timestamp())
  order by j.created_at
  for update skip locked
  limit 1;
  if not found then return; end if;
  v_token := gen_random_uuid();
  update control.provisioning_jobs
  set state='CLAIMED',worker_id=p_worker_id,lease_token=v_token,
      lease_expires_at=clock_timestamp()+make_interval(secs=>p_lease_seconds),
      attempt_count=attempt_count+1,updated_at=clock_timestamp()
  where id=v_job.id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome)
  values(v_job.id,'worker',p_worker_id,v_job.state,'CLAIMED',v_job.current_step,'started');
  return query
  select v_job.id,v_job.firm_id,f.admin_email,v_job.requested_region,
         v_job.requested_template_version,v_token,v_job.attempt_count+1
  from control.platform_firms f where f.id=v_job.firm_id;
end;
$function$;

create or replace function public.record_provisioning_step(
  p_job_id uuid,
  p_worker_id text,
  p_lease_token uuid,
  p_expected_state text,
  p_new_state text,
  p_step text,
  p_safe_error_code text default null,
  p_resource_ref text default null,
  p_metadata jsonb default '{}'::jsonb
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_firm_id uuid; v_changed integer; v_outcome text;
begin
  if p_new_state not in ('PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING','AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then
    raise exception 'Invalid provisioning state transition';
  end if;
  if jsonb_typeof(coalesce(p_metadata,'{}'::jsonb)) <> 'object' then raise exception 'Metadata must be an object'; end if;
  if p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then
    null;
  elsif not (
    (p_expected_state='CLAIMED' and p_new_state='PROJECT_CREATING') or
    (p_expected_state='PROJECT_CREATING' and p_new_state='PROJECT_READY') or
    (p_expected_state='PROJECT_READY' and p_new_state='TEMPLATE_INSTALLING') or
    (p_expected_state='TEMPLATE_INSTALLING' and p_new_state='CONFIGURING') or
    (p_expected_state='CONFIGURING' and p_new_state='VERIFYING') or
    (p_expected_state='VERIFYING' and p_new_state='AWAITING_ADMIN')
  ) then
    raise exception 'Invalid provisioning state transition';
  end if;

  if exists (select 1 from jsonb_object_keys(coalesce(p_metadata,'{}'::jsonb)) as key_row(key_name) where lower(key_name) ~ '(secret|password|token|credential|api_key|service_role)') then raise exception 'Sensitive values are not permitted in provisioning metadata'; end if;
  if p_safe_error_code is not null and p_safe_error_code !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid safe error code'; end if;
  if p_step is null or p_step !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid provisioning step'; end if;
  if p_new_state='AWAITING_ADMIN' and not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=(select j.firm_id from control.provisioning_jobs j where j.id=p_job_id)
      and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.provisioning_jobs
  set state=p_new_state,current_step=p_step,safe_error_code=p_safe_error_code,
      resource_ref=p_resource_ref,updated_at=clock_timestamp(),
      worker_id=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else worker_id end,
      lease_token=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_token end,
      lease_expires_at=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_expires_at end
  where id=p_job_id and worker_id=p_worker_id and lease_token=p_lease_token
    and lease_expires_at > clock_timestamp() and state=p_expected_state
  returning firm_id into v_firm_id;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then return false; end if;
  v_outcome := case when p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then 'failed' else 'completed' end;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,safe_error_code,resource_ref,metadata)
  values(p_job_id,'worker',p_worker_id,p_expected_state,p_new_state,p_step,v_outcome,p_safe_error_code,p_resource_ref,coalesce(p_metadata,'{}'::jsonb));
  if p_new_state='MANUAL_REVIEW' then
    update control.platform_firms set status='failed',updated_at=now() where id=v_firm_id;
  end if;
  return true;
end;
$function$;

create or replace function public.owner_set_tenant_license(
  p_firm_id uuid,p_plan_code text,p_status text,p_ends_at timestamptz default null
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('pending','trial','active','past_due','cancelled','suspended') then raise exception 'Invalid license status'; end if;
  if p_plan_code is null or btrim(p_plan_code)='' then raise exception 'Plan code required'; end if;
  update control.tenant_licenses set plan_code=btrim(p_plan_code),status=p_status,ends_at=p_ends_at,updated_at=now() where firm_id=p_firm_id;
  if not found then raise exception 'Firm license not found'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'license.updated','success',jsonb_build_object('plan',p_plan_code,'status',p_status,'ends_at',p_ends_at));
  return true;
end;
$function$;


create or replace function public.mark_tenant_origin_verified(
  p_firm_id uuid,p_origin_id text,p_verification_token text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if p_verification_token is null or length(p_verification_token)<32 or length(p_verification_token)>256 then return false; end if;
  update control.tenant_origins
  set status='verified',verified_at=clock_timestamp(),verification_token=null,verification_token_hash=null
  where firm_id=p_firm_id and origin_id=p_origin_id and status='pending'
    and verification_token_hash=encode(extensions.digest(convert_to(p_verification_token,'UTF8'),'sha256'),'hex');
  if found then
    insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
    values(null,p_firm_id,'tenant.origin_verified','success',
      jsonb_build_object('origin_id',p_origin_id,'canonical_origin',
        (select canonical_origin from control.tenant_origins where firm_id=p_firm_id and origin_id=p_origin_id)));
    return true;
  end if;
  return exists(select 1 from control.tenant_origins
    where firm_id=p_firm_id and origin_id=p_origin_id and status='verified' and verified_at is not null);
end;
$function$;

create or replace function public.create_tenant_admin_invitation(
  p_firm_id uuid,p_email text,p_token_hash text,p_expires_at timestamptz
)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare v_created_by uuid; v_invitation_id uuid;
begin
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then raise exception 'Invalid invitation token hash'; end if;
  if p_expires_at <= now() or p_expires_at > now()+interval '7 days' then raise exception 'Invitation expiry is outside the allowed window'; end if;
  select j.requested_by into v_created_by from control.provisioning_jobs j where j.firm_id=p_firm_id and j.state='AWAITING_ADMIN';
  if v_created_by is null then raise exception 'Firm is not awaiting its first administrator'; end if;
  if lower(btrim(p_email)) <> (select f.admin_email from control.platform_firms f where f.id=p_firm_id) then raise exception 'Invitation email does not match the designated administrator'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=p_firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.tenant_admin_invitations set revoked_at=now()
  where firm_id=p_firm_id and consumed_at is null and revoked_at is null and expires_at<=now();
  insert into control.tenant_admin_invitations(firm_id,email,token_hash,expires_at,created_by)
  values(p_firm_id,lower(btrim(p_email)),p_token_hash,p_expires_at,v_created_by)
  returning id into v_invitation_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values(v_created_by,p_firm_id,'tenant.admin_invited','success',jsonb_build_object('invitation_id',v_invitation_id,'email',lower(btrim(p_email))));
  return v_invitation_id;
end;
$function$;

create or replace function public.confirm_tenant_admin_bootstrap(
  p_invitation_id uuid,p_token_hash text,p_admin_user_id uuid,p_confirmed_email text,p_email_confirmed_at timestamptz
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare v_inv control.tenant_admin_invitations%rowtype; v_job_id uuid;
begin
  select * into v_inv from control.tenant_admin_invitations where id=p_invitation_id for update;
  if not found then raise exception 'Invitation not found'; end if;
  if v_inv.consumed_at is not null then return coalesce(v_inv.admin_user_id=p_admin_user_id and v_inv.bootstrap_completed_at is not null,false); end if;
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' or v_inv.revoked_at is not null or v_inv.expires_at<=now() or v_inv.token_hash<>p_token_hash then raise exception 'Invitation is invalid or expired'; end if;
  if p_admin_user_id is null or p_email_confirmed_at is null then raise exception 'Verified tenant administrator is required'; end if;
  if lower(btrim(coalesce(p_confirmed_email,''))) <> v_inv.email then raise exception 'Verified Auth email does not match the invitation'; end if;
  if p_email_confirmed_at > now() or p_email_confirmed_at < v_inv.created_at then raise exception 'Invalid email verification timestamp'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    where tp.firm_id=v_inv.firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant project or origin is not ready'; end if;
  select id into v_job_id from control.provisioning_jobs where firm_id=v_inv.firm_id and state='AWAITING_ADMIN' for update;
  if v_job_id is null then raise exception 'Tenant is not awaiting first-admin bootstrap'; end if;
  update control.tenant_admin_invitations set consumed_at=now(),admin_user_id=p_admin_user_id,admin_email_confirmed_at=p_email_confirmed_at,bootstrap_completed_at=now() where id=p_invitation_id;
  update control.provisioning_jobs set state='ACTIVE',current_step='FIRST_ADMIN_BOOTSTRAPPED',updated_at=now() where id=v_job_id;
  update control.platform_firms set status='active',updated_at=now() where id=v_inv.firm_id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,metadata)
  values(v_job_id,'system','tenant-bootstrap','AWAITING_ADMIN','ACTIVE','FIRST_ADMIN_BOOTSTRAPPED','completed',jsonb_build_object('invitation_id',p_invitation_id,'tenant_admin_user_id',p_admin_user_id));
  insert into control.platform_audit_events(firm_id,action,outcome,metadata)
  values(v_inv.firm_id,'tenant.first_admin_bootstrapped','success',jsonb_build_object('invitation_id',p_invitation_id));
  return true;
end;
$function$;

-- The central control-plane worker is trusted only through service_role RPC grants.
revoke all on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) from public,anon,authenticated,service_role;
revoke all on function public.owner_list_platform_firms() from public,anon,authenticated,service_role;
revoke all on function public.owner_list_approved_releases() from public,anon,authenticated,service_role;
revoke all on function public.owner_set_platform_firm_status(uuid,text) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_tenant_license(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) from public,anon,authenticated,service_role;
revoke all on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.mark_tenant_origin_verified(uuid,text,text) from public,anon,authenticated,service_role;
revoke all on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.tenant_route_lookup(text,text) from public,anon,authenticated,service_role;
revoke all on function public.claim_provisioning_job(text,integer) from public,anon,authenticated,service_role;
revoke all on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) from public,anon,authenticated,service_role;

grant execute on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) to authenticated;
grant execute on function public.owner_list_platform_firms() to authenticated;
grant execute on function public.owner_list_approved_releases() to authenticated;
grant execute on function public.owner_set_platform_firm_status(uuid,text) to authenticated;
grant execute on function public.owner_set_tenant_license(uuid,text,text,timestamptz) to authenticated;
grant execute on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) to authenticated;
grant execute on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) to authenticated;
grant execute on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) to service_role;
grant execute on function public.mark_tenant_origin_verified(uuid,text,text) to service_role;
grant execute on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) to service_role;
grant execute on function public.tenant_route_lookup(text,text) to anon,authenticated;
grant execute on function public.claim_provisioning_job(text,integer) to service_role;
grant execute on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) to service_role;

commit;
 then raise exception 'Invalid template version'; end if;
  if p_manifest_sha256 !~ '^[0-9a-f]{64}
returns table (
  template_version text,
  manifest_sha256 text,
  minimum_platform_version text,
  published_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  return query
  select rv.template_version,rv.manifest_sha256,rv.minimum_platform_version,rv.published_at
  from control.release_versions rv
  where rv.release_state='approved'
  order by rv.published_at desc nulls last,rv.template_version desc;
end;
$function$;

create or replace function public.owner_set_platform_firm_status(p_firm_id uuid,p_status text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_old text;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('active','suspended') then raise exception 'Invalid firm status'; end if;
  select status into v_old from control.platform_firms where id=p_firm_id for update;
  if not found then raise exception 'Firm not found'; end if;
  if p_status='active' then
    if not exists (
      select 1 from control.tenant_projects tp
      join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
      join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
      join control.tenant_admin_invitations i on i.firm_id=tp.firm_id and i.bootstrap_completed_at is not null and i.consumed_at is not null and i.admin_user_id is not null and i.admin_email_confirmed_at is not null
      where tp.firm_id=p_firm_id and tp.project_status in ('ready','suspended')
    ) then raise exception 'Firm is not eligible for activation'; end if;
  end if;
  update control.platform_firms set status=p_status,updated_at=now() where id=p_firm_id;
  update control.tenant_projects
    set project_status=case when p_status='suspended' then 'suspended' when project_status='suspended' then 'ready' else project_status end,
        updated_at=now()
    where firm_id=p_firm_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'firm.status.changed','success',jsonb_build_object('from',v_old,'to',p_status));
  return true;
end;
$function$;

create or replace function public.tenant_route_lookup(p_canonical_origin text,p_invitation_token text default null)
returns table (
  project_url text,
  publishable_key text,
  canonical_origin text,
  origin_id text,
  template_version text,
  bootstrap_required boolean
)
language sql
stable
security definer
set search_path = ''
as $function$
  select tp.project_url,tp.publishable_key,o.canonical_origin,o.origin_id,tp.template_version,(f.status='provisioning')
  from control.platform_firms f
  join control.tenant_projects tp on tp.firm_id=f.id and tp.project_status='ready'
  join control.tenant_origins o on o.firm_id=f.id and o.status='verified'
  join control.tenant_licenses l on l.firm_id=f.id and l.status in ('trial','active')
  where o.canonical_origin=p_canonical_origin
    and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    and (
      f.status='active'
      or (f.status='provisioning' and p_invitation_token is not null
        and length(p_invitation_token) between 32 and 256
        and exists (
          select 1 from control.tenant_admin_invitations i
          where i.firm_id=f.id
            and i.token_hash=encode(extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256'),'hex')
            and i.expires_at>clock_timestamp() and i.consumed_at is null and i.revoked_at is null
        )
      )
    )
  order by o.verified_at desc
  limit 1;
$function$;


create or replace function public.owner_set_provisioning_cost_quote(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text,p_reference text,p_expires_at timestamptz
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_amount is null or p_amount<0 then raise exception 'Invalid infrastructure cost quote'; end if;
  if p_currency !~ '^[A-Z]{3}$' then raise exception 'Currency must be a three-letter uppercase code'; end if;
  if p_recurrence is null or p_recurrence not in ('hourly','monthly') then raise exception 'Cost recurrence must be hourly or monthly'; end if;
  if p_reference is null or char_length(btrim(p_reference))<3 or char_length(btrim(p_reference))>160 then raise exception 'Quote reference is required'; end if;
  if p_expires_at<=now() or p_expires_at>now()+interval '48 hours' then raise exception 'Quote expiry must be within 48 hours'; end if;
  update control.provisioning_jobs
  set cost_quote_amount=p_amount,cost_quote_currency=p_currency,cost_quote_recurrence=p_recurrence,cost_quote_reference=btrim(p_reference),
      cost_quoted_at=now(),cost_quote_expires_at=p_expires_at,
      cost_approved_at=case when p_amount=0 then now() else null end,
      cost_approved_by=case when p_amount=0 then (select auth.uid()) else null end,
      updated_at=now()
  where id=p_job_id and state in ('REQUESTED','RETRYABLE_FAILED') and resource_ref is null;
  if not found then raise exception 'Provisioning job cannot accept a cost quote in its current state'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  select (select auth.uid()),j.firm_id,'provisioning.cost_quoted','success',
    jsonb_build_object('job_id',j.id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',btrim(p_reference),'auto_approved',p_amount=0)
  from control.provisioning_jobs j where j.id=p_job_id;
  return true;
end;
$function$;

create or replace function public.owner_approve_provisioning_cost(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  select * into v_job from control.provisioning_jobs where id=p_job_id for update;
  if not found then raise exception 'Provisioning job not found'; end if;
  if v_job.cost_quoted_at is null or v_job.cost_quote_expires_at<=now() then raise exception 'Infrastructure cost quote is missing or expired'; end if;
  if p_amount is null or p_currency is null or p_recurrence is null or v_job.cost_quote_amount<>p_amount or v_job.cost_quote_currency<>p_currency or v_job.cost_quote_recurrence<>p_recurrence then raise exception 'Approval does not match the current cost quote'; end if;
  if v_job.state not in ('REQUESTED','RETRYABLE_FAILED') or v_job.resource_ref is not null then raise exception 'Provisioning has already started'; end if;
  if v_job.cost_quote_amount=0 then return true; end if;
  update control.provisioning_jobs set cost_approved_at=now(),cost_approved_by=(select auth.uid()),updated_at=now() where id=p_job_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),v_job.firm_id,'provisioning.cost_approved','success',
    jsonb_build_object('job_id',p_job_id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',v_job.cost_quote_reference));
  return true;
end;
$function$;

create or replace function public.claim_provisioning_job(p_worker_id text,p_lease_seconds integer default 180)
returns table (
  job_id uuid,firm_id uuid,admin_email text,project_region text,template_version text,
  lease_token uuid,attempt_count integer
)
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype; v_token uuid;
begin
  if p_worker_id is null or btrim(p_worker_id)='' then raise exception 'Worker ID required'; end if;
  if p_lease_seconds < 30 or p_lease_seconds > 900 then raise exception 'Lease duration out of range'; end if;
  select * into v_job
  from control.provisioning_jobs j
  where j.state in ('REQUESTED','RETRYABLE_FAILED','CLAIMED','PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING')
    and j.cost_quoted_at is not null
    and j.cost_quote_expires_at > clock_timestamp()
    and (j.cost_quote_amount=0 or (j.cost_approved_at is not null and j.cost_approved_by is not null))
    and exists (select 1 from control.tenant_licenses l where l.firm_id=j.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=clock_timestamp()) and (l.ends_at is null or l.ends_at>clock_timestamp()))
    and (j.lease_expires_at is null or j.lease_expires_at < clock_timestamp())
  order by j.created_at
  for update skip locked
  limit 1;
  if not found then return; end if;
  v_token := gen_random_uuid();
  update control.provisioning_jobs
  set state='CLAIMED',worker_id=p_worker_id,lease_token=v_token,
      lease_expires_at=clock_timestamp()+make_interval(secs=>p_lease_seconds),
      attempt_count=attempt_count+1,updated_at=clock_timestamp()
  where id=v_job.id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome)
  values(v_job.id,'worker',p_worker_id,v_job.state,'CLAIMED',v_job.current_step,'started');
  return query
  select v_job.id,v_job.firm_id,f.admin_email,v_job.requested_region,
         v_job.requested_template_version,v_token,v_job.attempt_count+1
  from control.platform_firms f where f.id=v_job.firm_id;
end;
$function$;

create or replace function public.record_provisioning_step(
  p_job_id uuid,
  p_worker_id text,
  p_lease_token uuid,
  p_expected_state text,
  p_new_state text,
  p_step text,
  p_safe_error_code text default null,
  p_resource_ref text default null,
  p_metadata jsonb default '{}'::jsonb
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_firm_id uuid; v_changed integer; v_outcome text;
begin
  if p_new_state not in ('PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING','AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then
    raise exception 'Invalid provisioning state transition';
  end if;
  if jsonb_typeof(coalesce(p_metadata,'{}'::jsonb)) <> 'object' then raise exception 'Metadata must be an object'; end if;
  if p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then
    null;
  elsif not (
    (p_expected_state='CLAIMED' and p_new_state='PROJECT_CREATING') or
    (p_expected_state='PROJECT_CREATING' and p_new_state='PROJECT_READY') or
    (p_expected_state='PROJECT_READY' and p_new_state='TEMPLATE_INSTALLING') or
    (p_expected_state='TEMPLATE_INSTALLING' and p_new_state='CONFIGURING') or
    (p_expected_state='CONFIGURING' and p_new_state='VERIFYING') or
    (p_expected_state='VERIFYING' and p_new_state='AWAITING_ADMIN')
  ) then
    raise exception 'Invalid provisioning state transition';
  end if;

  if exists (select 1 from jsonb_object_keys(coalesce(p_metadata,'{}'::jsonb)) as key_row(key_name) where lower(key_name) ~ '(secret|password|token|credential|api_key|service_role)') then raise exception 'Sensitive values are not permitted in provisioning metadata'; end if;
  if p_safe_error_code is not null and p_safe_error_code !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid safe error code'; end if;
  if p_step is null or p_step !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid provisioning step'; end if;
  if p_new_state='AWAITING_ADMIN' and not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=(select j.firm_id from control.provisioning_jobs j where j.id=p_job_id)
      and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.provisioning_jobs
  set state=p_new_state,current_step=p_step,safe_error_code=p_safe_error_code,
      resource_ref=p_resource_ref,updated_at=clock_timestamp(),
      worker_id=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else worker_id end,
      lease_token=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_token end,
      lease_expires_at=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_expires_at end
  where id=p_job_id and worker_id=p_worker_id and lease_token=p_lease_token
    and lease_expires_at > clock_timestamp() and state=p_expected_state
  returning firm_id into v_firm_id;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then return false; end if;
  v_outcome := case when p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then 'failed' else 'completed' end;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,safe_error_code,resource_ref,metadata)
  values(p_job_id,'worker',p_worker_id,p_expected_state,p_new_state,p_step,v_outcome,p_safe_error_code,p_resource_ref,coalesce(p_metadata,'{}'::jsonb));
  if p_new_state='MANUAL_REVIEW' then
    update control.platform_firms set status='failed',updated_at=now() where id=v_firm_id;
  end if;
  return true;
end;
$function$;

create or replace function public.owner_set_tenant_license(
  p_firm_id uuid,p_plan_code text,p_status text,p_ends_at timestamptz default null
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('pending','trial','active','past_due','cancelled','suspended') then raise exception 'Invalid license status'; end if;
  if p_plan_code is null or btrim(p_plan_code)='' then raise exception 'Plan code required'; end if;
  update control.tenant_licenses set plan_code=btrim(p_plan_code),status=p_status,ends_at=p_ends_at,updated_at=now() where firm_id=p_firm_id;
  if not found then raise exception 'Firm license not found'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'license.updated','success',jsonb_build_object('plan',p_plan_code,'status',p_status,'ends_at',p_ends_at));
  return true;
end;
$function$;


create or replace function public.mark_tenant_origin_verified(
  p_firm_id uuid,p_origin_id text,p_verification_token text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if p_verification_token is null or length(p_verification_token)<32 or length(p_verification_token)>256 then return false; end if;
  update control.tenant_origins
  set status='verified',verified_at=clock_timestamp(),verification_token=null,verification_token_hash=null
  where firm_id=p_firm_id and origin_id=p_origin_id and status='pending'
    and verification_token_hash=encode(extensions.digest(convert_to(p_verification_token,'UTF8'),'sha256'),'hex');
  if found then
    insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
    values(null,p_firm_id,'tenant.origin_verified','success',
      jsonb_build_object('origin_id',p_origin_id,'canonical_origin',
        (select canonical_origin from control.tenant_origins where firm_id=p_firm_id and origin_id=p_origin_id)));
    return true;
  end if;
  return exists(select 1 from control.tenant_origins
    where firm_id=p_firm_id and origin_id=p_origin_id and status='verified' and verified_at is not null);
end;
$function$;

create or replace function public.create_tenant_admin_invitation(
  p_firm_id uuid,p_email text,p_token_hash text,p_expires_at timestamptz
)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare v_created_by uuid; v_invitation_id uuid;
begin
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then raise exception 'Invalid invitation token hash'; end if;
  if p_expires_at <= now() or p_expires_at > now()+interval '7 days' then raise exception 'Invitation expiry is outside the allowed window'; end if;
  select j.requested_by into v_created_by from control.provisioning_jobs j where j.firm_id=p_firm_id and j.state='AWAITING_ADMIN';
  if v_created_by is null then raise exception 'Firm is not awaiting its first administrator'; end if;
  if lower(btrim(p_email)) <> (select f.admin_email from control.platform_firms f where f.id=p_firm_id) then raise exception 'Invitation email does not match the designated administrator'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=p_firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.tenant_admin_invitations set revoked_at=now()
  where firm_id=p_firm_id and consumed_at is null and revoked_at is null and expires_at<=now();
  insert into control.tenant_admin_invitations(firm_id,email,token_hash,expires_at,created_by)
  values(p_firm_id,lower(btrim(p_email)),p_token_hash,p_expires_at,v_created_by)
  returning id into v_invitation_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values(v_created_by,p_firm_id,'tenant.admin_invited','success',jsonb_build_object('invitation_id',v_invitation_id,'email',lower(btrim(p_email))));
  return v_invitation_id;
end;
$function$;

create or replace function public.confirm_tenant_admin_bootstrap(
  p_invitation_id uuid,p_token_hash text,p_admin_user_id uuid,p_confirmed_email text,p_email_confirmed_at timestamptz
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare v_inv control.tenant_admin_invitations%rowtype; v_job_id uuid;
begin
  select * into v_inv from control.tenant_admin_invitations where id=p_invitation_id for update;
  if not found then raise exception 'Invitation not found'; end if;
  if v_inv.consumed_at is not null then return coalesce(v_inv.admin_user_id=p_admin_user_id and v_inv.bootstrap_completed_at is not null,false); end if;
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' or v_inv.revoked_at is not null or v_inv.expires_at<=now() or v_inv.token_hash<>p_token_hash then raise exception 'Invitation is invalid or expired'; end if;
  if p_admin_user_id is null or p_email_confirmed_at is null then raise exception 'Verified tenant administrator is required'; end if;
  if lower(btrim(coalesce(p_confirmed_email,''))) <> v_inv.email then raise exception 'Verified Auth email does not match the invitation'; end if;
  if p_email_confirmed_at > now() or p_email_confirmed_at < v_inv.created_at then raise exception 'Invalid email verification timestamp'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    where tp.firm_id=v_inv.firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant project or origin is not ready'; end if;
  select id into v_job_id from control.provisioning_jobs where firm_id=v_inv.firm_id and state='AWAITING_ADMIN' for update;
  if v_job_id is null then raise exception 'Tenant is not awaiting first-admin bootstrap'; end if;
  update control.tenant_admin_invitations set consumed_at=now(),admin_user_id=p_admin_user_id,admin_email_confirmed_at=p_email_confirmed_at,bootstrap_completed_at=now() where id=p_invitation_id;
  update control.provisioning_jobs set state='ACTIVE',current_step='FIRST_ADMIN_BOOTSTRAPPED',updated_at=now() where id=v_job_id;
  update control.platform_firms set status='active',updated_at=now() where id=v_inv.firm_id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,metadata)
  values(v_job_id,'system','tenant-bootstrap','AWAITING_ADMIN','ACTIVE','FIRST_ADMIN_BOOTSTRAPPED','completed',jsonb_build_object('invitation_id',p_invitation_id,'tenant_admin_user_id',p_admin_user_id));
  insert into control.platform_audit_events(firm_id,action,outcome,metadata)
  values(v_inv.firm_id,'tenant.first_admin_bootstrapped','success',jsonb_build_object('invitation_id',p_invitation_id));
  return true;
end;
$function$;

-- The central control-plane worker is trusted only through service_role RPC grants.
revoke all on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) from public,anon,authenticated,service_role;
revoke all on function public.owner_list_platform_firms() from public,anon,authenticated,service_role;
revoke all on function public.owner_list_approved_releases() from public,anon,authenticated,service_role;
revoke all on function public.owner_set_platform_firm_status(uuid,text) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_tenant_license(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) from public,anon,authenticated,service_role;
revoke all on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.mark_tenant_origin_verified(uuid,text,text) from public,anon,authenticated,service_role;
revoke all on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.tenant_route_lookup(text,text) from public,anon,authenticated,service_role;
revoke all on function public.claim_provisioning_job(text,integer) from public,anon,authenticated,service_role;
revoke all on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) from public,anon,authenticated,service_role;

grant execute on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) to authenticated;
grant execute on function public.owner_list_platform_firms() to authenticated;
grant execute on function public.owner_list_approved_releases() to authenticated;
grant execute on function public.owner_set_platform_firm_status(uuid,text) to authenticated;
grant execute on function public.owner_set_tenant_license(uuid,text,text,timestamptz) to authenticated;
grant execute on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) to authenticated;
grant execute on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) to authenticated;
grant execute on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) to service_role;
grant execute on function public.mark_tenant_origin_verified(uuid,text,text) to service_role;
grant execute on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) to service_role;
grant execute on function public.tenant_route_lookup(text,text) to anon,authenticated;
grant execute on function public.claim_provisioning_job(text,integer) to service_role;
grant execute on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) to service_role;

commit;
 and canonical_origin=lower(canonical_origin)),
  check ((verification_token is null) = (verification_token_hash is null)),
  check (status <> 'pending' or verification_token_hash is not null),
  check (status <> 'verified' or (verified_at is not null and verification_token_hash is null)),
  unique (firm_id, origin_id)
);

create table control.tenant_licenses (
  firm_id uuid primary key references control.platform_firms(id) on delete restrict,
  plan_code text not null,
  status text not null default 'pending'
    check (status in ('pending','trial','active','past_due','cancelled','suspended')),
  starts_at timestamptz,
  ends_at timestamptz,
  updated_at timestamptz not null default now()
);

create table control.release_versions (
  template_version text primary key,
  manifest_sha256 text not null check (manifest_sha256 ~ '^[0-9a-f]{64}$'),
  release_state text not null default 'draft'
    check (release_state in ('draft','testing','approved','retired')),
  minimum_platform_version text not null,
  published_at timestamptz,
  created_at timestamptz not null default now()
);

create table control.provisioning_jobs (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null unique references control.platform_firms(id) on delete restrict,
  idempotency_key uuid not null unique,
  request_fingerprint text not null,
  cost_quote_amount numeric(12,2),
  cost_quote_currency text,
  cost_quote_recurrence text,
  cost_quote_reference text,
  cost_quoted_at timestamptz,
  cost_quote_expires_at timestamptz,
  cost_approved_at timestamptz,
  cost_approved_by uuid references auth.users(id) on delete restrict,
  requested_by uuid not null references auth.users(id) on delete restrict,
  requested_template_version text not null references control.release_versions(template_version),
  requested_region text not null,
  state text not null default 'REQUESTED'
    check (state in ('REQUESTED','CLAIMED','PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING','AWAITING_ADMIN','ACTIVE','RETRYABLE_FAILED','MANUAL_REVIEW','SUSPENDED')),
  current_step text not null default 'VALIDATE',
  attempt_count integer not null default 0 check (attempt_count >= 0),
  worker_id text,
  lease_token uuid,
  lease_expires_at timestamptz,
  safe_error_code text,
  resource_ref text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((worker_id is null) = (lease_token is null)),
  check ((lease_token is null) = (lease_expires_at is null)),
  check ((cost_quote_amount is null and cost_quote_currency is null and cost_quote_recurrence is null and cost_quoted_at is null and cost_quote_expires_at is null) or
         (cost_quote_amount >= 0 and cost_quote_currency ~ '^[A-Z]{3}$' and cost_quote_recurrence in ('hourly','monthly') and cost_quoted_at is not null and cost_quote_expires_at > cost_quoted_at)),
  check ((cost_approved_at is null) = (cost_approved_by is null))
);

create index provisioning_jobs_claim_idx
  on control.provisioning_jobs (state, created_at)
  where state in ('REQUESTED','RETRYABLE_FAILED');

create table control.provisioning_events (
  id bigint generated always as identity primary key,
  job_id uuid not null references control.provisioning_jobs(id) on delete restrict,
  actor_kind text not null check (actor_kind in ('owner','worker','system')),
  actor_id text,
  from_state text,
  to_state text,
  step text not null,
  outcome text not null check (outcome in ('started','completed','failed','retry','manual_review')),
  safe_error_code text,
  resource_ref text,
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata)='object'),
  created_at timestamptz not null default now()
);
create index provisioning_events_job_time_idx
  on control.provisioning_events (job_id, created_at desc);

create table control.tenant_admin_invitations (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references control.platform_firms(id) on delete restrict,
  email text not null check (email = lower(btrim(email))),
  token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  expires_at timestamptz not null,
  consumed_at timestamptz,
  admin_user_id uuid,
  admin_email_confirmed_at timestamptz,
  bootstrap_completed_at timestamptz,
  revoked_at timestamptz,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  check (expires_at > created_at)
);
create unique index tenant_admin_invitation_one_pending_idx
  on control.tenant_admin_invitations (firm_id)
  where consumed_at is null and revoked_at is null;

create table control.platform_audit_events (
  id bigint generated always as identity primary key,
  actor_user_id uuid references auth.users(id) on delete set null,
  firm_id uuid references control.platform_firms(id) on delete set null,
  action text not null check (char_length(action) between 1 and 100),
  outcome text not null check (outcome in ('success','denied','failed')),
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata)='object'),
  created_at timestamptz not null default now()
);
create index platform_audit_firm_time_idx
  on control.platform_audit_events (firm_id, created_at desc);

-- Control-plane tables are never directly exposed to browser roles.
do $$
declare t record;
begin
  for t in select tablename from pg_tables where schemaname='control' loop
    execute format('alter table control.%I enable row level security', t.tablename);
    execute format('revoke all on table control.%I from public, anon, authenticated', t.tablename);
    execute format('grant all on table control.%I to service_role', t.tablename);
  end loop;
end
$$;

create or replace function control.is_platform_owner()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1 from control.platform_owners po
    where po.user_id = (select auth.uid())
      and coalesce((select auth.jwt()->>'aal'),'aal1') = 'aal2'
  );
$function$;
revoke all on function control.is_platform_owner() from public, anon, authenticated, service_role;
grant execute on function control.is_platform_owner() to postgres, service_role;

create or replace function public.owner_create_firm_request(
  p_name text,
  p_slug text,
  p_admin_email text,
  p_region text,
  p_template_version text,
  p_canonical_origin text,
  p_idempotency_key uuid
)
returns table (firm_id uuid, job_id uuid, canonical_origin text, verification_token text)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_name text := btrim(coalesce(p_name,''));
  v_slug text := lower(btrim(coalesce(p_slug,'')));
  v_email text := lower(btrim(coalesce(p_admin_email,'')));
  v_fingerprint text;
  v_origin text := lower(btrim(coalesce(p_canonical_origin,'')));
  v_origin_token text;
  v_existing control.provisioning_jobs%rowtype;
  v_firm_id uuid;
  v_job_id uuid;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if char_length(v_name) < 2 or char_length(v_name) > 120 then raise exception 'Invalid firm name'; end if;
  if v_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$' then raise exception 'Invalid firm slug'; end if;
  if v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then raise exception 'Invalid administrator email'; end if;
  if p_region is null or btrim(p_region)='' then raise exception 'A project region is required'; end if;
  if v_origin !~ '^https://[^/?#@]+$' then raise exception 'Canonical origin must be an HTTPS origin without path, query, fragment or credentials'; end if;
  if p_idempotency_key is null then raise exception 'An idempotency key is required'; end if;
  if not exists (select 1 from control.release_versions rv where rv.template_version=p_template_version and rv.release_state='approved') then
    raise exception 'The requested template release is not approved';
  end if;
  v_fingerprint := pg_catalog.md5(concat_ws('|',v_name,v_slug,v_email,p_region,p_template_version,v_origin));
  select * into v_existing from control.provisioning_jobs j where j.idempotency_key=p_idempotency_key;
  if found then
    if v_existing.request_fingerprint <> v_fingerprint then raise exception 'Idempotency key was already used for a different request'; end if;
    return query
      select v_existing.firm_id,v_existing.id,o.canonical_origin,o.verification_token
      from control.tenant_origins o where o.firm_id=v_existing.firm_id and o.origin_id='tekgo-primary';
    return;
  end if;
  v_firm_id := gen_random_uuid();
  insert into control.platform_firms(id,name,slug,admin_email,status,created_by)
  values(v_firm_id,v_name,v_slug,v_email,'provisioning',(select auth.uid()));
  insert into control.tenant_licenses(firm_id,plan_code,status)
  values(v_firm_id,'pending','pending');
  v_origin_token := gen_random_uuid()::text;
  insert into control.tenant_origins(firm_id,origin_id,canonical_origin,status,verification_method,verification_token_hash,verification_token)
  values(v_firm_id,'tekgo-primary',v_origin,'pending','dns_txt',
    encode(extensions.digest(convert_to(v_origin_token,'UTF8'),'sha256'),'hex'),v_origin_token);
  insert into control.provisioning_jobs(firm_id,idempotency_key,request_fingerprint,requested_by,requested_template_version,requested_region)
  values(v_firm_id,p_idempotency_key,v_fingerprint,(select auth.uid()),p_template_version,btrim(p_region))
  returning id into v_job_id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,to_state,step,outcome,metadata)
  values(v_job_id,'owner',(select auth.uid())::text,'REQUESTED','VALIDATE','completed',
    jsonb_build_object('firm_slug',v_slug,'template_version',p_template_version,'region',p_region));
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),v_firm_id,'firm.provisioning.requested','success',jsonb_build_object('job_id',v_job_id,'slug',v_slug));
  return query select v_firm_id,v_job_id,v_origin,v_origin_token;
end;
$function$;

create or replace function public.owner_list_platform_firms()
returns table (
  firm_id uuid,
  job_id uuid,
  name text,
  slug text,
  admin_email text,
  canonical_origin text,
  origin_status text,
  firm_status text,
  project_ref text,
  project_status text,
  template_version text,
  license_status text,
  provisioning_state text,
  current_step text,
  attempt_count integer,
  cost_quote_amount numeric(12,2),
  cost_quote_currency text,
  cost_quote_recurrence text,
  cost_quote_reference text,
  cost_quote_expires_at timestamptz,
  cost_approved_at timestamptz,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  return query
  select f.id,pj.id,f.name,f.slug,f.admin_email,o.canonical_origin,o.status,f.status,tp.project_ref,tp.project_status,tp.template_version,
         coalesce(l.status,'pending'),pj.state,pj.current_step,pj.attempt_count,pj.cost_quote_amount,pj.cost_quote_currency,pj.cost_quote_recurrence,pj.cost_quote_reference,pj.cost_quote_expires_at,pj.cost_approved_at,f.created_at
  from control.platform_firms f
  left join control.tenant_projects tp on tp.firm_id=f.id
  left join control.tenant_origins o on o.firm_id=f.id and o.origin_id='tekgo-primary'
  left join control.tenant_licenses l on l.firm_id=f.id
  left join control.provisioning_jobs pj on pj.firm_id=f.id
  order by f.created_at desc;
end;
$function$;


create or replace function public.owner_list_approved_releases()
returns table (
  template_version text,
  manifest_sha256 text,
  minimum_platform_version text,
  published_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  return query
  select rv.template_version,rv.manifest_sha256,rv.minimum_platform_version,rv.published_at
  from control.release_versions rv
  where rv.release_state='approved'
  order by rv.published_at desc nulls last,rv.template_version desc;
end;
$function$;

create or replace function public.owner_set_platform_firm_status(p_firm_id uuid,p_status text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_old text;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('active','suspended') then raise exception 'Invalid firm status'; end if;
  select status into v_old from control.platform_firms where id=p_firm_id for update;
  if not found then raise exception 'Firm not found'; end if;
  if p_status='active' then
    if not exists (
      select 1 from control.tenant_projects tp
      join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
      join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
      join control.tenant_admin_invitations i on i.firm_id=tp.firm_id and i.bootstrap_completed_at is not null and i.consumed_at is not null and i.admin_user_id is not null and i.admin_email_confirmed_at is not null
      where tp.firm_id=p_firm_id and tp.project_status in ('ready','suspended')
    ) then raise exception 'Firm is not eligible for activation'; end if;
  end if;
  update control.platform_firms set status=p_status,updated_at=now() where id=p_firm_id;
  update control.tenant_projects
    set project_status=case when p_status='suspended' then 'suspended' when project_status='suspended' then 'ready' else project_status end,
        updated_at=now()
    where firm_id=p_firm_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'firm.status.changed','success',jsonb_build_object('from',v_old,'to',p_status));
  return true;
end;
$function$;

create or replace function public.tenant_route_lookup(p_canonical_origin text,p_invitation_token text default null)
returns table (
  project_url text,
  publishable_key text,
  canonical_origin text,
  origin_id text,
  template_version text,
  bootstrap_required boolean
)
language sql
stable
security definer
set search_path = ''
as $function$
  select tp.project_url,tp.publishable_key,o.canonical_origin,o.origin_id,tp.template_version,(f.status='provisioning')
  from control.platform_firms f
  join control.tenant_projects tp on tp.firm_id=f.id and tp.project_status='ready'
  join control.tenant_origins o on o.firm_id=f.id and o.status='verified'
  join control.tenant_licenses l on l.firm_id=f.id and l.status in ('trial','active')
  where o.canonical_origin=p_canonical_origin
    and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    and (
      f.status='active'
      or (f.status='provisioning' and p_invitation_token is not null
        and length(p_invitation_token) between 32 and 256
        and exists (
          select 1 from control.tenant_admin_invitations i
          where i.firm_id=f.id
            and i.token_hash=encode(extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256'),'hex')
            and i.expires_at>clock_timestamp() and i.consumed_at is null and i.revoked_at is null
        )
      )
    )
  order by o.verified_at desc
  limit 1;
$function$;


create or replace function public.owner_set_provisioning_cost_quote(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text,p_reference text,p_expires_at timestamptz
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_amount is null or p_amount<0 then raise exception 'Invalid infrastructure cost quote'; end if;
  if p_currency !~ '^[A-Z]{3}$' then raise exception 'Currency must be a three-letter uppercase code'; end if;
  if p_recurrence is null or p_recurrence not in ('hourly','monthly') then raise exception 'Cost recurrence must be hourly or monthly'; end if;
  if p_reference is null or char_length(btrim(p_reference))<3 or char_length(btrim(p_reference))>160 then raise exception 'Quote reference is required'; end if;
  if p_expires_at<=now() or p_expires_at>now()+interval '48 hours' then raise exception 'Quote expiry must be within 48 hours'; end if;
  update control.provisioning_jobs
  set cost_quote_amount=p_amount,cost_quote_currency=p_currency,cost_quote_recurrence=p_recurrence,cost_quote_reference=btrim(p_reference),
      cost_quoted_at=now(),cost_quote_expires_at=p_expires_at,
      cost_approved_at=case when p_amount=0 then now() else null end,
      cost_approved_by=case when p_amount=0 then (select auth.uid()) else null end,
      updated_at=now()
  where id=p_job_id and state in ('REQUESTED','RETRYABLE_FAILED') and resource_ref is null;
  if not found then raise exception 'Provisioning job cannot accept a cost quote in its current state'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  select (select auth.uid()),j.firm_id,'provisioning.cost_quoted','success',
    jsonb_build_object('job_id',j.id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',btrim(p_reference),'auto_approved',p_amount=0)
  from control.provisioning_jobs j where j.id=p_job_id;
  return true;
end;
$function$;

create or replace function public.owner_approve_provisioning_cost(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  select * into v_job from control.provisioning_jobs where id=p_job_id for update;
  if not found then raise exception 'Provisioning job not found'; end if;
  if v_job.cost_quoted_at is null or v_job.cost_quote_expires_at<=now() then raise exception 'Infrastructure cost quote is missing or expired'; end if;
  if p_amount is null or p_currency is null or p_recurrence is null or v_job.cost_quote_amount<>p_amount or v_job.cost_quote_currency<>p_currency or v_job.cost_quote_recurrence<>p_recurrence then raise exception 'Approval does not match the current cost quote'; end if;
  if v_job.state not in ('REQUESTED','RETRYABLE_FAILED') or v_job.resource_ref is not null then raise exception 'Provisioning has already started'; end if;
  if v_job.cost_quote_amount=0 then return true; end if;
  update control.provisioning_jobs set cost_approved_at=now(),cost_approved_by=(select auth.uid()),updated_at=now() where id=p_job_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),v_job.firm_id,'provisioning.cost_approved','success',
    jsonb_build_object('job_id',p_job_id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',v_job.cost_quote_reference));
  return true;
end;
$function$;

create or replace function public.claim_provisioning_job(p_worker_id text,p_lease_seconds integer default 180)
returns table (
  job_id uuid,firm_id uuid,admin_email text,project_region text,template_version text,
  lease_token uuid,attempt_count integer
)
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype; v_token uuid;
begin
  if p_worker_id is null or btrim(p_worker_id)='' then raise exception 'Worker ID required'; end if;
  if p_lease_seconds < 30 or p_lease_seconds > 900 then raise exception 'Lease duration out of range'; end if;
  select * into v_job
  from control.provisioning_jobs j
  where j.state in ('REQUESTED','RETRYABLE_FAILED','CLAIMED','PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING')
    and j.cost_quoted_at is not null
    and j.cost_quote_expires_at > clock_timestamp()
    and (j.cost_quote_amount=0 or (j.cost_approved_at is not null and j.cost_approved_by is not null))
    and exists (select 1 from control.tenant_licenses l where l.firm_id=j.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=clock_timestamp()) and (l.ends_at is null or l.ends_at>clock_timestamp()))
    and (j.lease_expires_at is null or j.lease_expires_at < clock_timestamp())
  order by j.created_at
  for update skip locked
  limit 1;
  if not found then return; end if;
  v_token := gen_random_uuid();
  update control.provisioning_jobs
  set state='CLAIMED',worker_id=p_worker_id,lease_token=v_token,
      lease_expires_at=clock_timestamp()+make_interval(secs=>p_lease_seconds),
      attempt_count=attempt_count+1,updated_at=clock_timestamp()
  where id=v_job.id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome)
  values(v_job.id,'worker',p_worker_id,v_job.state,'CLAIMED',v_job.current_step,'started');
  return query
  select v_job.id,v_job.firm_id,f.admin_email,v_job.requested_region,
         v_job.requested_template_version,v_token,v_job.attempt_count+1
  from control.platform_firms f where f.id=v_job.firm_id;
end;
$function$;

create or replace function public.record_provisioning_step(
  p_job_id uuid,
  p_worker_id text,
  p_lease_token uuid,
  p_expected_state text,
  p_new_state text,
  p_step text,
  p_safe_error_code text default null,
  p_resource_ref text default null,
  p_metadata jsonb default '{}'::jsonb
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_firm_id uuid; v_changed integer; v_outcome text;
begin
  if p_new_state not in ('PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING','AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then
    raise exception 'Invalid provisioning state transition';
  end if;
  if jsonb_typeof(coalesce(p_metadata,'{}'::jsonb)) <> 'object' then raise exception 'Metadata must be an object'; end if;
  if p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then
    null;
  elsif not (
    (p_expected_state='CLAIMED' and p_new_state='PROJECT_CREATING') or
    (p_expected_state='PROJECT_CREATING' and p_new_state='PROJECT_READY') or
    (p_expected_state='PROJECT_READY' and p_new_state='TEMPLATE_INSTALLING') or
    (p_expected_state='TEMPLATE_INSTALLING' and p_new_state='CONFIGURING') or
    (p_expected_state='CONFIGURING' and p_new_state='VERIFYING') or
    (p_expected_state='VERIFYING' and p_new_state='AWAITING_ADMIN')
  ) then
    raise exception 'Invalid provisioning state transition';
  end if;

  if exists (select 1 from jsonb_object_keys(coalesce(p_metadata,'{}'::jsonb)) as key_row(key_name) where lower(key_name) ~ '(secret|password|token|credential|api_key|service_role)') then raise exception 'Sensitive values are not permitted in provisioning metadata'; end if;
  if p_safe_error_code is not null and p_safe_error_code !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid safe error code'; end if;
  if p_step is null or p_step !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid provisioning step'; end if;
  if p_new_state='AWAITING_ADMIN' and not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=(select j.firm_id from control.provisioning_jobs j where j.id=p_job_id)
      and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.provisioning_jobs
  set state=p_new_state,current_step=p_step,safe_error_code=p_safe_error_code,
      resource_ref=p_resource_ref,updated_at=clock_timestamp(),
      worker_id=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else worker_id end,
      lease_token=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_token end,
      lease_expires_at=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_expires_at end
  where id=p_job_id and worker_id=p_worker_id and lease_token=p_lease_token
    and lease_expires_at > clock_timestamp() and state=p_expected_state
  returning firm_id into v_firm_id;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then return false; end if;
  v_outcome := case when p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then 'failed' else 'completed' end;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,safe_error_code,resource_ref,metadata)
  values(p_job_id,'worker',p_worker_id,p_expected_state,p_new_state,p_step,v_outcome,p_safe_error_code,p_resource_ref,coalesce(p_metadata,'{}'::jsonb));
  if p_new_state='MANUAL_REVIEW' then
    update control.platform_firms set status='failed',updated_at=now() where id=v_firm_id;
  end if;
  return true;
end;
$function$;

create or replace function public.owner_set_tenant_license(
  p_firm_id uuid,p_plan_code text,p_status text,p_ends_at timestamptz default null
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('pending','trial','active','past_due','cancelled','suspended') then raise exception 'Invalid license status'; end if;
  if p_plan_code is null or btrim(p_plan_code)='' then raise exception 'Plan code required'; end if;
  update control.tenant_licenses set plan_code=btrim(p_plan_code),status=p_status,ends_at=p_ends_at,updated_at=now() where firm_id=p_firm_id;
  if not found then raise exception 'Firm license not found'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'license.updated','success',jsonb_build_object('plan',p_plan_code,'status',p_status,'ends_at',p_ends_at));
  return true;
end;
$function$;


create or replace function public.mark_tenant_origin_verified(
  p_firm_id uuid,p_origin_id text,p_verification_token text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if p_verification_token is null or length(p_verification_token)<32 or length(p_verification_token)>256 then return false; end if;
  update control.tenant_origins
  set status='verified',verified_at=clock_timestamp(),verification_token=null,verification_token_hash=null
  where firm_id=p_firm_id and origin_id=p_origin_id and status='pending'
    and verification_token_hash=encode(extensions.digest(convert_to(p_verification_token,'UTF8'),'sha256'),'hex');
  if found then
    insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
    values(null,p_firm_id,'tenant.origin_verified','success',
      jsonb_build_object('origin_id',p_origin_id,'canonical_origin',
        (select canonical_origin from control.tenant_origins where firm_id=p_firm_id and origin_id=p_origin_id)));
    return true;
  end if;
  return exists(select 1 from control.tenant_origins
    where firm_id=p_firm_id and origin_id=p_origin_id and status='verified' and verified_at is not null);
end;
$function$;

create or replace function public.create_tenant_admin_invitation(
  p_firm_id uuid,p_email text,p_token_hash text,p_expires_at timestamptz
)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare v_created_by uuid; v_invitation_id uuid;
begin
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then raise exception 'Invalid invitation token hash'; end if;
  if p_expires_at <= now() or p_expires_at > now()+interval '7 days' then raise exception 'Invitation expiry is outside the allowed window'; end if;
  select j.requested_by into v_created_by from control.provisioning_jobs j where j.firm_id=p_firm_id and j.state='AWAITING_ADMIN';
  if v_created_by is null then raise exception 'Firm is not awaiting its first administrator'; end if;
  if lower(btrim(p_email)) <> (select f.admin_email from control.platform_firms f where f.id=p_firm_id) then raise exception 'Invitation email does not match the designated administrator'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=p_firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.tenant_admin_invitations set revoked_at=now()
  where firm_id=p_firm_id and consumed_at is null and revoked_at is null and expires_at<=now();
  insert into control.tenant_admin_invitations(firm_id,email,token_hash,expires_at,created_by)
  values(p_firm_id,lower(btrim(p_email)),p_token_hash,p_expires_at,v_created_by)
  returning id into v_invitation_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values(v_created_by,p_firm_id,'tenant.admin_invited','success',jsonb_build_object('invitation_id',v_invitation_id,'email',lower(btrim(p_email))));
  return v_invitation_id;
end;
$function$;

create or replace function public.confirm_tenant_admin_bootstrap(
  p_invitation_id uuid,p_token_hash text,p_admin_user_id uuid,p_confirmed_email text,p_email_confirmed_at timestamptz
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare v_inv control.tenant_admin_invitations%rowtype; v_job_id uuid;
begin
  select * into v_inv from control.tenant_admin_invitations where id=p_invitation_id for update;
  if not found then raise exception 'Invitation not found'; end if;
  if v_inv.consumed_at is not null then return coalesce(v_inv.admin_user_id=p_admin_user_id and v_inv.bootstrap_completed_at is not null,false); end if;
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' or v_inv.revoked_at is not null or v_inv.expires_at<=now() or v_inv.token_hash<>p_token_hash then raise exception 'Invitation is invalid or expired'; end if;
  if p_admin_user_id is null or p_email_confirmed_at is null then raise exception 'Verified tenant administrator is required'; end if;
  if lower(btrim(coalesce(p_confirmed_email,''))) <> v_inv.email then raise exception 'Verified Auth email does not match the invitation'; end if;
  if p_email_confirmed_at > now() or p_email_confirmed_at < v_inv.created_at then raise exception 'Invalid email verification timestamp'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    where tp.firm_id=v_inv.firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant project or origin is not ready'; end if;
  select id into v_job_id from control.provisioning_jobs where firm_id=v_inv.firm_id and state='AWAITING_ADMIN' for update;
  if v_job_id is null then raise exception 'Tenant is not awaiting first-admin bootstrap'; end if;
  update control.tenant_admin_invitations set consumed_at=now(),admin_user_id=p_admin_user_id,admin_email_confirmed_at=p_email_confirmed_at,bootstrap_completed_at=now() where id=p_invitation_id;
  update control.provisioning_jobs set state='ACTIVE',current_step='FIRST_ADMIN_BOOTSTRAPPED',updated_at=now() where id=v_job_id;
  update control.platform_firms set status='active',updated_at=now() where id=v_inv.firm_id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,metadata)
  values(v_job_id,'system','tenant-bootstrap','AWAITING_ADMIN','ACTIVE','FIRST_ADMIN_BOOTSTRAPPED','completed',jsonb_build_object('invitation_id',p_invitation_id,'tenant_admin_user_id',p_admin_user_id));
  insert into control.platform_audit_events(firm_id,action,outcome,metadata)
  values(v_inv.firm_id,'tenant.first_admin_bootstrapped','success',jsonb_build_object('invitation_id',p_invitation_id));
  return true;
end;
$function$;

-- The central control-plane worker is trusted only through service_role RPC grants.
revoke all on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) from public,anon,authenticated,service_role;
revoke all on function public.owner_list_platform_firms() from public,anon,authenticated,service_role;
revoke all on function public.owner_list_approved_releases() from public,anon,authenticated,service_role;
revoke all on function public.owner_set_platform_firm_status(uuid,text) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_tenant_license(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) from public,anon,authenticated,service_role;
revoke all on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.mark_tenant_origin_verified(uuid,text,text) from public,anon,authenticated,service_role;
revoke all on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.tenant_route_lookup(text,text) from public,anon,authenticated,service_role;
revoke all on function public.claim_provisioning_job(text,integer) from public,anon,authenticated,service_role;
revoke all on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) from public,anon,authenticated,service_role;

grant execute on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) to authenticated;
grant execute on function public.owner_list_platform_firms() to authenticated;
grant execute on function public.owner_list_approved_releases() to authenticated;
grant execute on function public.owner_set_platform_firm_status(uuid,text) to authenticated;
grant execute on function public.owner_set_tenant_license(uuid,text,text,timestamptz) to authenticated;
grant execute on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) to authenticated;
grant execute on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) to authenticated;
grant execute on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) to service_role;
grant execute on function public.mark_tenant_origin_verified(uuid,text,text) to service_role;
grant execute on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) to service_role;
grant execute on function public.tenant_route_lookup(text,text) to anon,authenticated;
grant execute on function public.claim_provisioning_job(text,integer) to service_role;
grant execute on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) to service_role;

commit;
 or p_bundle_sha256 !~ '^[0-9a-f]{64}
returns table (
  template_version text,
  manifest_sha256 text,
  minimum_platform_version text,
  published_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  return query
  select rv.template_version,rv.manifest_sha256,rv.minimum_platform_version,rv.published_at
  from control.release_versions rv
  where rv.release_state='approved'
  order by rv.published_at desc nulls last,rv.template_version desc;
end;
$function$;

create or replace function public.owner_set_platform_firm_status(p_firm_id uuid,p_status text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_old text;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('active','suspended') then raise exception 'Invalid firm status'; end if;
  select status into v_old from control.platform_firms where id=p_firm_id for update;
  if not found then raise exception 'Firm not found'; end if;
  if p_status='active' then
    if not exists (
      select 1 from control.tenant_projects tp
      join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
      join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
      join control.tenant_admin_invitations i on i.firm_id=tp.firm_id and i.bootstrap_completed_at is not null and i.consumed_at is not null and i.admin_user_id is not null and i.admin_email_confirmed_at is not null
      where tp.firm_id=p_firm_id and tp.project_status in ('ready','suspended')
    ) then raise exception 'Firm is not eligible for activation'; end if;
  end if;
  update control.platform_firms set status=p_status,updated_at=now() where id=p_firm_id;
  update control.tenant_projects
    set project_status=case when p_status='suspended' then 'suspended' when project_status='suspended' then 'ready' else project_status end,
        updated_at=now()
    where firm_id=p_firm_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'firm.status.changed','success',jsonb_build_object('from',v_old,'to',p_status));
  return true;
end;
$function$;

create or replace function public.tenant_route_lookup(p_canonical_origin text,p_invitation_token text default null)
returns table (
  project_url text,
  publishable_key text,
  canonical_origin text,
  origin_id text,
  template_version text,
  bootstrap_required boolean
)
language sql
stable
security definer
set search_path = ''
as $function$
  select tp.project_url,tp.publishable_key,o.canonical_origin,o.origin_id,tp.template_version,(f.status='provisioning')
  from control.platform_firms f
  join control.tenant_projects tp on tp.firm_id=f.id and tp.project_status='ready'
  join control.tenant_origins o on o.firm_id=f.id and o.status='verified'
  join control.tenant_licenses l on l.firm_id=f.id and l.status in ('trial','active')
  where o.canonical_origin=p_canonical_origin
    and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    and (
      f.status='active'
      or (f.status='provisioning' and p_invitation_token is not null
        and length(p_invitation_token) between 32 and 256
        and exists (
          select 1 from control.tenant_admin_invitations i
          where i.firm_id=f.id
            and i.token_hash=encode(extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256'),'hex')
            and i.expires_at>clock_timestamp() and i.consumed_at is null and i.revoked_at is null
        )
      )
    )
  order by o.verified_at desc
  limit 1;
$function$;


create or replace function public.owner_set_provisioning_cost_quote(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text,p_reference text,p_expires_at timestamptz
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_amount is null or p_amount<0 then raise exception 'Invalid infrastructure cost quote'; end if;
  if p_currency !~ '^[A-Z]{3}$' then raise exception 'Currency must be a three-letter uppercase code'; end if;
  if p_recurrence is null or p_recurrence not in ('hourly','monthly') then raise exception 'Cost recurrence must be hourly or monthly'; end if;
  if p_reference is null or char_length(btrim(p_reference))<3 or char_length(btrim(p_reference))>160 then raise exception 'Quote reference is required'; end if;
  if p_expires_at<=now() or p_expires_at>now()+interval '48 hours' then raise exception 'Quote expiry must be within 48 hours'; end if;
  update control.provisioning_jobs
  set cost_quote_amount=p_amount,cost_quote_currency=p_currency,cost_quote_recurrence=p_recurrence,cost_quote_reference=btrim(p_reference),
      cost_quoted_at=now(),cost_quote_expires_at=p_expires_at,
      cost_approved_at=case when p_amount=0 then now() else null end,
      cost_approved_by=case when p_amount=0 then (select auth.uid()) else null end,
      updated_at=now()
  where id=p_job_id and state in ('REQUESTED','RETRYABLE_FAILED') and resource_ref is null;
  if not found then raise exception 'Provisioning job cannot accept a cost quote in its current state'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  select (select auth.uid()),j.firm_id,'provisioning.cost_quoted','success',
    jsonb_build_object('job_id',j.id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',btrim(p_reference),'auto_approved',p_amount=0)
  from control.provisioning_jobs j where j.id=p_job_id;
  return true;
end;
$function$;

create or replace function public.owner_approve_provisioning_cost(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  select * into v_job from control.provisioning_jobs where id=p_job_id for update;
  if not found then raise exception 'Provisioning job not found'; end if;
  if v_job.cost_quoted_at is null or v_job.cost_quote_expires_at<=now() then raise exception 'Infrastructure cost quote is missing or expired'; end if;
  if p_amount is null or p_currency is null or p_recurrence is null or v_job.cost_quote_amount<>p_amount or v_job.cost_quote_currency<>p_currency or v_job.cost_quote_recurrence<>p_recurrence then raise exception 'Approval does not match the current cost quote'; end if;
  if v_job.state not in ('REQUESTED','RETRYABLE_FAILED') or v_job.resource_ref is not null then raise exception 'Provisioning has already started'; end if;
  if v_job.cost_quote_amount=0 then return true; end if;
  update control.provisioning_jobs set cost_approved_at=now(),cost_approved_by=(select auth.uid()),updated_at=now() where id=p_job_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),v_job.firm_id,'provisioning.cost_approved','success',
    jsonb_build_object('job_id',p_job_id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',v_job.cost_quote_reference));
  return true;
end;
$function$;

create or replace function public.claim_provisioning_job(p_worker_id text,p_lease_seconds integer default 180)
returns table (
  job_id uuid,firm_id uuid,admin_email text,project_region text,template_version text,
  lease_token uuid,attempt_count integer
)
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype; v_token uuid;
begin
  if p_worker_id is null or btrim(p_worker_id)='' then raise exception 'Worker ID required'; end if;
  if p_lease_seconds < 30 or p_lease_seconds > 900 then raise exception 'Lease duration out of range'; end if;
  select * into v_job
  from control.provisioning_jobs j
  where j.state in ('REQUESTED','RETRYABLE_FAILED','CLAIMED','PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING')
    and j.cost_quoted_at is not null
    and j.cost_quote_expires_at > clock_timestamp()
    and (j.cost_quote_amount=0 or (j.cost_approved_at is not null and j.cost_approved_by is not null))
    and exists (select 1 from control.tenant_licenses l where l.firm_id=j.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=clock_timestamp()) and (l.ends_at is null or l.ends_at>clock_timestamp()))
    and (j.lease_expires_at is null or j.lease_expires_at < clock_timestamp())
  order by j.created_at
  for update skip locked
  limit 1;
  if not found then return; end if;
  v_token := gen_random_uuid();
  update control.provisioning_jobs
  set state='CLAIMED',worker_id=p_worker_id,lease_token=v_token,
      lease_expires_at=clock_timestamp()+make_interval(secs=>p_lease_seconds),
      attempt_count=attempt_count+1,updated_at=clock_timestamp()
  where id=v_job.id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome)
  values(v_job.id,'worker',p_worker_id,v_job.state,'CLAIMED',v_job.current_step,'started');
  return query
  select v_job.id,v_job.firm_id,f.admin_email,v_job.requested_region,
         v_job.requested_template_version,v_token,v_job.attempt_count+1
  from control.platform_firms f where f.id=v_job.firm_id;
end;
$function$;

create or replace function public.record_provisioning_step(
  p_job_id uuid,
  p_worker_id text,
  p_lease_token uuid,
  p_expected_state text,
  p_new_state text,
  p_step text,
  p_safe_error_code text default null,
  p_resource_ref text default null,
  p_metadata jsonb default '{}'::jsonb
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_firm_id uuid; v_changed integer; v_outcome text;
begin
  if p_new_state not in ('PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING','AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then
    raise exception 'Invalid provisioning state transition';
  end if;
  if jsonb_typeof(coalesce(p_metadata,'{}'::jsonb)) <> 'object' then raise exception 'Metadata must be an object'; end if;
  if p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then
    null;
  elsif not (
    (p_expected_state='CLAIMED' and p_new_state='PROJECT_CREATING') or
    (p_expected_state='PROJECT_CREATING' and p_new_state='PROJECT_READY') or
    (p_expected_state='PROJECT_READY' and p_new_state='TEMPLATE_INSTALLING') or
    (p_expected_state='TEMPLATE_INSTALLING' and p_new_state='CONFIGURING') or
    (p_expected_state='CONFIGURING' and p_new_state='VERIFYING') or
    (p_expected_state='VERIFYING' and p_new_state='AWAITING_ADMIN')
  ) then
    raise exception 'Invalid provisioning state transition';
  end if;

  if exists (select 1 from jsonb_object_keys(coalesce(p_metadata,'{}'::jsonb)) as key_row(key_name) where lower(key_name) ~ '(secret|password|token|credential|api_key|service_role)') then raise exception 'Sensitive values are not permitted in provisioning metadata'; end if;
  if p_safe_error_code is not null and p_safe_error_code !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid safe error code'; end if;
  if p_step is null or p_step !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid provisioning step'; end if;
  if p_new_state='AWAITING_ADMIN' and not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=(select j.firm_id from control.provisioning_jobs j where j.id=p_job_id)
      and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.provisioning_jobs
  set state=p_new_state,current_step=p_step,safe_error_code=p_safe_error_code,
      resource_ref=p_resource_ref,updated_at=clock_timestamp(),
      worker_id=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else worker_id end,
      lease_token=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_token end,
      lease_expires_at=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_expires_at end
  where id=p_job_id and worker_id=p_worker_id and lease_token=p_lease_token
    and lease_expires_at > clock_timestamp() and state=p_expected_state
  returning firm_id into v_firm_id;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then return false; end if;
  v_outcome := case when p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then 'failed' else 'completed' end;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,safe_error_code,resource_ref,metadata)
  values(p_job_id,'worker',p_worker_id,p_expected_state,p_new_state,p_step,v_outcome,p_safe_error_code,p_resource_ref,coalesce(p_metadata,'{}'::jsonb));
  if p_new_state='MANUAL_REVIEW' then
    update control.platform_firms set status='failed',updated_at=now() where id=v_firm_id;
  end if;
  return true;
end;
$function$;

create or replace function public.owner_set_tenant_license(
  p_firm_id uuid,p_plan_code text,p_status text,p_ends_at timestamptz default null
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('pending','trial','active','past_due','cancelled','suspended') then raise exception 'Invalid license status'; end if;
  if p_plan_code is null or btrim(p_plan_code)='' then raise exception 'Plan code required'; end if;
  update control.tenant_licenses set plan_code=btrim(p_plan_code),status=p_status,ends_at=p_ends_at,updated_at=now() where firm_id=p_firm_id;
  if not found then raise exception 'Firm license not found'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'license.updated','success',jsonb_build_object('plan',p_plan_code,'status',p_status,'ends_at',p_ends_at));
  return true;
end;
$function$;


create or replace function public.mark_tenant_origin_verified(
  p_firm_id uuid,p_origin_id text,p_verification_token text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if p_verification_token is null or length(p_verification_token)<32 or length(p_verification_token)>256 then return false; end if;
  update control.tenant_origins
  set status='verified',verified_at=clock_timestamp(),verification_token=null,verification_token_hash=null
  where firm_id=p_firm_id and origin_id=p_origin_id and status='pending'
    and verification_token_hash=encode(extensions.digest(convert_to(p_verification_token,'UTF8'),'sha256'),'hex');
  if found then
    insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
    values(null,p_firm_id,'tenant.origin_verified','success',
      jsonb_build_object('origin_id',p_origin_id,'canonical_origin',
        (select canonical_origin from control.tenant_origins where firm_id=p_firm_id and origin_id=p_origin_id)));
    return true;
  end if;
  return exists(select 1 from control.tenant_origins
    where firm_id=p_firm_id and origin_id=p_origin_id and status='verified' and verified_at is not null);
end;
$function$;

create or replace function public.create_tenant_admin_invitation(
  p_firm_id uuid,p_email text,p_token_hash text,p_expires_at timestamptz
)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare v_created_by uuid; v_invitation_id uuid;
begin
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then raise exception 'Invalid invitation token hash'; end if;
  if p_expires_at <= now() or p_expires_at > now()+interval '7 days' then raise exception 'Invitation expiry is outside the allowed window'; end if;
  select j.requested_by into v_created_by from control.provisioning_jobs j where j.firm_id=p_firm_id and j.state='AWAITING_ADMIN';
  if v_created_by is null then raise exception 'Firm is not awaiting its first administrator'; end if;
  if lower(btrim(p_email)) <> (select f.admin_email from control.platform_firms f where f.id=p_firm_id) then raise exception 'Invitation email does not match the designated administrator'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=p_firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.tenant_admin_invitations set revoked_at=now()
  where firm_id=p_firm_id and consumed_at is null and revoked_at is null and expires_at<=now();
  insert into control.tenant_admin_invitations(firm_id,email,token_hash,expires_at,created_by)
  values(p_firm_id,lower(btrim(p_email)),p_token_hash,p_expires_at,v_created_by)
  returning id into v_invitation_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values(v_created_by,p_firm_id,'tenant.admin_invited','success',jsonb_build_object('invitation_id',v_invitation_id,'email',lower(btrim(p_email))));
  return v_invitation_id;
end;
$function$;

create or replace function public.confirm_tenant_admin_bootstrap(
  p_invitation_id uuid,p_token_hash text,p_admin_user_id uuid,p_confirmed_email text,p_email_confirmed_at timestamptz
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare v_inv control.tenant_admin_invitations%rowtype; v_job_id uuid;
begin
  select * into v_inv from control.tenant_admin_invitations where id=p_invitation_id for update;
  if not found then raise exception 'Invitation not found'; end if;
  if v_inv.consumed_at is not null then return coalesce(v_inv.admin_user_id=p_admin_user_id and v_inv.bootstrap_completed_at is not null,false); end if;
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' or v_inv.revoked_at is not null or v_inv.expires_at<=now() or v_inv.token_hash<>p_token_hash then raise exception 'Invitation is invalid or expired'; end if;
  if p_admin_user_id is null or p_email_confirmed_at is null then raise exception 'Verified tenant administrator is required'; end if;
  if lower(btrim(coalesce(p_confirmed_email,''))) <> v_inv.email then raise exception 'Verified Auth email does not match the invitation'; end if;
  if p_email_confirmed_at > now() or p_email_confirmed_at < v_inv.created_at then raise exception 'Invalid email verification timestamp'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    where tp.firm_id=v_inv.firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant project or origin is not ready'; end if;
  select id into v_job_id from control.provisioning_jobs where firm_id=v_inv.firm_id and state='AWAITING_ADMIN' for update;
  if v_job_id is null then raise exception 'Tenant is not awaiting first-admin bootstrap'; end if;
  update control.tenant_admin_invitations set consumed_at=now(),admin_user_id=p_admin_user_id,admin_email_confirmed_at=p_email_confirmed_at,bootstrap_completed_at=now() where id=p_invitation_id;
  update control.provisioning_jobs set state='ACTIVE',current_step='FIRST_ADMIN_BOOTSTRAPPED',updated_at=now() where id=v_job_id;
  update control.platform_firms set status='active',updated_at=now() where id=v_inv.firm_id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,metadata)
  values(v_job_id,'system','tenant-bootstrap','AWAITING_ADMIN','ACTIVE','FIRST_ADMIN_BOOTSTRAPPED','completed',jsonb_build_object('invitation_id',p_invitation_id,'tenant_admin_user_id',p_admin_user_id));
  insert into control.platform_audit_events(firm_id,action,outcome,metadata)
  values(v_inv.firm_id,'tenant.first_admin_bootstrapped','success',jsonb_build_object('invitation_id',p_invitation_id));
  return true;
end;
$function$;

-- The central control-plane worker is trusted only through service_role RPC grants.
revoke all on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) from public,anon,authenticated,service_role;
revoke all on function public.owner_list_platform_firms() from public,anon,authenticated,service_role;
revoke all on function public.owner_list_approved_releases() from public,anon,authenticated,service_role;
revoke all on function public.owner_set_platform_firm_status(uuid,text) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_tenant_license(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) from public,anon,authenticated,service_role;
revoke all on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.mark_tenant_origin_verified(uuid,text,text) from public,anon,authenticated,service_role;
revoke all on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.tenant_route_lookup(text,text) from public,anon,authenticated,service_role;
revoke all on function public.claim_provisioning_job(text,integer) from public,anon,authenticated,service_role;
revoke all on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) from public,anon,authenticated,service_role;

grant execute on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) to authenticated;
grant execute on function public.owner_list_platform_firms() to authenticated;
grant execute on function public.owner_list_approved_releases() to authenticated;
grant execute on function public.owner_set_platform_firm_status(uuid,text) to authenticated;
grant execute on function public.owner_set_tenant_license(uuid,text,text,timestamptz) to authenticated;
grant execute on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) to authenticated;
grant execute on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) to authenticated;
grant execute on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) to service_role;
grant execute on function public.mark_tenant_origin_verified(uuid,text,text) to service_role;
grant execute on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) to service_role;
grant execute on function public.tenant_route_lookup(text,text) to anon,authenticated;
grant execute on function public.claim_provisioning_job(text,integer) to service_role;
grant execute on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) to service_role;

commit;
 and canonical_origin=lower(canonical_origin)),
  check ((verification_token is null) = (verification_token_hash is null)),
  check (status <> 'pending' or verification_token_hash is not null),
  check (status <> 'verified' or (verified_at is not null and verification_token_hash is null)),
  unique (firm_id, origin_id)
);

create table control.tenant_licenses (
  firm_id uuid primary key references control.platform_firms(id) on delete restrict,
  plan_code text not null,
  status text not null default 'pending'
    check (status in ('pending','trial','active','past_due','cancelled','suspended')),
  starts_at timestamptz,
  ends_at timestamptz,
  updated_at timestamptz not null default now()
);

create table control.release_versions (
  template_version text primary key,
  manifest_sha256 text not null check (manifest_sha256 ~ '^[0-9a-f]{64}$'),
  release_state text not null default 'draft'
    check (release_state in ('draft','testing','approved','retired')),
  minimum_platform_version text not null,
  published_at timestamptz,
  created_at timestamptz not null default now()
);

create table control.provisioning_jobs (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null unique references control.platform_firms(id) on delete restrict,
  idempotency_key uuid not null unique,
  request_fingerprint text not null,
  cost_quote_amount numeric(12,2),
  cost_quote_currency text,
  cost_quote_recurrence text,
  cost_quote_reference text,
  cost_quoted_at timestamptz,
  cost_quote_expires_at timestamptz,
  cost_approved_at timestamptz,
  cost_approved_by uuid references auth.users(id) on delete restrict,
  requested_by uuid not null references auth.users(id) on delete restrict,
  requested_template_version text not null references control.release_versions(template_version),
  requested_region text not null,
  state text not null default 'REQUESTED'
    check (state in ('REQUESTED','CLAIMED','PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING','AWAITING_ADMIN','ACTIVE','RETRYABLE_FAILED','MANUAL_REVIEW','SUSPENDED')),
  current_step text not null default 'VALIDATE',
  attempt_count integer not null default 0 check (attempt_count >= 0),
  worker_id text,
  lease_token uuid,
  lease_expires_at timestamptz,
  safe_error_code text,
  resource_ref text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((worker_id is null) = (lease_token is null)),
  check ((lease_token is null) = (lease_expires_at is null)),
  check ((cost_quote_amount is null and cost_quote_currency is null and cost_quote_recurrence is null and cost_quoted_at is null and cost_quote_expires_at is null) or
         (cost_quote_amount >= 0 and cost_quote_currency ~ '^[A-Z]{3}$' and cost_quote_recurrence in ('hourly','monthly') and cost_quoted_at is not null and cost_quote_expires_at > cost_quoted_at)),
  check ((cost_approved_at is null) = (cost_approved_by is null))
);

create index provisioning_jobs_claim_idx
  on control.provisioning_jobs (state, created_at)
  where state in ('REQUESTED','RETRYABLE_FAILED');

create table control.provisioning_events (
  id bigint generated always as identity primary key,
  job_id uuid not null references control.provisioning_jobs(id) on delete restrict,
  actor_kind text not null check (actor_kind in ('owner','worker','system')),
  actor_id text,
  from_state text,
  to_state text,
  step text not null,
  outcome text not null check (outcome in ('started','completed','failed','retry','manual_review')),
  safe_error_code text,
  resource_ref text,
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata)='object'),
  created_at timestamptz not null default now()
);
create index provisioning_events_job_time_idx
  on control.provisioning_events (job_id, created_at desc);

create table control.tenant_admin_invitations (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references control.platform_firms(id) on delete restrict,
  email text not null check (email = lower(btrim(email))),
  token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  expires_at timestamptz not null,
  consumed_at timestamptz,
  admin_user_id uuid,
  admin_email_confirmed_at timestamptz,
  bootstrap_completed_at timestamptz,
  revoked_at timestamptz,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  check (expires_at > created_at)
);
create unique index tenant_admin_invitation_one_pending_idx
  on control.tenant_admin_invitations (firm_id)
  where consumed_at is null and revoked_at is null;

create table control.platform_audit_events (
  id bigint generated always as identity primary key,
  actor_user_id uuid references auth.users(id) on delete set null,
  firm_id uuid references control.platform_firms(id) on delete set null,
  action text not null check (char_length(action) between 1 and 100),
  outcome text not null check (outcome in ('success','denied','failed')),
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata)='object'),
  created_at timestamptz not null default now()
);
create index platform_audit_firm_time_idx
  on control.platform_audit_events (firm_id, created_at desc);

-- Control-plane tables are never directly exposed to browser roles.
do $$
declare t record;
begin
  for t in select tablename from pg_tables where schemaname='control' loop
    execute format('alter table control.%I enable row level security', t.tablename);
    execute format('revoke all on table control.%I from public, anon, authenticated', t.tablename);
    execute format('grant all on table control.%I to service_role', t.tablename);
  end loop;
end
$$;

create or replace function control.is_platform_owner()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1 from control.platform_owners po
    where po.user_id = (select auth.uid())
      and coalesce((select auth.jwt()->>'aal'),'aal1') = 'aal2'
  );
$function$;
revoke all on function control.is_platform_owner() from public, anon, authenticated, service_role;
grant execute on function control.is_platform_owner() to postgres, service_role;

create or replace function public.owner_create_firm_request(
  p_name text,
  p_slug text,
  p_admin_email text,
  p_region text,
  p_template_version text,
  p_canonical_origin text,
  p_idempotency_key uuid
)
returns table (firm_id uuid, job_id uuid, canonical_origin text, verification_token text)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_name text := btrim(coalesce(p_name,''));
  v_slug text := lower(btrim(coalesce(p_slug,'')));
  v_email text := lower(btrim(coalesce(p_admin_email,'')));
  v_fingerprint text;
  v_origin text := lower(btrim(coalesce(p_canonical_origin,'')));
  v_origin_token text;
  v_existing control.provisioning_jobs%rowtype;
  v_firm_id uuid;
  v_job_id uuid;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if char_length(v_name) < 2 or char_length(v_name) > 120 then raise exception 'Invalid firm name'; end if;
  if v_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$' then raise exception 'Invalid firm slug'; end if;
  if v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then raise exception 'Invalid administrator email'; end if;
  if p_region is null or btrim(p_region)='' then raise exception 'A project region is required'; end if;
  if v_origin !~ '^https://[^/?#@]+$' then raise exception 'Canonical origin must be an HTTPS origin without path, query, fragment or credentials'; end if;
  if p_idempotency_key is null then raise exception 'An idempotency key is required'; end if;
  if not exists (select 1 from control.release_versions rv where rv.template_version=p_template_version and rv.release_state='approved') then
    raise exception 'The requested template release is not approved';
  end if;
  v_fingerprint := pg_catalog.md5(concat_ws('|',v_name,v_slug,v_email,p_region,p_template_version,v_origin));
  select * into v_existing from control.provisioning_jobs j where j.idempotency_key=p_idempotency_key;
  if found then
    if v_existing.request_fingerprint <> v_fingerprint then raise exception 'Idempotency key was already used for a different request'; end if;
    return query
      select v_existing.firm_id,v_existing.id,o.canonical_origin,o.verification_token
      from control.tenant_origins o where o.firm_id=v_existing.firm_id and o.origin_id='tekgo-primary';
    return;
  end if;
  v_firm_id := gen_random_uuid();
  insert into control.platform_firms(id,name,slug,admin_email,status,created_by)
  values(v_firm_id,v_name,v_slug,v_email,'provisioning',(select auth.uid()));
  insert into control.tenant_licenses(firm_id,plan_code,status)
  values(v_firm_id,'pending','pending');
  v_origin_token := gen_random_uuid()::text;
  insert into control.tenant_origins(firm_id,origin_id,canonical_origin,status,verification_method,verification_token_hash,verification_token)
  values(v_firm_id,'tekgo-primary',v_origin,'pending','dns_txt',
    encode(extensions.digest(convert_to(v_origin_token,'UTF8'),'sha256'),'hex'),v_origin_token);
  insert into control.provisioning_jobs(firm_id,idempotency_key,request_fingerprint,requested_by,requested_template_version,requested_region)
  values(v_firm_id,p_idempotency_key,v_fingerprint,(select auth.uid()),p_template_version,btrim(p_region))
  returning id into v_job_id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,to_state,step,outcome,metadata)
  values(v_job_id,'owner',(select auth.uid())::text,'REQUESTED','VALIDATE','completed',
    jsonb_build_object('firm_slug',v_slug,'template_version',p_template_version,'region',p_region));
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),v_firm_id,'firm.provisioning.requested','success',jsonb_build_object('job_id',v_job_id,'slug',v_slug));
  return query select v_firm_id,v_job_id,v_origin,v_origin_token;
end;
$function$;

create or replace function public.owner_list_platform_firms()
returns table (
  firm_id uuid,
  job_id uuid,
  name text,
  slug text,
  admin_email text,
  canonical_origin text,
  origin_status text,
  firm_status text,
  project_ref text,
  project_status text,
  template_version text,
  license_status text,
  provisioning_state text,
  current_step text,
  attempt_count integer,
  cost_quote_amount numeric(12,2),
  cost_quote_currency text,
  cost_quote_recurrence text,
  cost_quote_reference text,
  cost_quote_expires_at timestamptz,
  cost_approved_at timestamptz,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  return query
  select f.id,pj.id,f.name,f.slug,f.admin_email,o.canonical_origin,o.status,f.status,tp.project_ref,tp.project_status,tp.template_version,
         coalesce(l.status,'pending'),pj.state,pj.current_step,pj.attempt_count,pj.cost_quote_amount,pj.cost_quote_currency,pj.cost_quote_recurrence,pj.cost_quote_reference,pj.cost_quote_expires_at,pj.cost_approved_at,f.created_at
  from control.platform_firms f
  left join control.tenant_projects tp on tp.firm_id=f.id
  left join control.tenant_origins o on o.firm_id=f.id and o.origin_id='tekgo-primary'
  left join control.tenant_licenses l on l.firm_id=f.id
  left join control.provisioning_jobs pj on pj.firm_id=f.id
  order by f.created_at desc;
end;
$function$;


create or replace function public.owner_list_approved_releases()
returns table (
  template_version text,
  manifest_sha256 text,
  minimum_platform_version text,
  published_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  return query
  select rv.template_version,rv.manifest_sha256,rv.minimum_platform_version,rv.published_at
  from control.release_versions rv
  where rv.release_state='approved'
  order by rv.published_at desc nulls last,rv.template_version desc;
end;
$function$;

create or replace function public.owner_set_platform_firm_status(p_firm_id uuid,p_status text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_old text;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('active','suspended') then raise exception 'Invalid firm status'; end if;
  select status into v_old from control.platform_firms where id=p_firm_id for update;
  if not found then raise exception 'Firm not found'; end if;
  if p_status='active' then
    if not exists (
      select 1 from control.tenant_projects tp
      join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
      join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
      join control.tenant_admin_invitations i on i.firm_id=tp.firm_id and i.bootstrap_completed_at is not null and i.consumed_at is not null and i.admin_user_id is not null and i.admin_email_confirmed_at is not null
      where tp.firm_id=p_firm_id and tp.project_status in ('ready','suspended')
    ) then raise exception 'Firm is not eligible for activation'; end if;
  end if;
  update control.platform_firms set status=p_status,updated_at=now() where id=p_firm_id;
  update control.tenant_projects
    set project_status=case when p_status='suspended' then 'suspended' when project_status='suspended' then 'ready' else project_status end,
        updated_at=now()
    where firm_id=p_firm_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'firm.status.changed','success',jsonb_build_object('from',v_old,'to',p_status));
  return true;
end;
$function$;

create or replace function public.tenant_route_lookup(p_canonical_origin text,p_invitation_token text default null)
returns table (
  project_url text,
  publishable_key text,
  canonical_origin text,
  origin_id text,
  template_version text,
  bootstrap_required boolean
)
language sql
stable
security definer
set search_path = ''
as $function$
  select tp.project_url,tp.publishable_key,o.canonical_origin,o.origin_id,tp.template_version,(f.status='provisioning')
  from control.platform_firms f
  join control.tenant_projects tp on tp.firm_id=f.id and tp.project_status='ready'
  join control.tenant_origins o on o.firm_id=f.id and o.status='verified'
  join control.tenant_licenses l on l.firm_id=f.id and l.status in ('trial','active')
  where o.canonical_origin=p_canonical_origin
    and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    and (
      f.status='active'
      or (f.status='provisioning' and p_invitation_token is not null
        and length(p_invitation_token) between 32 and 256
        and exists (
          select 1 from control.tenant_admin_invitations i
          where i.firm_id=f.id
            and i.token_hash=encode(extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256'),'hex')
            and i.expires_at>clock_timestamp() and i.consumed_at is null and i.revoked_at is null
        )
      )
    )
  order by o.verified_at desc
  limit 1;
$function$;


create or replace function public.owner_set_provisioning_cost_quote(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text,p_reference text,p_expires_at timestamptz
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_amount is null or p_amount<0 then raise exception 'Invalid infrastructure cost quote'; end if;
  if p_currency !~ '^[A-Z]{3}$' then raise exception 'Currency must be a three-letter uppercase code'; end if;
  if p_recurrence is null or p_recurrence not in ('hourly','monthly') then raise exception 'Cost recurrence must be hourly or monthly'; end if;
  if p_reference is null or char_length(btrim(p_reference))<3 or char_length(btrim(p_reference))>160 then raise exception 'Quote reference is required'; end if;
  if p_expires_at<=now() or p_expires_at>now()+interval '48 hours' then raise exception 'Quote expiry must be within 48 hours'; end if;
  update control.provisioning_jobs
  set cost_quote_amount=p_amount,cost_quote_currency=p_currency,cost_quote_recurrence=p_recurrence,cost_quote_reference=btrim(p_reference),
      cost_quoted_at=now(),cost_quote_expires_at=p_expires_at,
      cost_approved_at=case when p_amount=0 then now() else null end,
      cost_approved_by=case when p_amount=0 then (select auth.uid()) else null end,
      updated_at=now()
  where id=p_job_id and state in ('REQUESTED','RETRYABLE_FAILED') and resource_ref is null;
  if not found then raise exception 'Provisioning job cannot accept a cost quote in its current state'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  select (select auth.uid()),j.firm_id,'provisioning.cost_quoted','success',
    jsonb_build_object('job_id',j.id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',btrim(p_reference),'auto_approved',p_amount=0)
  from control.provisioning_jobs j where j.id=p_job_id;
  return true;
end;
$function$;

create or replace function public.owner_approve_provisioning_cost(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  select * into v_job from control.provisioning_jobs where id=p_job_id for update;
  if not found then raise exception 'Provisioning job not found'; end if;
  if v_job.cost_quoted_at is null or v_job.cost_quote_expires_at<=now() then raise exception 'Infrastructure cost quote is missing or expired'; end if;
  if p_amount is null or p_currency is null or p_recurrence is null or v_job.cost_quote_amount<>p_amount or v_job.cost_quote_currency<>p_currency or v_job.cost_quote_recurrence<>p_recurrence then raise exception 'Approval does not match the current cost quote'; end if;
  if v_job.state not in ('REQUESTED','RETRYABLE_FAILED') or v_job.resource_ref is not null then raise exception 'Provisioning has already started'; end if;
  if v_job.cost_quote_amount=0 then return true; end if;
  update control.provisioning_jobs set cost_approved_at=now(),cost_approved_by=(select auth.uid()),updated_at=now() where id=p_job_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),v_job.firm_id,'provisioning.cost_approved','success',
    jsonb_build_object('job_id',p_job_id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',v_job.cost_quote_reference));
  return true;
end;
$function$;

create or replace function public.claim_provisioning_job(p_worker_id text,p_lease_seconds integer default 180)
returns table (
  job_id uuid,firm_id uuid,admin_email text,project_region text,template_version text,
  lease_token uuid,attempt_count integer
)
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype; v_token uuid;
begin
  if p_worker_id is null or btrim(p_worker_id)='' then raise exception 'Worker ID required'; end if;
  if p_lease_seconds < 30 or p_lease_seconds > 900 then raise exception 'Lease duration out of range'; end if;
  select * into v_job
  from control.provisioning_jobs j
  where j.state in ('REQUESTED','RETRYABLE_FAILED','CLAIMED','PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING')
    and j.cost_quoted_at is not null
    and j.cost_quote_expires_at > clock_timestamp()
    and (j.cost_quote_amount=0 or (j.cost_approved_at is not null and j.cost_approved_by is not null))
    and exists (select 1 from control.tenant_licenses l where l.firm_id=j.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=clock_timestamp()) and (l.ends_at is null or l.ends_at>clock_timestamp()))
    and (j.lease_expires_at is null or j.lease_expires_at < clock_timestamp())
  order by j.created_at
  for update skip locked
  limit 1;
  if not found then return; end if;
  v_token := gen_random_uuid();
  update control.provisioning_jobs
  set state='CLAIMED',worker_id=p_worker_id,lease_token=v_token,
      lease_expires_at=clock_timestamp()+make_interval(secs=>p_lease_seconds),
      attempt_count=attempt_count+1,updated_at=clock_timestamp()
  where id=v_job.id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome)
  values(v_job.id,'worker',p_worker_id,v_job.state,'CLAIMED',v_job.current_step,'started');
  return query
  select v_job.id,v_job.firm_id,f.admin_email,v_job.requested_region,
         v_job.requested_template_version,v_token,v_job.attempt_count+1
  from control.platform_firms f where f.id=v_job.firm_id;
end;
$function$;

create or replace function public.record_provisioning_step(
  p_job_id uuid,
  p_worker_id text,
  p_lease_token uuid,
  p_expected_state text,
  p_new_state text,
  p_step text,
  p_safe_error_code text default null,
  p_resource_ref text default null,
  p_metadata jsonb default '{}'::jsonb
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_firm_id uuid; v_changed integer; v_outcome text;
begin
  if p_new_state not in ('PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING','AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then
    raise exception 'Invalid provisioning state transition';
  end if;
  if jsonb_typeof(coalesce(p_metadata,'{}'::jsonb)) <> 'object' then raise exception 'Metadata must be an object'; end if;
  if p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then
    null;
  elsif not (
    (p_expected_state='CLAIMED' and p_new_state='PROJECT_CREATING') or
    (p_expected_state='PROJECT_CREATING' and p_new_state='PROJECT_READY') or
    (p_expected_state='PROJECT_READY' and p_new_state='TEMPLATE_INSTALLING') or
    (p_expected_state='TEMPLATE_INSTALLING' and p_new_state='CONFIGURING') or
    (p_expected_state='CONFIGURING' and p_new_state='VERIFYING') or
    (p_expected_state='VERIFYING' and p_new_state='AWAITING_ADMIN')
  ) then
    raise exception 'Invalid provisioning state transition';
  end if;

  if exists (select 1 from jsonb_object_keys(coalesce(p_metadata,'{}'::jsonb)) as key_row(key_name) where lower(key_name) ~ '(secret|password|token|credential|api_key|service_role)') then raise exception 'Sensitive values are not permitted in provisioning metadata'; end if;
  if p_safe_error_code is not null and p_safe_error_code !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid safe error code'; end if;
  if p_step is null or p_step !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid provisioning step'; end if;
  if p_new_state='AWAITING_ADMIN' and not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=(select j.firm_id from control.provisioning_jobs j where j.id=p_job_id)
      and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.provisioning_jobs
  set state=p_new_state,current_step=p_step,safe_error_code=p_safe_error_code,
      resource_ref=p_resource_ref,updated_at=clock_timestamp(),
      worker_id=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else worker_id end,
      lease_token=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_token end,
      lease_expires_at=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_expires_at end
  where id=p_job_id and worker_id=p_worker_id and lease_token=p_lease_token
    and lease_expires_at > clock_timestamp() and state=p_expected_state
  returning firm_id into v_firm_id;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then return false; end if;
  v_outcome := case when p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then 'failed' else 'completed' end;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,safe_error_code,resource_ref,metadata)
  values(p_job_id,'worker',p_worker_id,p_expected_state,p_new_state,p_step,v_outcome,p_safe_error_code,p_resource_ref,coalesce(p_metadata,'{}'::jsonb));
  if p_new_state='MANUAL_REVIEW' then
    update control.platform_firms set status='failed',updated_at=now() where id=v_firm_id;
  end if;
  return true;
end;
$function$;

create or replace function public.owner_set_tenant_license(
  p_firm_id uuid,p_plan_code text,p_status text,p_ends_at timestamptz default null
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('pending','trial','active','past_due','cancelled','suspended') then raise exception 'Invalid license status'; end if;
  if p_plan_code is null or btrim(p_plan_code)='' then raise exception 'Plan code required'; end if;
  update control.tenant_licenses set plan_code=btrim(p_plan_code),status=p_status,ends_at=p_ends_at,updated_at=now() where firm_id=p_firm_id;
  if not found then raise exception 'Firm license not found'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'license.updated','success',jsonb_build_object('plan',p_plan_code,'status',p_status,'ends_at',p_ends_at));
  return true;
end;
$function$;


create or replace function public.mark_tenant_origin_verified(
  p_firm_id uuid,p_origin_id text,p_verification_token text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if p_verification_token is null or length(p_verification_token)<32 or length(p_verification_token)>256 then return false; end if;
  update control.tenant_origins
  set status='verified',verified_at=clock_timestamp(),verification_token=null,verification_token_hash=null
  where firm_id=p_firm_id and origin_id=p_origin_id and status='pending'
    and verification_token_hash=encode(extensions.digest(convert_to(p_verification_token,'UTF8'),'sha256'),'hex');
  if found then
    insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
    values(null,p_firm_id,'tenant.origin_verified','success',
      jsonb_build_object('origin_id',p_origin_id,'canonical_origin',
        (select canonical_origin from control.tenant_origins where firm_id=p_firm_id and origin_id=p_origin_id)));
    return true;
  end if;
  return exists(select 1 from control.tenant_origins
    where firm_id=p_firm_id and origin_id=p_origin_id and status='verified' and verified_at is not null);
end;
$function$;

create or replace function public.create_tenant_admin_invitation(
  p_firm_id uuid,p_email text,p_token_hash text,p_expires_at timestamptz
)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare v_created_by uuid; v_invitation_id uuid;
begin
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then raise exception 'Invalid invitation token hash'; end if;
  if p_expires_at <= now() or p_expires_at > now()+interval '7 days' then raise exception 'Invitation expiry is outside the allowed window'; end if;
  select j.requested_by into v_created_by from control.provisioning_jobs j where j.firm_id=p_firm_id and j.state='AWAITING_ADMIN';
  if v_created_by is null then raise exception 'Firm is not awaiting its first administrator'; end if;
  if lower(btrim(p_email)) <> (select f.admin_email from control.platform_firms f where f.id=p_firm_id) then raise exception 'Invitation email does not match the designated administrator'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=p_firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.tenant_admin_invitations set revoked_at=now()
  where firm_id=p_firm_id and consumed_at is null and revoked_at is null and expires_at<=now();
  insert into control.tenant_admin_invitations(firm_id,email,token_hash,expires_at,created_by)
  values(p_firm_id,lower(btrim(p_email)),p_token_hash,p_expires_at,v_created_by)
  returning id into v_invitation_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values(v_created_by,p_firm_id,'tenant.admin_invited','success',jsonb_build_object('invitation_id',v_invitation_id,'email',lower(btrim(p_email))));
  return v_invitation_id;
end;
$function$;

create or replace function public.confirm_tenant_admin_bootstrap(
  p_invitation_id uuid,p_token_hash text,p_admin_user_id uuid,p_confirmed_email text,p_email_confirmed_at timestamptz
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare v_inv control.tenant_admin_invitations%rowtype; v_job_id uuid;
begin
  select * into v_inv from control.tenant_admin_invitations where id=p_invitation_id for update;
  if not found then raise exception 'Invitation not found'; end if;
  if v_inv.consumed_at is not null then return coalesce(v_inv.admin_user_id=p_admin_user_id and v_inv.bootstrap_completed_at is not null,false); end if;
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' or v_inv.revoked_at is not null or v_inv.expires_at<=now() or v_inv.token_hash<>p_token_hash then raise exception 'Invitation is invalid or expired'; end if;
  if p_admin_user_id is null or p_email_confirmed_at is null then raise exception 'Verified tenant administrator is required'; end if;
  if lower(btrim(coalesce(p_confirmed_email,''))) <> v_inv.email then raise exception 'Verified Auth email does not match the invitation'; end if;
  if p_email_confirmed_at > now() or p_email_confirmed_at < v_inv.created_at then raise exception 'Invalid email verification timestamp'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    where tp.firm_id=v_inv.firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant project or origin is not ready'; end if;
  select id into v_job_id from control.provisioning_jobs where firm_id=v_inv.firm_id and state='AWAITING_ADMIN' for update;
  if v_job_id is null then raise exception 'Tenant is not awaiting first-admin bootstrap'; end if;
  update control.tenant_admin_invitations set consumed_at=now(),admin_user_id=p_admin_user_id,admin_email_confirmed_at=p_email_confirmed_at,bootstrap_completed_at=now() where id=p_invitation_id;
  update control.provisioning_jobs set state='ACTIVE',current_step='FIRST_ADMIN_BOOTSTRAPPED',updated_at=now() where id=v_job_id;
  update control.platform_firms set status='active',updated_at=now() where id=v_inv.firm_id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,metadata)
  values(v_job_id,'system','tenant-bootstrap','AWAITING_ADMIN','ACTIVE','FIRST_ADMIN_BOOTSTRAPPED','completed',jsonb_build_object('invitation_id',p_invitation_id,'tenant_admin_user_id',p_admin_user_id));
  insert into control.platform_audit_events(firm_id,action,outcome,metadata)
  values(v_inv.firm_id,'tenant.first_admin_bootstrapped','success',jsonb_build_object('invitation_id',p_invitation_id));
  return true;
end;
$function$;

-- The central control-plane worker is trusted only through service_role RPC grants.
revoke all on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) from public,anon,authenticated,service_role;
revoke all on function public.owner_list_platform_firms() from public,anon,authenticated,service_role;
revoke all on function public.owner_list_approved_releases() from public,anon,authenticated,service_role;
revoke all on function public.owner_set_platform_firm_status(uuid,text) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_tenant_license(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) from public,anon,authenticated,service_role;
revoke all on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.mark_tenant_origin_verified(uuid,text,text) from public,anon,authenticated,service_role;
revoke all on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.tenant_route_lookup(text,text) from public,anon,authenticated,service_role;
revoke all on function public.claim_provisioning_job(text,integer) from public,anon,authenticated,service_role;
revoke all on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) from public,anon,authenticated,service_role;

grant execute on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) to authenticated;
grant execute on function public.owner_list_platform_firms() to authenticated;
grant execute on function public.owner_list_approved_releases() to authenticated;
grant execute on function public.owner_set_platform_firm_status(uuid,text) to authenticated;
grant execute on function public.owner_set_tenant_license(uuid,text,text,timestamptz) to authenticated;
grant execute on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) to authenticated;
grant execute on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) to authenticated;
grant execute on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) to service_role;
grant execute on function public.mark_tenant_origin_verified(uuid,text,text) to service_role;
grant execute on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) to service_role;
grant execute on function public.tenant_route_lookup(text,text) to anon,authenticated;
grant execute on function public.claim_provisioning_job(text,integer) to service_role;
grant execute on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) to service_role;

commit;
 then raise exception 'Invalid release checksum'; end if;
  if p_bundle_key is null or p_bundle_key !~ '^releases/[0-9]+\\.[0-9]+\\.[0-9]+/[A-Za-z0-9._-]+
returns table (
  template_version text,
  manifest_sha256 text,
  minimum_platform_version text,
  published_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  return query
  select rv.template_version,rv.manifest_sha256,rv.minimum_platform_version,rv.published_at
  from control.release_versions rv
  where rv.release_state='approved'
  order by rv.published_at desc nulls last,rv.template_version desc;
end;
$function$;

create or replace function public.owner_set_platform_firm_status(p_firm_id uuid,p_status text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_old text;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('active','suspended') then raise exception 'Invalid firm status'; end if;
  select status into v_old from control.platform_firms where id=p_firm_id for update;
  if not found then raise exception 'Firm not found'; end if;
  if p_status='active' then
    if not exists (
      select 1 from control.tenant_projects tp
      join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
      join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
      join control.tenant_admin_invitations i on i.firm_id=tp.firm_id and i.bootstrap_completed_at is not null and i.consumed_at is not null and i.admin_user_id is not null and i.admin_email_confirmed_at is not null
      where tp.firm_id=p_firm_id and tp.project_status in ('ready','suspended')
    ) then raise exception 'Firm is not eligible for activation'; end if;
  end if;
  update control.platform_firms set status=p_status,updated_at=now() where id=p_firm_id;
  update control.tenant_projects
    set project_status=case when p_status='suspended' then 'suspended' when project_status='suspended' then 'ready' else project_status end,
        updated_at=now()
    where firm_id=p_firm_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'firm.status.changed','success',jsonb_build_object('from',v_old,'to',p_status));
  return true;
end;
$function$;

create or replace function public.tenant_route_lookup(p_canonical_origin text,p_invitation_token text default null)
returns table (
  project_url text,
  publishable_key text,
  canonical_origin text,
  origin_id text,
  template_version text,
  bootstrap_required boolean
)
language sql
stable
security definer
set search_path = ''
as $function$
  select tp.project_url,tp.publishable_key,o.canonical_origin,o.origin_id,tp.template_version,(f.status='provisioning')
  from control.platform_firms f
  join control.tenant_projects tp on tp.firm_id=f.id and tp.project_status='ready'
  join control.tenant_origins o on o.firm_id=f.id and o.status='verified'
  join control.tenant_licenses l on l.firm_id=f.id and l.status in ('trial','active')
  where o.canonical_origin=p_canonical_origin
    and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    and (
      f.status='active'
      or (f.status='provisioning' and p_invitation_token is not null
        and length(p_invitation_token) between 32 and 256
        and exists (
          select 1 from control.tenant_admin_invitations i
          where i.firm_id=f.id
            and i.token_hash=encode(extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256'),'hex')
            and i.expires_at>clock_timestamp() and i.consumed_at is null and i.revoked_at is null
        )
      )
    )
  order by o.verified_at desc
  limit 1;
$function$;


create or replace function public.owner_set_provisioning_cost_quote(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text,p_reference text,p_expires_at timestamptz
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_amount is null or p_amount<0 then raise exception 'Invalid infrastructure cost quote'; end if;
  if p_currency !~ '^[A-Z]{3}$' then raise exception 'Currency must be a three-letter uppercase code'; end if;
  if p_recurrence is null or p_recurrence not in ('hourly','monthly') then raise exception 'Cost recurrence must be hourly or monthly'; end if;
  if p_reference is null or char_length(btrim(p_reference))<3 or char_length(btrim(p_reference))>160 then raise exception 'Quote reference is required'; end if;
  if p_expires_at<=now() or p_expires_at>now()+interval '48 hours' then raise exception 'Quote expiry must be within 48 hours'; end if;
  update control.provisioning_jobs
  set cost_quote_amount=p_amount,cost_quote_currency=p_currency,cost_quote_recurrence=p_recurrence,cost_quote_reference=btrim(p_reference),
      cost_quoted_at=now(),cost_quote_expires_at=p_expires_at,
      cost_approved_at=case when p_amount=0 then now() else null end,
      cost_approved_by=case when p_amount=0 then (select auth.uid()) else null end,
      updated_at=now()
  where id=p_job_id and state in ('REQUESTED','RETRYABLE_FAILED') and resource_ref is null;
  if not found then raise exception 'Provisioning job cannot accept a cost quote in its current state'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  select (select auth.uid()),j.firm_id,'provisioning.cost_quoted','success',
    jsonb_build_object('job_id',j.id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',btrim(p_reference),'auto_approved',p_amount=0)
  from control.provisioning_jobs j where j.id=p_job_id;
  return true;
end;
$function$;

create or replace function public.owner_approve_provisioning_cost(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  select * into v_job from control.provisioning_jobs where id=p_job_id for update;
  if not found then raise exception 'Provisioning job not found'; end if;
  if v_job.cost_quoted_at is null or v_job.cost_quote_expires_at<=now() then raise exception 'Infrastructure cost quote is missing or expired'; end if;
  if p_amount is null or p_currency is null or p_recurrence is null or v_job.cost_quote_amount<>p_amount or v_job.cost_quote_currency<>p_currency or v_job.cost_quote_recurrence<>p_recurrence then raise exception 'Approval does not match the current cost quote'; end if;
  if v_job.state not in ('REQUESTED','RETRYABLE_FAILED') or v_job.resource_ref is not null then raise exception 'Provisioning has already started'; end if;
  if v_job.cost_quote_amount=0 then return true; end if;
  update control.provisioning_jobs set cost_approved_at=now(),cost_approved_by=(select auth.uid()),updated_at=now() where id=p_job_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),v_job.firm_id,'provisioning.cost_approved','success',
    jsonb_build_object('job_id',p_job_id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',v_job.cost_quote_reference));
  return true;
end;
$function$;

create or replace function public.claim_provisioning_job(p_worker_id text,p_lease_seconds integer default 180)
returns table (
  job_id uuid,firm_id uuid,admin_email text,project_region text,template_version text,
  lease_token uuid,attempt_count integer
)
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype; v_token uuid;
begin
  if p_worker_id is null or btrim(p_worker_id)='' then raise exception 'Worker ID required'; end if;
  if p_lease_seconds < 30 or p_lease_seconds > 900 then raise exception 'Lease duration out of range'; end if;
  select * into v_job
  from control.provisioning_jobs j
  where j.state in ('REQUESTED','RETRYABLE_FAILED','CLAIMED','PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING')
    and j.cost_quoted_at is not null
    and j.cost_quote_expires_at > clock_timestamp()
    and (j.cost_quote_amount=0 or (j.cost_approved_at is not null and j.cost_approved_by is not null))
    and exists (select 1 from control.tenant_licenses l where l.firm_id=j.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=clock_timestamp()) and (l.ends_at is null or l.ends_at>clock_timestamp()))
    and (j.lease_expires_at is null or j.lease_expires_at < clock_timestamp())
  order by j.created_at
  for update skip locked
  limit 1;
  if not found then return; end if;
  v_token := gen_random_uuid();
  update control.provisioning_jobs
  set state='CLAIMED',worker_id=p_worker_id,lease_token=v_token,
      lease_expires_at=clock_timestamp()+make_interval(secs=>p_lease_seconds),
      attempt_count=attempt_count+1,updated_at=clock_timestamp()
  where id=v_job.id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome)
  values(v_job.id,'worker',p_worker_id,v_job.state,'CLAIMED',v_job.current_step,'started');
  return query
  select v_job.id,v_job.firm_id,f.admin_email,v_job.requested_region,
         v_job.requested_template_version,v_token,v_job.attempt_count+1
  from control.platform_firms f where f.id=v_job.firm_id;
end;
$function$;

create or replace function public.record_provisioning_step(
  p_job_id uuid,
  p_worker_id text,
  p_lease_token uuid,
  p_expected_state text,
  p_new_state text,
  p_step text,
  p_safe_error_code text default null,
  p_resource_ref text default null,
  p_metadata jsonb default '{}'::jsonb
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_firm_id uuid; v_changed integer; v_outcome text;
begin
  if p_new_state not in ('PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING','AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then
    raise exception 'Invalid provisioning state transition';
  end if;
  if jsonb_typeof(coalesce(p_metadata,'{}'::jsonb)) <> 'object' then raise exception 'Metadata must be an object'; end if;
  if p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then
    null;
  elsif not (
    (p_expected_state='CLAIMED' and p_new_state='PROJECT_CREATING') or
    (p_expected_state='PROJECT_CREATING' and p_new_state='PROJECT_READY') or
    (p_expected_state='PROJECT_READY' and p_new_state='TEMPLATE_INSTALLING') or
    (p_expected_state='TEMPLATE_INSTALLING' and p_new_state='CONFIGURING') or
    (p_expected_state='CONFIGURING' and p_new_state='VERIFYING') or
    (p_expected_state='VERIFYING' and p_new_state='AWAITING_ADMIN')
  ) then
    raise exception 'Invalid provisioning state transition';
  end if;

  if exists (select 1 from jsonb_object_keys(coalesce(p_metadata,'{}'::jsonb)) as key_row(key_name) where lower(key_name) ~ '(secret|password|token|credential|api_key|service_role)') then raise exception 'Sensitive values are not permitted in provisioning metadata'; end if;
  if p_safe_error_code is not null and p_safe_error_code !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid safe error code'; end if;
  if p_step is null or p_step !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid provisioning step'; end if;
  if p_new_state='AWAITING_ADMIN' and not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=(select j.firm_id from control.provisioning_jobs j where j.id=p_job_id)
      and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.provisioning_jobs
  set state=p_new_state,current_step=p_step,safe_error_code=p_safe_error_code,
      resource_ref=p_resource_ref,updated_at=clock_timestamp(),
      worker_id=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else worker_id end,
      lease_token=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_token end,
      lease_expires_at=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_expires_at end
  where id=p_job_id and worker_id=p_worker_id and lease_token=p_lease_token
    and lease_expires_at > clock_timestamp() and state=p_expected_state
  returning firm_id into v_firm_id;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then return false; end if;
  v_outcome := case when p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then 'failed' else 'completed' end;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,safe_error_code,resource_ref,metadata)
  values(p_job_id,'worker',p_worker_id,p_expected_state,p_new_state,p_step,v_outcome,p_safe_error_code,p_resource_ref,coalesce(p_metadata,'{}'::jsonb));
  if p_new_state='MANUAL_REVIEW' then
    update control.platform_firms set status='failed',updated_at=now() where id=v_firm_id;
  end if;
  return true;
end;
$function$;

create or replace function public.owner_set_tenant_license(
  p_firm_id uuid,p_plan_code text,p_status text,p_ends_at timestamptz default null
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('pending','trial','active','past_due','cancelled','suspended') then raise exception 'Invalid license status'; end if;
  if p_plan_code is null or btrim(p_plan_code)='' then raise exception 'Plan code required'; end if;
  update control.tenant_licenses set plan_code=btrim(p_plan_code),status=p_status,ends_at=p_ends_at,updated_at=now() where firm_id=p_firm_id;
  if not found then raise exception 'Firm license not found'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'license.updated','success',jsonb_build_object('plan',p_plan_code,'status',p_status,'ends_at',p_ends_at));
  return true;
end;
$function$;


create or replace function public.mark_tenant_origin_verified(
  p_firm_id uuid,p_origin_id text,p_verification_token text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if p_verification_token is null or length(p_verification_token)<32 or length(p_verification_token)>256 then return false; end if;
  update control.tenant_origins
  set status='verified',verified_at=clock_timestamp(),verification_token=null,verification_token_hash=null
  where firm_id=p_firm_id and origin_id=p_origin_id and status='pending'
    and verification_token_hash=encode(extensions.digest(convert_to(p_verification_token,'UTF8'),'sha256'),'hex');
  if found then
    insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
    values(null,p_firm_id,'tenant.origin_verified','success',
      jsonb_build_object('origin_id',p_origin_id,'canonical_origin',
        (select canonical_origin from control.tenant_origins where firm_id=p_firm_id and origin_id=p_origin_id)));
    return true;
  end if;
  return exists(select 1 from control.tenant_origins
    where firm_id=p_firm_id and origin_id=p_origin_id and status='verified' and verified_at is not null);
end;
$function$;

create or replace function public.create_tenant_admin_invitation(
  p_firm_id uuid,p_email text,p_token_hash text,p_expires_at timestamptz
)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare v_created_by uuid; v_invitation_id uuid;
begin
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then raise exception 'Invalid invitation token hash'; end if;
  if p_expires_at <= now() or p_expires_at > now()+interval '7 days' then raise exception 'Invitation expiry is outside the allowed window'; end if;
  select j.requested_by into v_created_by from control.provisioning_jobs j where j.firm_id=p_firm_id and j.state='AWAITING_ADMIN';
  if v_created_by is null then raise exception 'Firm is not awaiting its first administrator'; end if;
  if lower(btrim(p_email)) <> (select f.admin_email from control.platform_firms f where f.id=p_firm_id) then raise exception 'Invitation email does not match the designated administrator'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=p_firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.tenant_admin_invitations set revoked_at=now()
  where firm_id=p_firm_id and consumed_at is null and revoked_at is null and expires_at<=now();
  insert into control.tenant_admin_invitations(firm_id,email,token_hash,expires_at,created_by)
  values(p_firm_id,lower(btrim(p_email)),p_token_hash,p_expires_at,v_created_by)
  returning id into v_invitation_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values(v_created_by,p_firm_id,'tenant.admin_invited','success',jsonb_build_object('invitation_id',v_invitation_id,'email',lower(btrim(p_email))));
  return v_invitation_id;
end;
$function$;

create or replace function public.confirm_tenant_admin_bootstrap(
  p_invitation_id uuid,p_token_hash text,p_admin_user_id uuid,p_confirmed_email text,p_email_confirmed_at timestamptz
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare v_inv control.tenant_admin_invitations%rowtype; v_job_id uuid;
begin
  select * into v_inv from control.tenant_admin_invitations where id=p_invitation_id for update;
  if not found then raise exception 'Invitation not found'; end if;
  if v_inv.consumed_at is not null then return coalesce(v_inv.admin_user_id=p_admin_user_id and v_inv.bootstrap_completed_at is not null,false); end if;
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' or v_inv.revoked_at is not null or v_inv.expires_at<=now() or v_inv.token_hash<>p_token_hash then raise exception 'Invitation is invalid or expired'; end if;
  if p_admin_user_id is null or p_email_confirmed_at is null then raise exception 'Verified tenant administrator is required'; end if;
  if lower(btrim(coalesce(p_confirmed_email,''))) <> v_inv.email then raise exception 'Verified Auth email does not match the invitation'; end if;
  if p_email_confirmed_at > now() or p_email_confirmed_at < v_inv.created_at then raise exception 'Invalid email verification timestamp'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    where tp.firm_id=v_inv.firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant project or origin is not ready'; end if;
  select id into v_job_id from control.provisioning_jobs where firm_id=v_inv.firm_id and state='AWAITING_ADMIN' for update;
  if v_job_id is null then raise exception 'Tenant is not awaiting first-admin bootstrap'; end if;
  update control.tenant_admin_invitations set consumed_at=now(),admin_user_id=p_admin_user_id,admin_email_confirmed_at=p_email_confirmed_at,bootstrap_completed_at=now() where id=p_invitation_id;
  update control.provisioning_jobs set state='ACTIVE',current_step='FIRST_ADMIN_BOOTSTRAPPED',updated_at=now() where id=v_job_id;
  update control.platform_firms set status='active',updated_at=now() where id=v_inv.firm_id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,metadata)
  values(v_job_id,'system','tenant-bootstrap','AWAITING_ADMIN','ACTIVE','FIRST_ADMIN_BOOTSTRAPPED','completed',jsonb_build_object('invitation_id',p_invitation_id,'tenant_admin_user_id',p_admin_user_id));
  insert into control.platform_audit_events(firm_id,action,outcome,metadata)
  values(v_inv.firm_id,'tenant.first_admin_bootstrapped','success',jsonb_build_object('invitation_id',p_invitation_id));
  return true;
end;
$function$;

-- The central control-plane worker is trusted only through service_role RPC grants.
revoke all on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) from public,anon,authenticated,service_role;
revoke all on function public.owner_list_platform_firms() from public,anon,authenticated,service_role;
revoke all on function public.owner_list_approved_releases() from public,anon,authenticated,service_role;
revoke all on function public.owner_set_platform_firm_status(uuid,text) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_tenant_license(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) from public,anon,authenticated,service_role;
revoke all on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.mark_tenant_origin_verified(uuid,text,text) from public,anon,authenticated,service_role;
revoke all on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.tenant_route_lookup(text,text) from public,anon,authenticated,service_role;
revoke all on function public.claim_provisioning_job(text,integer) from public,anon,authenticated,service_role;
revoke all on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) from public,anon,authenticated,service_role;

grant execute on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) to authenticated;
grant execute on function public.owner_list_platform_firms() to authenticated;
grant execute on function public.owner_list_approved_releases() to authenticated;
grant execute on function public.owner_set_platform_firm_status(uuid,text) to authenticated;
grant execute on function public.owner_set_tenant_license(uuid,text,text,timestamptz) to authenticated;
grant execute on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) to authenticated;
grant execute on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) to authenticated;
grant execute on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) to service_role;
grant execute on function public.mark_tenant_origin_verified(uuid,text,text) to service_role;
grant execute on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) to service_role;
grant execute on function public.tenant_route_lookup(text,text) to anon,authenticated;
grant execute on function public.claim_provisioning_job(text,integer) to service_role;
grant execute on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) to service_role;

commit;
 and canonical_origin=lower(canonical_origin)),
  check ((verification_token is null) = (verification_token_hash is null)),
  check (status <> 'pending' or verification_token_hash is not null),
  check (status <> 'verified' or (verified_at is not null and verification_token_hash is null)),
  unique (firm_id, origin_id)
);

create table control.tenant_licenses (
  firm_id uuid primary key references control.platform_firms(id) on delete restrict,
  plan_code text not null,
  status text not null default 'pending'
    check (status in ('pending','trial','active','past_due','cancelled','suspended')),
  starts_at timestamptz,
  ends_at timestamptz,
  updated_at timestamptz not null default now()
);

create table control.release_versions (
  template_version text primary key,
  manifest_sha256 text not null check (manifest_sha256 ~ '^[0-9a-f]{64}$'),
  release_state text not null default 'draft'
    check (release_state in ('draft','testing','approved','retired')),
  minimum_platform_version text not null,
  published_at timestamptz,
  created_at timestamptz not null default now()
);

create table control.provisioning_jobs (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null unique references control.platform_firms(id) on delete restrict,
  idempotency_key uuid not null unique,
  request_fingerprint text not null,
  cost_quote_amount numeric(12,2),
  cost_quote_currency text,
  cost_quote_recurrence text,
  cost_quote_reference text,
  cost_quoted_at timestamptz,
  cost_quote_expires_at timestamptz,
  cost_approved_at timestamptz,
  cost_approved_by uuid references auth.users(id) on delete restrict,
  requested_by uuid not null references auth.users(id) on delete restrict,
  requested_template_version text not null references control.release_versions(template_version),
  requested_region text not null,
  state text not null default 'REQUESTED'
    check (state in ('REQUESTED','CLAIMED','PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING','AWAITING_ADMIN','ACTIVE','RETRYABLE_FAILED','MANUAL_REVIEW','SUSPENDED')),
  current_step text not null default 'VALIDATE',
  attempt_count integer not null default 0 check (attempt_count >= 0),
  worker_id text,
  lease_token uuid,
  lease_expires_at timestamptz,
  safe_error_code text,
  resource_ref text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((worker_id is null) = (lease_token is null)),
  check ((lease_token is null) = (lease_expires_at is null)),
  check ((cost_quote_amount is null and cost_quote_currency is null and cost_quote_recurrence is null and cost_quoted_at is null and cost_quote_expires_at is null) or
         (cost_quote_amount >= 0 and cost_quote_currency ~ '^[A-Z]{3}$' and cost_quote_recurrence in ('hourly','monthly') and cost_quoted_at is not null and cost_quote_expires_at > cost_quoted_at)),
  check ((cost_approved_at is null) = (cost_approved_by is null))
);

create index provisioning_jobs_claim_idx
  on control.provisioning_jobs (state, created_at)
  where state in ('REQUESTED','RETRYABLE_FAILED');

create table control.provisioning_events (
  id bigint generated always as identity primary key,
  job_id uuid not null references control.provisioning_jobs(id) on delete restrict,
  actor_kind text not null check (actor_kind in ('owner','worker','system')),
  actor_id text,
  from_state text,
  to_state text,
  step text not null,
  outcome text not null check (outcome in ('started','completed','failed','retry','manual_review')),
  safe_error_code text,
  resource_ref text,
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata)='object'),
  created_at timestamptz not null default now()
);
create index provisioning_events_job_time_idx
  on control.provisioning_events (job_id, created_at desc);

create table control.tenant_admin_invitations (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references control.platform_firms(id) on delete restrict,
  email text not null check (email = lower(btrim(email))),
  token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  expires_at timestamptz not null,
  consumed_at timestamptz,
  admin_user_id uuid,
  admin_email_confirmed_at timestamptz,
  bootstrap_completed_at timestamptz,
  revoked_at timestamptz,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  check (expires_at > created_at)
);
create unique index tenant_admin_invitation_one_pending_idx
  on control.tenant_admin_invitations (firm_id)
  where consumed_at is null and revoked_at is null;

create table control.platform_audit_events (
  id bigint generated always as identity primary key,
  actor_user_id uuid references auth.users(id) on delete set null,
  firm_id uuid references control.platform_firms(id) on delete set null,
  action text not null check (char_length(action) between 1 and 100),
  outcome text not null check (outcome in ('success','denied','failed')),
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata)='object'),
  created_at timestamptz not null default now()
);
create index platform_audit_firm_time_idx
  on control.platform_audit_events (firm_id, created_at desc);

-- Control-plane tables are never directly exposed to browser roles.
do $$
declare t record;
begin
  for t in select tablename from pg_tables where schemaname='control' loop
    execute format('alter table control.%I enable row level security', t.tablename);
    execute format('revoke all on table control.%I from public, anon, authenticated', t.tablename);
    execute format('grant all on table control.%I to service_role', t.tablename);
  end loop;
end
$$;

create or replace function control.is_platform_owner()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1 from control.platform_owners po
    where po.user_id = (select auth.uid())
      and coalesce((select auth.jwt()->>'aal'),'aal1') = 'aal2'
  );
$function$;
revoke all on function control.is_platform_owner() from public, anon, authenticated, service_role;
grant execute on function control.is_platform_owner() to postgres, service_role;

create or replace function public.owner_create_firm_request(
  p_name text,
  p_slug text,
  p_admin_email text,
  p_region text,
  p_template_version text,
  p_canonical_origin text,
  p_idempotency_key uuid
)
returns table (firm_id uuid, job_id uuid, canonical_origin text, verification_token text)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_name text := btrim(coalesce(p_name,''));
  v_slug text := lower(btrim(coalesce(p_slug,'')));
  v_email text := lower(btrim(coalesce(p_admin_email,'')));
  v_fingerprint text;
  v_origin text := lower(btrim(coalesce(p_canonical_origin,'')));
  v_origin_token text;
  v_existing control.provisioning_jobs%rowtype;
  v_firm_id uuid;
  v_job_id uuid;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if char_length(v_name) < 2 or char_length(v_name) > 120 then raise exception 'Invalid firm name'; end if;
  if v_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$' then raise exception 'Invalid firm slug'; end if;
  if v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then raise exception 'Invalid administrator email'; end if;
  if p_region is null or btrim(p_region)='' then raise exception 'A project region is required'; end if;
  if v_origin !~ '^https://[^/?#@]+$' then raise exception 'Canonical origin must be an HTTPS origin without path, query, fragment or credentials'; end if;
  if p_idempotency_key is null then raise exception 'An idempotency key is required'; end if;
  if not exists (select 1 from control.release_versions rv where rv.template_version=p_template_version and rv.release_state='approved') then
    raise exception 'The requested template release is not approved';
  end if;
  v_fingerprint := pg_catalog.md5(concat_ws('|',v_name,v_slug,v_email,p_region,p_template_version,v_origin));
  select * into v_existing from control.provisioning_jobs j where j.idempotency_key=p_idempotency_key;
  if found then
    if v_existing.request_fingerprint <> v_fingerprint then raise exception 'Idempotency key was already used for a different request'; end if;
    return query
      select v_existing.firm_id,v_existing.id,o.canonical_origin,o.verification_token
      from control.tenant_origins o where o.firm_id=v_existing.firm_id and o.origin_id='tekgo-primary';
    return;
  end if;
  v_firm_id := gen_random_uuid();
  insert into control.platform_firms(id,name,slug,admin_email,status,created_by)
  values(v_firm_id,v_name,v_slug,v_email,'provisioning',(select auth.uid()));
  insert into control.tenant_licenses(firm_id,plan_code,status)
  values(v_firm_id,'pending','pending');
  v_origin_token := gen_random_uuid()::text;
  insert into control.tenant_origins(firm_id,origin_id,canonical_origin,status,verification_method,verification_token_hash,verification_token)
  values(v_firm_id,'tekgo-primary',v_origin,'pending','dns_txt',
    encode(extensions.digest(convert_to(v_origin_token,'UTF8'),'sha256'),'hex'),v_origin_token);
  insert into control.provisioning_jobs(firm_id,idempotency_key,request_fingerprint,requested_by,requested_template_version,requested_region)
  values(v_firm_id,p_idempotency_key,v_fingerprint,(select auth.uid()),p_template_version,btrim(p_region))
  returning id into v_job_id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,to_state,step,outcome,metadata)
  values(v_job_id,'owner',(select auth.uid())::text,'REQUESTED','VALIDATE','completed',
    jsonb_build_object('firm_slug',v_slug,'template_version',p_template_version,'region',p_region));
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),v_firm_id,'firm.provisioning.requested','success',jsonb_build_object('job_id',v_job_id,'slug',v_slug));
  return query select v_firm_id,v_job_id,v_origin,v_origin_token;
end;
$function$;

create or replace function public.owner_list_platform_firms()
returns table (
  firm_id uuid,
  job_id uuid,
  name text,
  slug text,
  admin_email text,
  canonical_origin text,
  origin_status text,
  firm_status text,
  project_ref text,
  project_status text,
  template_version text,
  license_status text,
  provisioning_state text,
  current_step text,
  attempt_count integer,
  cost_quote_amount numeric(12,2),
  cost_quote_currency text,
  cost_quote_recurrence text,
  cost_quote_reference text,
  cost_quote_expires_at timestamptz,
  cost_approved_at timestamptz,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  return query
  select f.id,pj.id,f.name,f.slug,f.admin_email,o.canonical_origin,o.status,f.status,tp.project_ref,tp.project_status,tp.template_version,
         coalesce(l.status,'pending'),pj.state,pj.current_step,pj.attempt_count,pj.cost_quote_amount,pj.cost_quote_currency,pj.cost_quote_recurrence,pj.cost_quote_reference,pj.cost_quote_expires_at,pj.cost_approved_at,f.created_at
  from control.platform_firms f
  left join control.tenant_projects tp on tp.firm_id=f.id
  left join control.tenant_origins o on o.firm_id=f.id and o.origin_id='tekgo-primary'
  left join control.tenant_licenses l on l.firm_id=f.id
  left join control.provisioning_jobs pj on pj.firm_id=f.id
  order by f.created_at desc;
end;
$function$;


create or replace function public.owner_list_approved_releases()
returns table (
  template_version text,
  manifest_sha256 text,
  minimum_platform_version text,
  published_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  return query
  select rv.template_version,rv.manifest_sha256,rv.minimum_platform_version,rv.published_at
  from control.release_versions rv
  where rv.release_state='approved'
  order by rv.published_at desc nulls last,rv.template_version desc;
end;
$function$;

create or replace function public.owner_set_platform_firm_status(p_firm_id uuid,p_status text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_old text;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('active','suspended') then raise exception 'Invalid firm status'; end if;
  select status into v_old from control.platform_firms where id=p_firm_id for update;
  if not found then raise exception 'Firm not found'; end if;
  if p_status='active' then
    if not exists (
      select 1 from control.tenant_projects tp
      join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
      join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
      join control.tenant_admin_invitations i on i.firm_id=tp.firm_id and i.bootstrap_completed_at is not null and i.consumed_at is not null and i.admin_user_id is not null and i.admin_email_confirmed_at is not null
      where tp.firm_id=p_firm_id and tp.project_status in ('ready','suspended')
    ) then raise exception 'Firm is not eligible for activation'; end if;
  end if;
  update control.platform_firms set status=p_status,updated_at=now() where id=p_firm_id;
  update control.tenant_projects
    set project_status=case when p_status='suspended' then 'suspended' when project_status='suspended' then 'ready' else project_status end,
        updated_at=now()
    where firm_id=p_firm_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'firm.status.changed','success',jsonb_build_object('from',v_old,'to',p_status));
  return true;
end;
$function$;

create or replace function public.tenant_route_lookup(p_canonical_origin text,p_invitation_token text default null)
returns table (
  project_url text,
  publishable_key text,
  canonical_origin text,
  origin_id text,
  template_version text,
  bootstrap_required boolean
)
language sql
stable
security definer
set search_path = ''
as $function$
  select tp.project_url,tp.publishable_key,o.canonical_origin,o.origin_id,tp.template_version,(f.status='provisioning')
  from control.platform_firms f
  join control.tenant_projects tp on tp.firm_id=f.id and tp.project_status='ready'
  join control.tenant_origins o on o.firm_id=f.id and o.status='verified'
  join control.tenant_licenses l on l.firm_id=f.id and l.status in ('trial','active')
  where o.canonical_origin=p_canonical_origin
    and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    and (
      f.status='active'
      or (f.status='provisioning' and p_invitation_token is not null
        and length(p_invitation_token) between 32 and 256
        and exists (
          select 1 from control.tenant_admin_invitations i
          where i.firm_id=f.id
            and i.token_hash=encode(extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256'),'hex')
            and i.expires_at>clock_timestamp() and i.consumed_at is null and i.revoked_at is null
        )
      )
    )
  order by o.verified_at desc
  limit 1;
$function$;


create or replace function public.owner_set_provisioning_cost_quote(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text,p_reference text,p_expires_at timestamptz
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_amount is null or p_amount<0 then raise exception 'Invalid infrastructure cost quote'; end if;
  if p_currency !~ '^[A-Z]{3}$' then raise exception 'Currency must be a three-letter uppercase code'; end if;
  if p_recurrence is null or p_recurrence not in ('hourly','monthly') then raise exception 'Cost recurrence must be hourly or monthly'; end if;
  if p_reference is null or char_length(btrim(p_reference))<3 or char_length(btrim(p_reference))>160 then raise exception 'Quote reference is required'; end if;
  if p_expires_at<=now() or p_expires_at>now()+interval '48 hours' then raise exception 'Quote expiry must be within 48 hours'; end if;
  update control.provisioning_jobs
  set cost_quote_amount=p_amount,cost_quote_currency=p_currency,cost_quote_recurrence=p_recurrence,cost_quote_reference=btrim(p_reference),
      cost_quoted_at=now(),cost_quote_expires_at=p_expires_at,
      cost_approved_at=case when p_amount=0 then now() else null end,
      cost_approved_by=case when p_amount=0 then (select auth.uid()) else null end,
      updated_at=now()
  where id=p_job_id and state in ('REQUESTED','RETRYABLE_FAILED') and resource_ref is null;
  if not found then raise exception 'Provisioning job cannot accept a cost quote in its current state'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  select (select auth.uid()),j.firm_id,'provisioning.cost_quoted','success',
    jsonb_build_object('job_id',j.id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',btrim(p_reference),'auto_approved',p_amount=0)
  from control.provisioning_jobs j where j.id=p_job_id;
  return true;
end;
$function$;

create or replace function public.owner_approve_provisioning_cost(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  select * into v_job from control.provisioning_jobs where id=p_job_id for update;
  if not found then raise exception 'Provisioning job not found'; end if;
  if v_job.cost_quoted_at is null or v_job.cost_quote_expires_at<=now() then raise exception 'Infrastructure cost quote is missing or expired'; end if;
  if p_amount is null or p_currency is null or p_recurrence is null or v_job.cost_quote_amount<>p_amount or v_job.cost_quote_currency<>p_currency or v_job.cost_quote_recurrence<>p_recurrence then raise exception 'Approval does not match the current cost quote'; end if;
  if v_job.state not in ('REQUESTED','RETRYABLE_FAILED') or v_job.resource_ref is not null then raise exception 'Provisioning has already started'; end if;
  if v_job.cost_quote_amount=0 then return true; end if;
  update control.provisioning_jobs set cost_approved_at=now(),cost_approved_by=(select auth.uid()),updated_at=now() where id=p_job_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),v_job.firm_id,'provisioning.cost_approved','success',
    jsonb_build_object('job_id',p_job_id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',v_job.cost_quote_reference));
  return true;
end;
$function$;

create or replace function public.claim_provisioning_job(p_worker_id text,p_lease_seconds integer default 180)
returns table (
  job_id uuid,firm_id uuid,admin_email text,project_region text,template_version text,
  lease_token uuid,attempt_count integer
)
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype; v_token uuid;
begin
  if p_worker_id is null or btrim(p_worker_id)='' then raise exception 'Worker ID required'; end if;
  if p_lease_seconds < 30 or p_lease_seconds > 900 then raise exception 'Lease duration out of range'; end if;
  select * into v_job
  from control.provisioning_jobs j
  where j.state in ('REQUESTED','RETRYABLE_FAILED','CLAIMED','PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING')
    and j.cost_quoted_at is not null
    and j.cost_quote_expires_at > clock_timestamp()
    and (j.cost_quote_amount=0 or (j.cost_approved_at is not null and j.cost_approved_by is not null))
    and exists (select 1 from control.tenant_licenses l where l.firm_id=j.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=clock_timestamp()) and (l.ends_at is null or l.ends_at>clock_timestamp()))
    and (j.lease_expires_at is null or j.lease_expires_at < clock_timestamp())
  order by j.created_at
  for update skip locked
  limit 1;
  if not found then return; end if;
  v_token := gen_random_uuid();
  update control.provisioning_jobs
  set state='CLAIMED',worker_id=p_worker_id,lease_token=v_token,
      lease_expires_at=clock_timestamp()+make_interval(secs=>p_lease_seconds),
      attempt_count=attempt_count+1,updated_at=clock_timestamp()
  where id=v_job.id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome)
  values(v_job.id,'worker',p_worker_id,v_job.state,'CLAIMED',v_job.current_step,'started');
  return query
  select v_job.id,v_job.firm_id,f.admin_email,v_job.requested_region,
         v_job.requested_template_version,v_token,v_job.attempt_count+1
  from control.platform_firms f where f.id=v_job.firm_id;
end;
$function$;

create or replace function public.record_provisioning_step(
  p_job_id uuid,
  p_worker_id text,
  p_lease_token uuid,
  p_expected_state text,
  p_new_state text,
  p_step text,
  p_safe_error_code text default null,
  p_resource_ref text default null,
  p_metadata jsonb default '{}'::jsonb
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_firm_id uuid; v_changed integer; v_outcome text;
begin
  if p_new_state not in ('PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING','AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then
    raise exception 'Invalid provisioning state transition';
  end if;
  if jsonb_typeof(coalesce(p_metadata,'{}'::jsonb)) <> 'object' then raise exception 'Metadata must be an object'; end if;
  if p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then
    null;
  elsif not (
    (p_expected_state='CLAIMED' and p_new_state='PROJECT_CREATING') or
    (p_expected_state='PROJECT_CREATING' and p_new_state='PROJECT_READY') or
    (p_expected_state='PROJECT_READY' and p_new_state='TEMPLATE_INSTALLING') or
    (p_expected_state='TEMPLATE_INSTALLING' and p_new_state='CONFIGURING') or
    (p_expected_state='CONFIGURING' and p_new_state='VERIFYING') or
    (p_expected_state='VERIFYING' and p_new_state='AWAITING_ADMIN')
  ) then
    raise exception 'Invalid provisioning state transition';
  end if;

  if exists (select 1 from jsonb_object_keys(coalesce(p_metadata,'{}'::jsonb)) as key_row(key_name) where lower(key_name) ~ '(secret|password|token|credential|api_key|service_role)') then raise exception 'Sensitive values are not permitted in provisioning metadata'; end if;
  if p_safe_error_code is not null and p_safe_error_code !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid safe error code'; end if;
  if p_step is null or p_step !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid provisioning step'; end if;
  if p_new_state='AWAITING_ADMIN' and not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=(select j.firm_id from control.provisioning_jobs j where j.id=p_job_id)
      and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.provisioning_jobs
  set state=p_new_state,current_step=p_step,safe_error_code=p_safe_error_code,
      resource_ref=p_resource_ref,updated_at=clock_timestamp(),
      worker_id=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else worker_id end,
      lease_token=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_token end,
      lease_expires_at=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_expires_at end
  where id=p_job_id and worker_id=p_worker_id and lease_token=p_lease_token
    and lease_expires_at > clock_timestamp() and state=p_expected_state
  returning firm_id into v_firm_id;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then return false; end if;
  v_outcome := case when p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then 'failed' else 'completed' end;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,safe_error_code,resource_ref,metadata)
  values(p_job_id,'worker',p_worker_id,p_expected_state,p_new_state,p_step,v_outcome,p_safe_error_code,p_resource_ref,coalesce(p_metadata,'{}'::jsonb));
  if p_new_state='MANUAL_REVIEW' then
    update control.platform_firms set status='failed',updated_at=now() where id=v_firm_id;
  end if;
  return true;
end;
$function$;

create or replace function public.owner_set_tenant_license(
  p_firm_id uuid,p_plan_code text,p_status text,p_ends_at timestamptz default null
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('pending','trial','active','past_due','cancelled','suspended') then raise exception 'Invalid license status'; end if;
  if p_plan_code is null or btrim(p_plan_code)='' then raise exception 'Plan code required'; end if;
  update control.tenant_licenses set plan_code=btrim(p_plan_code),status=p_status,ends_at=p_ends_at,updated_at=now() where firm_id=p_firm_id;
  if not found then raise exception 'Firm license not found'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'license.updated','success',jsonb_build_object('plan',p_plan_code,'status',p_status,'ends_at',p_ends_at));
  return true;
end;
$function$;


create or replace function public.mark_tenant_origin_verified(
  p_firm_id uuid,p_origin_id text,p_verification_token text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if p_verification_token is null or length(p_verification_token)<32 or length(p_verification_token)>256 then return false; end if;
  update control.tenant_origins
  set status='verified',verified_at=clock_timestamp(),verification_token=null,verification_token_hash=null
  where firm_id=p_firm_id and origin_id=p_origin_id and status='pending'
    and verification_token_hash=encode(extensions.digest(convert_to(p_verification_token,'UTF8'),'sha256'),'hex');
  if found then
    insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
    values(null,p_firm_id,'tenant.origin_verified','success',
      jsonb_build_object('origin_id',p_origin_id,'canonical_origin',
        (select canonical_origin from control.tenant_origins where firm_id=p_firm_id and origin_id=p_origin_id)));
    return true;
  end if;
  return exists(select 1 from control.tenant_origins
    where firm_id=p_firm_id and origin_id=p_origin_id and status='verified' and verified_at is not null);
end;
$function$;

create or replace function public.create_tenant_admin_invitation(
  p_firm_id uuid,p_email text,p_token_hash text,p_expires_at timestamptz
)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare v_created_by uuid; v_invitation_id uuid;
begin
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then raise exception 'Invalid invitation token hash'; end if;
  if p_expires_at <= now() or p_expires_at > now()+interval '7 days' then raise exception 'Invitation expiry is outside the allowed window'; end if;
  select j.requested_by into v_created_by from control.provisioning_jobs j where j.firm_id=p_firm_id and j.state='AWAITING_ADMIN';
  if v_created_by is null then raise exception 'Firm is not awaiting its first administrator'; end if;
  if lower(btrim(p_email)) <> (select f.admin_email from control.platform_firms f where f.id=p_firm_id) then raise exception 'Invitation email does not match the designated administrator'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=p_firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.tenant_admin_invitations set revoked_at=now()
  where firm_id=p_firm_id and consumed_at is null and revoked_at is null and expires_at<=now();
  insert into control.tenant_admin_invitations(firm_id,email,token_hash,expires_at,created_by)
  values(p_firm_id,lower(btrim(p_email)),p_token_hash,p_expires_at,v_created_by)
  returning id into v_invitation_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values(v_created_by,p_firm_id,'tenant.admin_invited','success',jsonb_build_object('invitation_id',v_invitation_id,'email',lower(btrim(p_email))));
  return v_invitation_id;
end;
$function$;

create or replace function public.confirm_tenant_admin_bootstrap(
  p_invitation_id uuid,p_token_hash text,p_admin_user_id uuid,p_confirmed_email text,p_email_confirmed_at timestamptz
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare v_inv control.tenant_admin_invitations%rowtype; v_job_id uuid;
begin
  select * into v_inv from control.tenant_admin_invitations where id=p_invitation_id for update;
  if not found then raise exception 'Invitation not found'; end if;
  if v_inv.consumed_at is not null then return coalesce(v_inv.admin_user_id=p_admin_user_id and v_inv.bootstrap_completed_at is not null,false); end if;
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' or v_inv.revoked_at is not null or v_inv.expires_at<=now() or v_inv.token_hash<>p_token_hash then raise exception 'Invitation is invalid or expired'; end if;
  if p_admin_user_id is null or p_email_confirmed_at is null then raise exception 'Verified tenant administrator is required'; end if;
  if lower(btrim(coalesce(p_confirmed_email,''))) <> v_inv.email then raise exception 'Verified Auth email does not match the invitation'; end if;
  if p_email_confirmed_at > now() or p_email_confirmed_at < v_inv.created_at then raise exception 'Invalid email verification timestamp'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    where tp.firm_id=v_inv.firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant project or origin is not ready'; end if;
  select id into v_job_id from control.provisioning_jobs where firm_id=v_inv.firm_id and state='AWAITING_ADMIN' for update;
  if v_job_id is null then raise exception 'Tenant is not awaiting first-admin bootstrap'; end if;
  update control.tenant_admin_invitations set consumed_at=now(),admin_user_id=p_admin_user_id,admin_email_confirmed_at=p_email_confirmed_at,bootstrap_completed_at=now() where id=p_invitation_id;
  update control.provisioning_jobs set state='ACTIVE',current_step='FIRST_ADMIN_BOOTSTRAPPED',updated_at=now() where id=v_job_id;
  update control.platform_firms set status='active',updated_at=now() where id=v_inv.firm_id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,metadata)
  values(v_job_id,'system','tenant-bootstrap','AWAITING_ADMIN','ACTIVE','FIRST_ADMIN_BOOTSTRAPPED','completed',jsonb_build_object('invitation_id',p_invitation_id,'tenant_admin_user_id',p_admin_user_id));
  insert into control.platform_audit_events(firm_id,action,outcome,metadata)
  values(v_inv.firm_id,'tenant.first_admin_bootstrapped','success',jsonb_build_object('invitation_id',p_invitation_id));
  return true;
end;
$function$;

-- The central control-plane worker is trusted only through service_role RPC grants.
revoke all on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) from public,anon,authenticated,service_role;
revoke all on function public.owner_list_platform_firms() from public,anon,authenticated,service_role;
revoke all on function public.owner_list_approved_releases() from public,anon,authenticated,service_role;
revoke all on function public.owner_set_platform_firm_status(uuid,text) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_tenant_license(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) from public,anon,authenticated,service_role;
revoke all on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.mark_tenant_origin_verified(uuid,text,text) from public,anon,authenticated,service_role;
revoke all on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.tenant_route_lookup(text,text) from public,anon,authenticated,service_role;
revoke all on function public.claim_provisioning_job(text,integer) from public,anon,authenticated,service_role;
revoke all on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) from public,anon,authenticated,service_role;

grant execute on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) to authenticated;
grant execute on function public.owner_list_platform_firms() to authenticated;
grant execute on function public.owner_list_approved_releases() to authenticated;
grant execute on function public.owner_set_platform_firm_status(uuid,text) to authenticated;
grant execute on function public.owner_set_tenant_license(uuid,text,text,timestamptz) to authenticated;
grant execute on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) to authenticated;
grant execute on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) to authenticated;
grant execute on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) to service_role;
grant execute on function public.mark_tenant_origin_verified(uuid,text,text) to service_role;
grant execute on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) to service_role;
grant execute on function public.tenant_route_lookup(text,text) to anon,authenticated;
grant execute on function public.claim_provisioning_job(text,integer) to service_role;
grant execute on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) to service_role;

commit;
 then raise exception 'Invalid release bundle key'; end if;
  insert into control.release_versions(template_version,manifest_sha256,release_state,minimum_platform_version,bundle_key,bundle_sha256)
  values(p_template_version,p_manifest_sha256,'testing',p_minimum_platform_version,p_bundle_key,p_bundle_sha256)
  on conflict (template_version) do nothing;
  if not exists(select 1 from control.release_versions rv where rv.template_version=p_template_version
    and rv.manifest_sha256=p_manifest_sha256 and rv.bundle_key=p_bundle_key and rv.bundle_sha256=p_bundle_sha256
    and rv.minimum_platform_version=p_minimum_platform_version) then
    raise exception 'Template version already exists with different release content';
  end if;
  insert into control.platform_audit_events(actor_user_id,action,outcome,metadata)
  values((select auth.uid()),'template.release_registered','success',
    jsonb_build_object('template_version',p_template_version,'manifest_sha256',p_manifest_sha256,'bundle_key',p_bundle_key,'bundle_sha256',p_bundle_sha256));
  return true;
end;
$function$;

create or replace function public.owner_approve_template_release(p_template_version text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_release control.release_versions%rowtype;
  v_required text[] := array['deno_unit','tenant_app_syntax','schema_sql','tenant_bootstrap','oauth_state','clean_supabase','auth_config','storage','edge_functions','backup_restore'];
  v_missing text[];
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  select * into v_release from control.release_versions where template_version=p_template_version for update;
  if not found then raise exception 'Template release not found'; end if;
  if v_release.release_state='approved' then return true; end if;
  if v_release.release_state not in ('draft','testing') then raise exception 'Template release cannot be approved from its current state'; end if;
  select array_agg(suite_name) into v_missing
  from unnest(v_required) as required(suite_name)
  where not exists(
    select 1 from control.release_validation_runs r
    where r.template_version=v_release.template_version
      and r.manifest_sha256=v_release.manifest_sha256
      and r.test_suite=required.suite_name and r.result='passed'
  );
  if coalesce(array_length(v_missing,1),0)>0 then
    raise exception 'Release is missing passing validation suites: %',array_to_string(v_missing,', ');
  end if;
  update control.release_versions set release_state='approved',published_at=clock_timestamp()
  where template_version=p_template_version;
  insert into control.platform_audit_events(actor_user_id,action,outcome,metadata)
  values((select auth.uid()),'template.release_approved','success',
    jsonb_build_object('template_version',p_template_version,'manifest_sha256',v_release.manifest_sha256,'bundle_sha256',v_release.bundle_sha256));
  return true;
end;
$function$;

create or replace function public.owner_list_approved_releases()
returns table (
  template_version text,
  manifest_sha256 text,
  minimum_platform_version text,
  published_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  return query
  select rv.template_version,rv.manifest_sha256,rv.minimum_platform_version,rv.published_at
  from control.release_versions rv
  where rv.release_state='approved'
  order by rv.published_at desc nulls last,rv.template_version desc;
end;
$function$;

create or replace function public.owner_set_platform_firm_status(p_firm_id uuid,p_status text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_old text;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('active','suspended') then raise exception 'Invalid firm status'; end if;
  select status into v_old from control.platform_firms where id=p_firm_id for update;
  if not found then raise exception 'Firm not found'; end if;
  if p_status='active' then
    if not exists (
      select 1 from control.tenant_projects tp
      join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
      join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
      join control.tenant_admin_invitations i on i.firm_id=tp.firm_id and i.bootstrap_completed_at is not null and i.consumed_at is not null and i.admin_user_id is not null and i.admin_email_confirmed_at is not null
      where tp.firm_id=p_firm_id and tp.project_status in ('ready','suspended')
    ) then raise exception 'Firm is not eligible for activation'; end if;
  end if;
  update control.platform_firms set status=p_status,updated_at=now() where id=p_firm_id;
  update control.tenant_projects
    set project_status=case when p_status='suspended' then 'suspended' when project_status='suspended' then 'ready' else project_status end,
        updated_at=now()
    where firm_id=p_firm_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'firm.status.changed','success',jsonb_build_object('from',v_old,'to',p_status));
  return true;
end;
$function$;

create or replace function public.tenant_route_lookup(p_canonical_origin text,p_invitation_token text default null)
returns table (
  project_url text,
  publishable_key text,
  canonical_origin text,
  origin_id text,
  template_version text,
  bootstrap_required boolean
)
language sql
stable
security definer
set search_path = ''
as $function$
  select tp.project_url,tp.publishable_key,o.canonical_origin,o.origin_id,tp.template_version,(f.status='provisioning')
  from control.platform_firms f
  join control.tenant_projects tp on tp.firm_id=f.id and tp.project_status='ready'
  join control.tenant_origins o on o.firm_id=f.id and o.status='verified'
  join control.tenant_licenses l on l.firm_id=f.id and l.status in ('trial','active')
  where o.canonical_origin=p_canonical_origin
    and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    and (
      f.status='active'
      or (f.status='provisioning' and p_invitation_token is not null
        and length(p_invitation_token) between 32 and 256
        and exists (
          select 1 from control.tenant_admin_invitations i
          where i.firm_id=f.id
            and i.token_hash=encode(extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256'),'hex')
            and i.expires_at>clock_timestamp() and i.consumed_at is null and i.revoked_at is null
        )
      )
    )
  order by o.verified_at desc
  limit 1;
$function$;


create or replace function public.owner_set_provisioning_cost_quote(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text,p_reference text,p_expires_at timestamptz
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_amount is null or p_amount<0 then raise exception 'Invalid infrastructure cost quote'; end if;
  if p_currency !~ '^[A-Z]{3}$' then raise exception 'Currency must be a three-letter uppercase code'; end if;
  if p_recurrence is null or p_recurrence not in ('hourly','monthly') then raise exception 'Cost recurrence must be hourly or monthly'; end if;
  if p_reference is null or char_length(btrim(p_reference))<3 or char_length(btrim(p_reference))>160 then raise exception 'Quote reference is required'; end if;
  if p_expires_at<=now() or p_expires_at>now()+interval '48 hours' then raise exception 'Quote expiry must be within 48 hours'; end if;
  update control.provisioning_jobs
  set cost_quote_amount=p_amount,cost_quote_currency=p_currency,cost_quote_recurrence=p_recurrence,cost_quote_reference=btrim(p_reference),
      cost_quoted_at=now(),cost_quote_expires_at=p_expires_at,
      cost_approved_at=case when p_amount=0 then now() else null end,
      cost_approved_by=case when p_amount=0 then (select auth.uid()) else null end,
      updated_at=now()
  where id=p_job_id and state in ('REQUESTED','RETRYABLE_FAILED') and resource_ref is null;
  if not found then raise exception 'Provisioning job cannot accept a cost quote in its current state'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  select (select auth.uid()),j.firm_id,'provisioning.cost_quoted','success',
    jsonb_build_object('job_id',j.id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',btrim(p_reference),'auto_approved',p_amount=0)
  from control.provisioning_jobs j where j.id=p_job_id;
  return true;
end;
$function$;

create or replace function public.owner_approve_provisioning_cost(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  select * into v_job from control.provisioning_jobs where id=p_job_id for update;
  if not found then raise exception 'Provisioning job not found'; end if;
  if v_job.cost_quoted_at is null or v_job.cost_quote_expires_at<=now() then raise exception 'Infrastructure cost quote is missing or expired'; end if;
  if p_amount is null or p_currency is null or p_recurrence is null or v_job.cost_quote_amount<>p_amount or v_job.cost_quote_currency<>p_currency or v_job.cost_quote_recurrence<>p_recurrence then raise exception 'Approval does not match the current cost quote'; end if;
  if v_job.state not in ('REQUESTED','RETRYABLE_FAILED') or v_job.resource_ref is not null then raise exception 'Provisioning has already started'; end if;
  if v_job.cost_quote_amount=0 then return true; end if;
  update control.provisioning_jobs set cost_approved_at=now(),cost_approved_by=(select auth.uid()),updated_at=now() where id=p_job_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),v_job.firm_id,'provisioning.cost_approved','success',
    jsonb_build_object('job_id',p_job_id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',v_job.cost_quote_reference));
  return true;
end;
$function$;

create or replace function public.claim_provisioning_job(p_worker_id text,p_lease_seconds integer default 180)
returns table (
  job_id uuid,firm_id uuid,admin_email text,project_region text,template_version text,
  lease_token uuid,attempt_count integer
)
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype; v_token uuid;
begin
  if p_worker_id is null or btrim(p_worker_id)='' then raise exception 'Worker ID required'; end if;
  if p_lease_seconds < 30 or p_lease_seconds > 900 then raise exception 'Lease duration out of range'; end if;
  select * into v_job
  from control.provisioning_jobs j
  where j.state in ('REQUESTED','RETRYABLE_FAILED','CLAIMED','PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING')
    and j.cost_quoted_at is not null
    and j.cost_quote_expires_at > clock_timestamp()
    and (j.cost_quote_amount=0 or (j.cost_approved_at is not null and j.cost_approved_by is not null))
    and exists (select 1 from control.tenant_licenses l where l.firm_id=j.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=clock_timestamp()) and (l.ends_at is null or l.ends_at>clock_timestamp()))
    and (j.lease_expires_at is null or j.lease_expires_at < clock_timestamp())
  order by j.created_at
  for update skip locked
  limit 1;
  if not found then return; end if;
  v_token := gen_random_uuid();
  update control.provisioning_jobs
  set state='CLAIMED',worker_id=p_worker_id,lease_token=v_token,
      lease_expires_at=clock_timestamp()+make_interval(secs=>p_lease_seconds),
      attempt_count=attempt_count+1,updated_at=clock_timestamp()
  where id=v_job.id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome)
  values(v_job.id,'worker',p_worker_id,v_job.state,'CLAIMED',v_job.current_step,'started');
  return query
  select v_job.id,v_job.firm_id,f.admin_email,v_job.requested_region,
         v_job.requested_template_version,v_token,v_job.attempt_count+1
  from control.platform_firms f where f.id=v_job.firm_id;
end;
$function$;

create or replace function public.record_provisioning_step(
  p_job_id uuid,
  p_worker_id text,
  p_lease_token uuid,
  p_expected_state text,
  p_new_state text,
  p_step text,
  p_safe_error_code text default null,
  p_resource_ref text default null,
  p_metadata jsonb default '{}'::jsonb
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_firm_id uuid; v_changed integer; v_outcome text;
begin
  if p_new_state not in ('PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING','AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then
    raise exception 'Invalid provisioning state transition';
  end if;
  if jsonb_typeof(coalesce(p_metadata,'{}'::jsonb)) <> 'object' then raise exception 'Metadata must be an object'; end if;
  if p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then
    null;
  elsif not (
    (p_expected_state='CLAIMED' and p_new_state='PROJECT_CREATING') or
    (p_expected_state='PROJECT_CREATING' and p_new_state='PROJECT_READY') or
    (p_expected_state='PROJECT_READY' and p_new_state='TEMPLATE_INSTALLING') or
    (p_expected_state='TEMPLATE_INSTALLING' and p_new_state='CONFIGURING') or
    (p_expected_state='CONFIGURING' and p_new_state='VERIFYING') or
    (p_expected_state='VERIFYING' and p_new_state='AWAITING_ADMIN')
  ) then
    raise exception 'Invalid provisioning state transition';
  end if;

  if exists (select 1 from jsonb_object_keys(coalesce(p_metadata,'{}'::jsonb)) as key_row(key_name) where lower(key_name) ~ '(secret|password|token|credential|api_key|service_role)') then raise exception 'Sensitive values are not permitted in provisioning metadata'; end if;
  if p_safe_error_code is not null and p_safe_error_code !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid safe error code'; end if;
  if p_step is null or p_step !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid provisioning step'; end if;
  if p_new_state='AWAITING_ADMIN' and not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=(select j.firm_id from control.provisioning_jobs j where j.id=p_job_id)
      and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.provisioning_jobs
  set state=p_new_state,current_step=p_step,safe_error_code=p_safe_error_code,
      resource_ref=p_resource_ref,updated_at=clock_timestamp(),
      worker_id=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else worker_id end,
      lease_token=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_token end,
      lease_expires_at=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_expires_at end
  where id=p_job_id and worker_id=p_worker_id and lease_token=p_lease_token
    and lease_expires_at > clock_timestamp() and state=p_expected_state
  returning firm_id into v_firm_id;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then return false; end if;
  v_outcome := case when p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then 'failed' else 'completed' end;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,safe_error_code,resource_ref,metadata)
  values(p_job_id,'worker',p_worker_id,p_expected_state,p_new_state,p_step,v_outcome,p_safe_error_code,p_resource_ref,coalesce(p_metadata,'{}'::jsonb));
  if p_new_state='MANUAL_REVIEW' then
    update control.platform_firms set status='failed',updated_at=now() where id=v_firm_id;
  end if;
  return true;
end;
$function$;

create or replace function public.owner_set_tenant_license(
  p_firm_id uuid,p_plan_code text,p_status text,p_ends_at timestamptz default null
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('pending','trial','active','past_due','cancelled','suspended') then raise exception 'Invalid license status'; end if;
  if p_plan_code is null or btrim(p_plan_code)='' then raise exception 'Plan code required'; end if;
  update control.tenant_licenses set plan_code=btrim(p_plan_code),status=p_status,ends_at=p_ends_at,updated_at=now() where firm_id=p_firm_id;
  if not found then raise exception 'Firm license not found'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'license.updated','success',jsonb_build_object('plan',p_plan_code,'status',p_status,'ends_at',p_ends_at));
  return true;
end;
$function$;


create or replace function public.mark_tenant_origin_verified(
  p_firm_id uuid,p_origin_id text,p_verification_token text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if p_verification_token is null or length(p_verification_token)<32 or length(p_verification_token)>256 then return false; end if;
  update control.tenant_origins
  set status='verified',verified_at=clock_timestamp(),verification_token=null,verification_token_hash=null
  where firm_id=p_firm_id and origin_id=p_origin_id and status='pending'
    and verification_token_hash=encode(extensions.digest(convert_to(p_verification_token,'UTF8'),'sha256'),'hex');
  if found then
    insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
    values(null,p_firm_id,'tenant.origin_verified','success',
      jsonb_build_object('origin_id',p_origin_id,'canonical_origin',
        (select canonical_origin from control.tenant_origins where firm_id=p_firm_id and origin_id=p_origin_id)));
    return true;
  end if;
  return exists(select 1 from control.tenant_origins
    where firm_id=p_firm_id and origin_id=p_origin_id and status='verified' and verified_at is not null);
end;
$function$;

create or replace function public.create_tenant_admin_invitation(
  p_firm_id uuid,p_email text,p_token_hash text,p_expires_at timestamptz
)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare v_created_by uuid; v_invitation_id uuid;
begin
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then raise exception 'Invalid invitation token hash'; end if;
  if p_expires_at <= now() or p_expires_at > now()+interval '7 days' then raise exception 'Invitation expiry is outside the allowed window'; end if;
  select j.requested_by into v_created_by from control.provisioning_jobs j where j.firm_id=p_firm_id and j.state='AWAITING_ADMIN';
  if v_created_by is null then raise exception 'Firm is not awaiting its first administrator'; end if;
  if lower(btrim(p_email)) <> (select f.admin_email from control.platform_firms f where f.id=p_firm_id) then raise exception 'Invitation email does not match the designated administrator'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=p_firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.tenant_admin_invitations set revoked_at=now()
  where firm_id=p_firm_id and consumed_at is null and revoked_at is null and expires_at<=now();
  insert into control.tenant_admin_invitations(firm_id,email,token_hash,expires_at,created_by)
  values(p_firm_id,lower(btrim(p_email)),p_token_hash,p_expires_at,v_created_by)
  returning id into v_invitation_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values(v_created_by,p_firm_id,'tenant.admin_invited','success',jsonb_build_object('invitation_id',v_invitation_id,'email',lower(btrim(p_email))));
  return v_invitation_id;
end;
$function$;

create or replace function public.confirm_tenant_admin_bootstrap(
  p_invitation_id uuid,p_token_hash text,p_admin_user_id uuid,p_confirmed_email text,p_email_confirmed_at timestamptz
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare v_inv control.tenant_admin_invitations%rowtype; v_job_id uuid;
begin
  select * into v_inv from control.tenant_admin_invitations where id=p_invitation_id for update;
  if not found then raise exception 'Invitation not found'; end if;
  if v_inv.consumed_at is not null then return coalesce(v_inv.admin_user_id=p_admin_user_id and v_inv.bootstrap_completed_at is not null,false); end if;
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' or v_inv.revoked_at is not null or v_inv.expires_at<=now() or v_inv.token_hash<>p_token_hash then raise exception 'Invitation is invalid or expired'; end if;
  if p_admin_user_id is null or p_email_confirmed_at is null then raise exception 'Verified tenant administrator is required'; end if;
  if lower(btrim(coalesce(p_confirmed_email,''))) <> v_inv.email then raise exception 'Verified Auth email does not match the invitation'; end if;
  if p_email_confirmed_at > now() or p_email_confirmed_at < v_inv.created_at then raise exception 'Invalid email verification timestamp'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    where tp.firm_id=v_inv.firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant project or origin is not ready'; end if;
  select id into v_job_id from control.provisioning_jobs where firm_id=v_inv.firm_id and state='AWAITING_ADMIN' for update;
  if v_job_id is null then raise exception 'Tenant is not awaiting first-admin bootstrap'; end if;
  update control.tenant_admin_invitations set consumed_at=now(),admin_user_id=p_admin_user_id,admin_email_confirmed_at=p_email_confirmed_at,bootstrap_completed_at=now() where id=p_invitation_id;
  update control.provisioning_jobs set state='ACTIVE',current_step='FIRST_ADMIN_BOOTSTRAPPED',updated_at=now() where id=v_job_id;
  update control.platform_firms set status='active',updated_at=now() where id=v_inv.firm_id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,metadata)
  values(v_job_id,'system','tenant-bootstrap','AWAITING_ADMIN','ACTIVE','FIRST_ADMIN_BOOTSTRAPPED','completed',jsonb_build_object('invitation_id',p_invitation_id,'tenant_admin_user_id',p_admin_user_id));
  insert into control.platform_audit_events(firm_id,action,outcome,metadata)
  values(v_inv.firm_id,'tenant.first_admin_bootstrapped','success',jsonb_build_object('invitation_id',p_invitation_id));
  return true;
end;
$function$;

-- The central control-plane worker is trusted only through service_role RPC grants.
revoke all on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) from public,anon,authenticated,service_role;
revoke all on function public.owner_list_platform_firms() from public,anon,authenticated,service_role;
revoke all on function public.owner_list_approved_releases() from public,anon,authenticated,service_role;
revoke all on function public.owner_set_platform_firm_status(uuid,text) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_tenant_license(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) from public,anon,authenticated,service_role;
revoke all on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.mark_tenant_origin_verified(uuid,text,text) from public,anon,authenticated,service_role;
revoke all on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.tenant_route_lookup(text,text) from public,anon,authenticated,service_role;
revoke all on function public.claim_provisioning_job(text,integer) from public,anon,authenticated,service_role;
revoke all on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) from public,anon,authenticated,service_role;

grant execute on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) to authenticated;
grant execute on function public.owner_list_platform_firms() to authenticated;
grant execute on function public.owner_list_approved_releases() to authenticated;
grant execute on function public.owner_set_platform_firm_status(uuid,text) to authenticated;
grant execute on function public.owner_set_tenant_license(uuid,text,text,timestamptz) to authenticated;
grant execute on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) to authenticated;
grant execute on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) to authenticated;
grant execute on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) to service_role;
grant execute on function public.mark_tenant_origin_verified(uuid,text,text) to service_role;
grant execute on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) to service_role;
grant execute on function public.tenant_route_lookup(text,text) to anon,authenticated;
grant execute on function public.claim_provisioning_job(text,integer) to service_role;
grant execute on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) to service_role;

commit;
 and canonical_origin=lower(canonical_origin)),
  check ((verification_token is null) = (verification_token_hash is null)),
  check (status <> 'pending' or verification_token_hash is not null),
  check (status <> 'verified' or (verified_at is not null and verification_token_hash is null)),
  unique (firm_id, origin_id)
);

create table control.tenant_licenses (
  firm_id uuid primary key references control.platform_firms(id) on delete restrict,
  plan_code text not null,
  status text not null default 'pending'
    check (status in ('pending','trial','active','past_due','cancelled','suspended')),
  starts_at timestamptz,
  ends_at timestamptz,
  updated_at timestamptz not null default now()
);

create table control.release_versions (
  template_version text primary key,
  manifest_sha256 text not null check (manifest_sha256 ~ '^[0-9a-f]{64}$'),
  release_state text not null default 'draft'
    check (release_state in ('draft','testing','approved','retired')),
  minimum_platform_version text not null,
  published_at timestamptz,
  created_at timestamptz not null default now()
);

create table control.provisioning_jobs (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null unique references control.platform_firms(id) on delete restrict,
  idempotency_key uuid not null unique,
  request_fingerprint text not null,
  cost_quote_amount numeric(12,2),
  cost_quote_currency text,
  cost_quote_recurrence text,
  cost_quote_reference text,
  cost_quoted_at timestamptz,
  cost_quote_expires_at timestamptz,
  cost_approved_at timestamptz,
  cost_approved_by uuid references auth.users(id) on delete restrict,
  requested_by uuid not null references auth.users(id) on delete restrict,
  requested_template_version text not null references control.release_versions(template_version),
  requested_region text not null,
  state text not null default 'REQUESTED'
    check (state in ('REQUESTED','CLAIMED','PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING','AWAITING_ADMIN','ACTIVE','RETRYABLE_FAILED','MANUAL_REVIEW','SUSPENDED')),
  current_step text not null default 'VALIDATE',
  attempt_count integer not null default 0 check (attempt_count >= 0),
  worker_id text,
  lease_token uuid,
  lease_expires_at timestamptz,
  safe_error_code text,
  resource_ref text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((worker_id is null) = (lease_token is null)),
  check ((lease_token is null) = (lease_expires_at is null)),
  check ((cost_quote_amount is null and cost_quote_currency is null and cost_quote_recurrence is null and cost_quoted_at is null and cost_quote_expires_at is null) or
         (cost_quote_amount >= 0 and cost_quote_currency ~ '^[A-Z]{3}$' and cost_quote_recurrence in ('hourly','monthly') and cost_quoted_at is not null and cost_quote_expires_at > cost_quoted_at)),
  check ((cost_approved_at is null) = (cost_approved_by is null))
);

create index provisioning_jobs_claim_idx
  on control.provisioning_jobs (state, created_at)
  where state in ('REQUESTED','RETRYABLE_FAILED');

create table control.provisioning_events (
  id bigint generated always as identity primary key,
  job_id uuid not null references control.provisioning_jobs(id) on delete restrict,
  actor_kind text not null check (actor_kind in ('owner','worker','system')),
  actor_id text,
  from_state text,
  to_state text,
  step text not null,
  outcome text not null check (outcome in ('started','completed','failed','retry','manual_review')),
  safe_error_code text,
  resource_ref text,
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata)='object'),
  created_at timestamptz not null default now()
);
create index provisioning_events_job_time_idx
  on control.provisioning_events (job_id, created_at desc);

create table control.tenant_admin_invitations (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid not null references control.platform_firms(id) on delete restrict,
  email text not null check (email = lower(btrim(email))),
  token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  expires_at timestamptz not null,
  consumed_at timestamptz,
  admin_user_id uuid,
  admin_email_confirmed_at timestamptz,
  bootstrap_completed_at timestamptz,
  revoked_at timestamptz,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  check (expires_at > created_at)
);
create unique index tenant_admin_invitation_one_pending_idx
  on control.tenant_admin_invitations (firm_id)
  where consumed_at is null and revoked_at is null;

create table control.platform_audit_events (
  id bigint generated always as identity primary key,
  actor_user_id uuid references auth.users(id) on delete set null,
  firm_id uuid references control.platform_firms(id) on delete set null,
  action text not null check (char_length(action) between 1 and 100),
  outcome text not null check (outcome in ('success','denied','failed')),
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata)='object'),
  created_at timestamptz not null default now()
);
create index platform_audit_firm_time_idx
  on control.platform_audit_events (firm_id, created_at desc);

-- Control-plane tables are never directly exposed to browser roles.
do $$
declare t record;
begin
  for t in select tablename from pg_tables where schemaname='control' loop
    execute format('alter table control.%I enable row level security', t.tablename);
    execute format('revoke all on table control.%I from public, anon, authenticated', t.tablename);
    execute format('grant all on table control.%I to service_role', t.tablename);
  end loop;
end
$$;

create or replace function control.is_platform_owner()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1 from control.platform_owners po
    where po.user_id = (select auth.uid())
      and coalesce((select auth.jwt()->>'aal'),'aal1') = 'aal2'
  );
$function$;
revoke all on function control.is_platform_owner() from public, anon, authenticated, service_role;
grant execute on function control.is_platform_owner() to postgres, service_role;

create or replace function public.owner_create_firm_request(
  p_name text,
  p_slug text,
  p_admin_email text,
  p_region text,
  p_template_version text,
  p_canonical_origin text,
  p_idempotency_key uuid
)
returns table (firm_id uuid, job_id uuid, canonical_origin text, verification_token text)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_name text := btrim(coalesce(p_name,''));
  v_slug text := lower(btrim(coalesce(p_slug,'')));
  v_email text := lower(btrim(coalesce(p_admin_email,'')));
  v_fingerprint text;
  v_origin text := lower(btrim(coalesce(p_canonical_origin,'')));
  v_origin_token text;
  v_existing control.provisioning_jobs%rowtype;
  v_firm_id uuid;
  v_job_id uuid;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if char_length(v_name) < 2 or char_length(v_name) > 120 then raise exception 'Invalid firm name'; end if;
  if v_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$' then raise exception 'Invalid firm slug'; end if;
  if v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then raise exception 'Invalid administrator email'; end if;
  if p_region is null or btrim(p_region)='' then raise exception 'A project region is required'; end if;
  if v_origin !~ '^https://[^/?#@]+$' then raise exception 'Canonical origin must be an HTTPS origin without path, query, fragment or credentials'; end if;
  if p_idempotency_key is null then raise exception 'An idempotency key is required'; end if;
  if not exists (select 1 from control.release_versions rv where rv.template_version=p_template_version and rv.release_state='approved') then
    raise exception 'The requested template release is not approved';
  end if;
  v_fingerprint := pg_catalog.md5(concat_ws('|',v_name,v_slug,v_email,p_region,p_template_version,v_origin));
  select * into v_existing from control.provisioning_jobs j where j.idempotency_key=p_idempotency_key;
  if found then
    if v_existing.request_fingerprint <> v_fingerprint then raise exception 'Idempotency key was already used for a different request'; end if;
    return query
      select v_existing.firm_id,v_existing.id,o.canonical_origin,o.verification_token
      from control.tenant_origins o where o.firm_id=v_existing.firm_id and o.origin_id='tekgo-primary';
    return;
  end if;
  v_firm_id := gen_random_uuid();
  insert into control.platform_firms(id,name,slug,admin_email,status,created_by)
  values(v_firm_id,v_name,v_slug,v_email,'provisioning',(select auth.uid()));
  insert into control.tenant_licenses(firm_id,plan_code,status)
  values(v_firm_id,'pending','pending');
  v_origin_token := gen_random_uuid()::text;
  insert into control.tenant_origins(firm_id,origin_id,canonical_origin,status,verification_method,verification_token_hash,verification_token)
  values(v_firm_id,'tekgo-primary',v_origin,'pending','dns_txt',
    encode(extensions.digest(convert_to(v_origin_token,'UTF8'),'sha256'),'hex'),v_origin_token);
  insert into control.provisioning_jobs(firm_id,idempotency_key,request_fingerprint,requested_by,requested_template_version,requested_region)
  values(v_firm_id,p_idempotency_key,v_fingerprint,(select auth.uid()),p_template_version,btrim(p_region))
  returning id into v_job_id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,to_state,step,outcome,metadata)
  values(v_job_id,'owner',(select auth.uid())::text,'REQUESTED','VALIDATE','completed',
    jsonb_build_object('firm_slug',v_slug,'template_version',p_template_version,'region',p_region));
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),v_firm_id,'firm.provisioning.requested','success',jsonb_build_object('job_id',v_job_id,'slug',v_slug));
  return query select v_firm_id,v_job_id,v_origin,v_origin_token;
end;
$function$;

create or replace function public.owner_list_platform_firms()
returns table (
  firm_id uuid,
  job_id uuid,
  name text,
  slug text,
  admin_email text,
  canonical_origin text,
  origin_status text,
  firm_status text,
  project_ref text,
  project_status text,
  template_version text,
  license_status text,
  provisioning_state text,
  current_step text,
  attempt_count integer,
  cost_quote_amount numeric(12,2),
  cost_quote_currency text,
  cost_quote_recurrence text,
  cost_quote_reference text,
  cost_quote_expires_at timestamptz,
  cost_approved_at timestamptz,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  return query
  select f.id,pj.id,f.name,f.slug,f.admin_email,o.canonical_origin,o.status,f.status,tp.project_ref,tp.project_status,tp.template_version,
         coalesce(l.status,'pending'),pj.state,pj.current_step,pj.attempt_count,pj.cost_quote_amount,pj.cost_quote_currency,pj.cost_quote_recurrence,pj.cost_quote_reference,pj.cost_quote_expires_at,pj.cost_approved_at,f.created_at
  from control.platform_firms f
  left join control.tenant_projects tp on tp.firm_id=f.id
  left join control.tenant_origins o on o.firm_id=f.id and o.origin_id='tekgo-primary'
  left join control.tenant_licenses l on l.firm_id=f.id
  left join control.provisioning_jobs pj on pj.firm_id=f.id
  order by f.created_at desc;
end;
$function$;


create or replace function public.owner_list_approved_releases()
returns table (
  template_version text,
  manifest_sha256 text,
  minimum_platform_version text,
  published_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  return query
  select rv.template_version,rv.manifest_sha256,rv.minimum_platform_version,rv.published_at
  from control.release_versions rv
  where rv.release_state='approved'
  order by rv.published_at desc nulls last,rv.template_version desc;
end;
$function$;

create or replace function public.owner_set_platform_firm_status(p_firm_id uuid,p_status text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_old text;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('active','suspended') then raise exception 'Invalid firm status'; end if;
  select status into v_old from control.platform_firms where id=p_firm_id for update;
  if not found then raise exception 'Firm not found'; end if;
  if p_status='active' then
    if not exists (
      select 1 from control.tenant_projects tp
      join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now()) and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
      join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
      join control.tenant_admin_invitations i on i.firm_id=tp.firm_id and i.bootstrap_completed_at is not null and i.consumed_at is not null and i.admin_user_id is not null and i.admin_email_confirmed_at is not null
      where tp.firm_id=p_firm_id and tp.project_status in ('ready','suspended')
    ) then raise exception 'Firm is not eligible for activation'; end if;
  end if;
  update control.platform_firms set status=p_status,updated_at=now() where id=p_firm_id;
  update control.tenant_projects
    set project_status=case when p_status='suspended' then 'suspended' when project_status='suspended' then 'ready' else project_status end,
        updated_at=now()
    where firm_id=p_firm_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'firm.status.changed','success',jsonb_build_object('from',v_old,'to',p_status));
  return true;
end;
$function$;

create or replace function public.tenant_route_lookup(p_canonical_origin text,p_invitation_token text default null)
returns table (
  project_url text,
  publishable_key text,
  canonical_origin text,
  origin_id text,
  template_version text,
  bootstrap_required boolean
)
language sql
stable
security definer
set search_path = ''
as $function$
  select tp.project_url,tp.publishable_key,o.canonical_origin,o.origin_id,tp.template_version,(f.status='provisioning')
  from control.platform_firms f
  join control.tenant_projects tp on tp.firm_id=f.id and tp.project_status='ready'
  join control.tenant_origins o on o.firm_id=f.id and o.status='verified'
  join control.tenant_licenses l on l.firm_id=f.id and l.status in ('trial','active')
  where o.canonical_origin=p_canonical_origin
    and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    and (
      f.status='active'
      or (f.status='provisioning' and p_invitation_token is not null
        and length(p_invitation_token) between 32 and 256
        and exists (
          select 1 from control.tenant_admin_invitations i
          where i.firm_id=f.id
            and i.token_hash=encode(extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256'),'hex')
            and i.expires_at>clock_timestamp() and i.consumed_at is null and i.revoked_at is null
        )
      )
    )
  order by o.verified_at desc
  limit 1;
$function$;


create or replace function public.owner_set_provisioning_cost_quote(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text,p_reference text,p_expires_at timestamptz
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_amount is null or p_amount<0 then raise exception 'Invalid infrastructure cost quote'; end if;
  if p_currency !~ '^[A-Z]{3}$' then raise exception 'Currency must be a three-letter uppercase code'; end if;
  if p_recurrence is null or p_recurrence not in ('hourly','monthly') then raise exception 'Cost recurrence must be hourly or monthly'; end if;
  if p_reference is null or char_length(btrim(p_reference))<3 or char_length(btrim(p_reference))>160 then raise exception 'Quote reference is required'; end if;
  if p_expires_at<=now() or p_expires_at>now()+interval '48 hours' then raise exception 'Quote expiry must be within 48 hours'; end if;
  update control.provisioning_jobs
  set cost_quote_amount=p_amount,cost_quote_currency=p_currency,cost_quote_recurrence=p_recurrence,cost_quote_reference=btrim(p_reference),
      cost_quoted_at=now(),cost_quote_expires_at=p_expires_at,
      cost_approved_at=case when p_amount=0 then now() else null end,
      cost_approved_by=case when p_amount=0 then (select auth.uid()) else null end,
      updated_at=now()
  where id=p_job_id and state in ('REQUESTED','RETRYABLE_FAILED') and resource_ref is null;
  if not found then raise exception 'Provisioning job cannot accept a cost quote in its current state'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  select (select auth.uid()),j.firm_id,'provisioning.cost_quoted','success',
    jsonb_build_object('job_id',j.id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',btrim(p_reference),'auto_approved',p_amount=0)
  from control.provisioning_jobs j where j.id=p_job_id;
  return true;
end;
$function$;

create or replace function public.owner_approve_provisioning_cost(
  p_job_id uuid,p_amount numeric,p_currency text,p_recurrence text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype;
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  select * into v_job from control.provisioning_jobs where id=p_job_id for update;
  if not found then raise exception 'Provisioning job not found'; end if;
  if v_job.cost_quoted_at is null or v_job.cost_quote_expires_at<=now() then raise exception 'Infrastructure cost quote is missing or expired'; end if;
  if p_amount is null or p_currency is null or p_recurrence is null or v_job.cost_quote_amount<>p_amount or v_job.cost_quote_currency<>p_currency or v_job.cost_quote_recurrence<>p_recurrence then raise exception 'Approval does not match the current cost quote'; end if;
  if v_job.state not in ('REQUESTED','RETRYABLE_FAILED') or v_job.resource_ref is not null then raise exception 'Provisioning has already started'; end if;
  if v_job.cost_quote_amount=0 then return true; end if;
  update control.provisioning_jobs set cost_approved_at=now(),cost_approved_by=(select auth.uid()),updated_at=now() where id=p_job_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),v_job.firm_id,'provisioning.cost_approved','success',
    jsonb_build_object('job_id',p_job_id,'amount',p_amount,'currency',p_currency,'recurrence',p_recurrence,'reference',v_job.cost_quote_reference));
  return true;
end;
$function$;

create or replace function public.claim_provisioning_job(p_worker_id text,p_lease_seconds integer default 180)
returns table (
  job_id uuid,firm_id uuid,admin_email text,project_region text,template_version text,
  lease_token uuid,attempt_count integer
)
language plpgsql
security definer
set search_path = ''
as $function$
declare v_job control.provisioning_jobs%rowtype; v_token uuid;
begin
  if p_worker_id is null or btrim(p_worker_id)='' then raise exception 'Worker ID required'; end if;
  if p_lease_seconds < 30 or p_lease_seconds > 900 then raise exception 'Lease duration out of range'; end if;
  select * into v_job
  from control.provisioning_jobs j
  where j.state in ('REQUESTED','RETRYABLE_FAILED','CLAIMED','PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING')
    and j.cost_quoted_at is not null
    and j.cost_quote_expires_at > clock_timestamp()
    and (j.cost_quote_amount=0 or (j.cost_approved_at is not null and j.cost_approved_by is not null))
    and exists (select 1 from control.tenant_licenses l where l.firm_id=j.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=clock_timestamp()) and (l.ends_at is null or l.ends_at>clock_timestamp()))
    and (j.lease_expires_at is null or j.lease_expires_at < clock_timestamp())
  order by j.created_at
  for update skip locked
  limit 1;
  if not found then return; end if;
  v_token := gen_random_uuid();
  update control.provisioning_jobs
  set state='CLAIMED',worker_id=p_worker_id,lease_token=v_token,
      lease_expires_at=clock_timestamp()+make_interval(secs=>p_lease_seconds),
      attempt_count=attempt_count+1,updated_at=clock_timestamp()
  where id=v_job.id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome)
  values(v_job.id,'worker',p_worker_id,v_job.state,'CLAIMED',v_job.current_step,'started');
  return query
  select v_job.id,v_job.firm_id,f.admin_email,v_job.requested_region,
         v_job.requested_template_version,v_token,v_job.attempt_count+1
  from control.platform_firms f where f.id=v_job.firm_id;
end;
$function$;

create or replace function public.record_provisioning_step(
  p_job_id uuid,
  p_worker_id text,
  p_lease_token uuid,
  p_expected_state text,
  p_new_state text,
  p_step text,
  p_safe_error_code text default null,
  p_resource_ref text default null,
  p_metadata jsonb default '{}'::jsonb
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_firm_id uuid; v_changed integer; v_outcome text;
begin
  if p_new_state not in ('PROJECT_CREATING','PROJECT_READY','TEMPLATE_INSTALLING','CONFIGURING','VERIFYING','AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then
    raise exception 'Invalid provisioning state transition';
  end if;
  if jsonb_typeof(coalesce(p_metadata,'{}'::jsonb)) <> 'object' then raise exception 'Metadata must be an object'; end if;
  if p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then
    null;
  elsif not (
    (p_expected_state='CLAIMED' and p_new_state='PROJECT_CREATING') or
    (p_expected_state='PROJECT_CREATING' and p_new_state='PROJECT_READY') or
    (p_expected_state='PROJECT_READY' and p_new_state='TEMPLATE_INSTALLING') or
    (p_expected_state='TEMPLATE_INSTALLING' and p_new_state='CONFIGURING') or
    (p_expected_state='CONFIGURING' and p_new_state='VERIFYING') or
    (p_expected_state='VERIFYING' and p_new_state='AWAITING_ADMIN')
  ) then
    raise exception 'Invalid provisioning state transition';
  end if;

  if exists (select 1 from jsonb_object_keys(coalesce(p_metadata,'{}'::jsonb)) as key_row(key_name) where lower(key_name) ~ '(secret|password|token|credential|api_key|service_role)') then raise exception 'Sensitive values are not permitted in provisioning metadata'; end if;
  if p_safe_error_code is not null and p_safe_error_code !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid safe error code'; end if;
  if p_step is null or p_step !~ '^[A-Z0-9_]{1,64}$' then raise exception 'Invalid provisioning step'; end if;
  if p_new_state='AWAITING_ADMIN' and not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=(select j.firm_id from control.provisioning_jobs j where j.id=p_job_id)
      and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.provisioning_jobs
  set state=p_new_state,current_step=p_step,safe_error_code=p_safe_error_code,
      resource_ref=p_resource_ref,updated_at=clock_timestamp(),
      worker_id=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else worker_id end,
      lease_token=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_token end,
      lease_expires_at=case when p_new_state in ('AWAITING_ADMIN','RETRYABLE_FAILED','MANUAL_REVIEW') then null else lease_expires_at end
  where id=p_job_id and worker_id=p_worker_id and lease_token=p_lease_token
    and lease_expires_at > clock_timestamp() and state=p_expected_state
  returning firm_id into v_firm_id;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then return false; end if;
  v_outcome := case when p_new_state in ('RETRYABLE_FAILED','MANUAL_REVIEW') then 'failed' else 'completed' end;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,safe_error_code,resource_ref,metadata)
  values(p_job_id,'worker',p_worker_id,p_expected_state,p_new_state,p_step,v_outcome,p_safe_error_code,p_resource_ref,coalesce(p_metadata,'{}'::jsonb));
  if p_new_state='MANUAL_REVIEW' then
    update control.platform_firms set status='failed',updated_at=now() where id=v_firm_id;
  end if;
  return true;
end;
$function$;

create or replace function public.owner_set_tenant_license(
  p_firm_id uuid,p_plan_code text,p_status text,p_ends_at timestamptz default null
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('pending','trial','active','past_due','cancelled','suspended') then raise exception 'Invalid license status'; end if;
  if p_plan_code is null or btrim(p_plan_code)='' then raise exception 'Plan code required'; end if;
  update control.tenant_licenses set plan_code=btrim(p_plan_code),status=p_status,ends_at=p_ends_at,updated_at=now() where firm_id=p_firm_id;
  if not found then raise exception 'Firm license not found'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'license.updated','success',jsonb_build_object('plan',p_plan_code,'status',p_status,'ends_at',p_ends_at));
  return true;
end;
$function$;


create or replace function public.mark_tenant_origin_verified(
  p_firm_id uuid,p_origin_id text,p_verification_token text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if p_verification_token is null or length(p_verification_token)<32 or length(p_verification_token)>256 then return false; end if;
  update control.tenant_origins
  set status='verified',verified_at=clock_timestamp(),verification_token=null,verification_token_hash=null
  where firm_id=p_firm_id and origin_id=p_origin_id and status='pending'
    and verification_token_hash=encode(extensions.digest(convert_to(p_verification_token,'UTF8'),'sha256'),'hex');
  if found then
    insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
    values(null,p_firm_id,'tenant.origin_verified','success',
      jsonb_build_object('origin_id',p_origin_id,'canonical_origin',
        (select canonical_origin from control.tenant_origins where firm_id=p_firm_id and origin_id=p_origin_id)));
    return true;
  end if;
  return exists(select 1 from control.tenant_origins
    where firm_id=p_firm_id and origin_id=p_origin_id and status='verified' and verified_at is not null);
end;
$function$;

create or replace function public.create_tenant_admin_invitation(
  p_firm_id uuid,p_email text,p_token_hash text,p_expires_at timestamptz
)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare v_created_by uuid; v_invitation_id uuid;
begin
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then raise exception 'Invalid invitation token hash'; end if;
  if p_expires_at <= now() or p_expires_at > now()+interval '7 days' then raise exception 'Invitation expiry is outside the allowed window'; end if;
  select j.requested_by into v_created_by from control.provisioning_jobs j where j.firm_id=p_firm_id and j.state='AWAITING_ADMIN';
  if v_created_by is null then raise exception 'Firm is not awaiting its first administrator'; end if;
  if lower(btrim(p_email)) <> (select f.admin_email from control.platform_firms f where f.id=p_firm_id) then raise exception 'Invitation email does not match the designated administrator'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active')
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    where tp.firm_id=p_firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant is not ready for administrator invitation'; end if;
  update control.tenant_admin_invitations set revoked_at=now()
  where firm_id=p_firm_id and consumed_at is null and revoked_at is null and expires_at<=now();
  insert into control.tenant_admin_invitations(firm_id,email,token_hash,expires_at,created_by)
  values(p_firm_id,lower(btrim(p_email)),p_token_hash,p_expires_at,v_created_by)
  returning id into v_invitation_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values(v_created_by,p_firm_id,'tenant.admin_invited','success',jsonb_build_object('invitation_id',v_invitation_id,'email',lower(btrim(p_email))));
  return v_invitation_id;
end;
$function$;

create or replace function public.confirm_tenant_admin_bootstrap(
  p_invitation_id uuid,p_token_hash text,p_admin_user_id uuid,p_confirmed_email text,p_email_confirmed_at timestamptz
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare v_inv control.tenant_admin_invitations%rowtype; v_job_id uuid;
begin
  select * into v_inv from control.tenant_admin_invitations where id=p_invitation_id for update;
  if not found then raise exception 'Invitation not found'; end if;
  if v_inv.consumed_at is not null then return coalesce(v_inv.admin_user_id=p_admin_user_id and v_inv.bootstrap_completed_at is not null,false); end if;
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' or v_inv.revoked_at is not null or v_inv.expires_at<=now() or v_inv.token_hash<>p_token_hash then raise exception 'Invitation is invalid or expired'; end if;
  if p_admin_user_id is null or p_email_confirmed_at is null then raise exception 'Verified tenant administrator is required'; end if;
  if lower(btrim(coalesce(p_confirmed_email,''))) <> v_inv.email then raise exception 'Verified Auth email does not match the invitation'; end if;
  if p_email_confirmed_at > now() or p_email_confirmed_at < v_inv.created_at then raise exception 'Invalid email verification timestamp'; end if;
  if not exists (
    select 1 from control.tenant_projects tp
    join control.tenant_origins o on o.firm_id=tp.firm_id and o.status='verified' and o.verified_at is not null
    join control.tenant_licenses l on l.firm_id=tp.firm_id and l.status in ('trial','active') and (l.starts_at is null or l.starts_at<=now()) and (l.ends_at is null or l.ends_at>now())
    where tp.firm_id=v_inv.firm_id and tp.project_status='ready'
  ) then raise exception 'Tenant project or origin is not ready'; end if;
  select id into v_job_id from control.provisioning_jobs where firm_id=v_inv.firm_id and state='AWAITING_ADMIN' for update;
  if v_job_id is null then raise exception 'Tenant is not awaiting first-admin bootstrap'; end if;
  update control.tenant_admin_invitations set consumed_at=now(),admin_user_id=p_admin_user_id,admin_email_confirmed_at=p_email_confirmed_at,bootstrap_completed_at=now() where id=p_invitation_id;
  update control.provisioning_jobs set state='ACTIVE',current_step='FIRST_ADMIN_BOOTSTRAPPED',updated_at=now() where id=v_job_id;
  update control.platform_firms set status='active',updated_at=now() where id=v_inv.firm_id;
  insert into control.provisioning_events(job_id,actor_kind,actor_id,from_state,to_state,step,outcome,metadata)
  values(v_job_id,'system','tenant-bootstrap','AWAITING_ADMIN','ACTIVE','FIRST_ADMIN_BOOTSTRAPPED','completed',jsonb_build_object('invitation_id',p_invitation_id,'tenant_admin_user_id',p_admin_user_id));
  insert into control.platform_audit_events(firm_id,action,outcome,metadata)
  values(v_inv.firm_id,'tenant.first_admin_bootstrapped','success',jsonb_build_object('invitation_id',p_invitation_id));
  return true;
end;
$function$;

-- The central control-plane worker is trusted only through service_role RPC grants.
revoke all on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) from public,anon,authenticated,service_role;
revoke all on function public.owner_list_platform_firms() from public,anon,authenticated,service_role;
revoke all on function public.owner_list_approved_releases() from public,anon,authenticated,service_role;
revoke all on function public.owner_set_platform_firm_status(uuid,text) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_tenant_license(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) from public,anon,authenticated,service_role;
revoke all on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.mark_tenant_origin_verified(uuid,text,text) from public,anon,authenticated,service_role;
revoke all on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) from public,anon,authenticated,service_role;
revoke all on function public.tenant_route_lookup(text,text) from public,anon,authenticated,service_role;
revoke all on function public.claim_provisioning_job(text,integer) from public,anon,authenticated,service_role;
revoke all on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) from public,anon,authenticated,service_role;

grant execute on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) to authenticated;
grant execute on function public.owner_list_platform_firms() to authenticated;
grant execute on function public.owner_list_approved_releases() to authenticated;
grant execute on function public.owner_set_platform_firm_status(uuid,text) to authenticated;
grant execute on function public.owner_set_tenant_license(uuid,text,text,timestamptz) to authenticated;
grant execute on function public.owner_set_provisioning_cost_quote(uuid,numeric,text,text,text,timestamptz) to authenticated;
grant execute on function public.owner_approve_provisioning_cost(uuid,numeric,text,text) to authenticated;
grant execute on function public.create_tenant_admin_invitation(uuid,text,text,timestamptz) to service_role;
grant execute on function public.mark_tenant_origin_verified(uuid,text,text) to service_role;
grant execute on function public.confirm_tenant_admin_bootstrap(uuid,text,uuid,text,timestamptz) to service_role;
grant execute on function public.tenant_route_lookup(text,text) to anon,authenticated;
grant execute on function public.claim_provisioning_job(text,integer) to service_role;
grant execute on function public.record_provisioning_step(uuid,text,uuid,text,text,text,text,text,jsonb) to service_role;

commit;
