-- TEK.Go Owners Platform: tenant database readiness reporting.
-- A project is not marked ready merely because its Supabase project was registered.
-- The provisioning worker must report all required checks while holding its active VERIFYING lease.
begin;

alter table control.tenant_projects
  add column if not exists readiness_status text not null default 'pending',
  add column if not exists readiness_checked_at timestamptz,
  add column if not exists readiness_report jsonb not null default '{}'::jsonb;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'control.tenant_projects'::regclass
      and conname = 'tenant_projects_readiness_status_check'
  ) then
    alter table control.tenant_projects
      add constraint tenant_projects_readiness_status_check
      check (readiness_status in ('pending','ready','blocked'));
  end if;
end;
$$;

create table if not exists control.tenant_readiness_reports (
  id bigint generated always as identity primary key,
  firm_id uuid not null references control.platform_firms(id) on delete cascade,
  project_ref text not null,
  template_version text not null,
  provisioning_job_id uuid not null references control.provisioning_jobs(id) on delete cascade,
  worker_id text not null,
  readiness_status text not null check (readiness_status in ('ready','blocked')),
  checks jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  constraint tenant_readiness_reports_checks_object check (jsonb_typeof(checks) = 'object')
);

create index if not exists tenant_readiness_reports_firm_created_idx
  on control.tenant_readiness_reports(firm_id, created_at desc);

alter table control.tenant_readiness_reports enable row level security;
revoke all on control.tenant_readiness_reports from public, anon, authenticated;

-- Prevent project registration or an ordinary metadata update from claiming readiness.
-- Only a successful, recorded readiness report for this exact project/template can do so.
create or replace function control.enforce_tenant_project_readiness()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.readiness_status <> 'ready'
     or not exists (
       select 1
       from control.tenant_readiness_reports r
       where r.firm_id = new.firm_id
         and r.project_ref = new.project_ref
         and r.template_version = new.template_version
         and r.readiness_status = 'ready'
         and r.checks = new.readiness_report
     ) then
    new.readiness_status := case when new.readiness_status = 'blocked' then 'blocked' else 'pending' end;
    new.project_status := 'provisioning';
  elsif new.project_status <> 'suspended' then
    new.project_status := 'ready';
  end if;
  return new;
end;
$function$;

drop trigger if exists tenant_projects_enforce_readiness on control.tenant_projects;
create trigger tenant_projects_enforce_readiness
before insert or update of project_status, readiness_status, readiness_report, project_ref, template_version
on control.tenant_projects
for each row execute function control.enforce_tenant_project_readiness();

create or replace function control.record_tenant_readiness(
  p_job_id uuid,
  p_worker_id text,
  p_lease_token uuid,
  p_project_ref text,
  p_template_version text,
  p_checks jsonb
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_job control.provisioning_jobs%rowtype;
  v_firm_id uuid;
  v_status text;
  v_required text[] := array['database','schema','security','storage','auth','functions'];
  v_key text;
  v_ready boolean := true;
begin
  if p_job_id is null or p_lease_token is null
     or p_worker_id is null or btrim(p_worker_id) = '' then
    raise exception 'A valid provisioning worker lease is required' using errcode = '22023';
  end if;
  if jsonb_typeof(p_checks) <> 'object' then
    raise exception 'Readiness report must be a JSON object' using errcode = '22023';
  end if;
  if (select count(*) from jsonb_object_keys(p_checks)) <> 6 then
    raise exception 'Readiness report must contain exactly six checks' using errcode = '22023';
  end if;

  foreach v_key in array v_required loop
    if not (p_checks ? v_key) or jsonb_typeof(p_checks -> v_key) <> 'boolean' then
      raise exception 'Readiness report contains a missing or invalid check: %', v_key using errcode = '22023';
    end if;
    if (p_checks ->> v_key) <> 'true' then
      v_ready := false;
    end if;
  end loop;

  select * into v_job
  from control.provisioning_jobs j
  where j.id = p_job_id
    and j.worker_id = p_worker_id
    and j.lease_token = p_lease_token
    and j.lease_expires_at > clock_timestamp()
    and j.state = 'VERIFYING'
  for update;

  if not found then
    raise exception 'Provisioning lease is invalid, expired, or not in VERIFYING state' using errcode = '42501';
  end if;

  if p_template_version is distinct from v_job.requested_template_version
     or not exists (
       select 1 from control.tenant_projects tp
       where tp.firm_id = v_job.firm_id
         and tp.project_ref = p_project_ref
         and tp.template_version = p_template_version
     ) then
    raise exception 'Readiness report does not match the registered tenant project' using errcode = '22023';
  end if;

  v_status := case when v_ready then 'ready' else 'blocked' end;

  insert into control.tenant_readiness_reports(
    firm_id, project_ref, template_version, provisioning_job_id,
    worker_id, readiness_status, checks
  ) values (
    v_job.firm_id, p_project_ref, p_template_version, p_job_id,
    p_worker_id, v_status, p_checks
  );

  update control.tenant_projects
     set readiness_status = v_status,
         readiness_checked_at = clock_timestamp(),
         readiness_report = p_checks,
         updated_at = clock_timestamp()
   where firm_id = v_job.firm_id;

  insert into control.provisioning_events(
    job_id, actor_kind, actor_id, from_state, to_state,
    step, outcome, safe_error_code, resource_ref, metadata
  ) values (
    p_job_id, 'worker', p_worker_id, 'VERIFYING', 'VERIFYING',
    'TENANT_READINESS',
    case when v_ready then 'completed' else 'failed' end,
    case when v_ready then null else 'TENANT_READINESS_FAILED' end,
    p_project_ref,
    jsonb_build_object('readiness_status', v_status, 'checks', p_checks)
  );

  return v_ready;
end;
$function$;

create or replace function control.owner_list_platform_readiness()
returns table (
  firm_id uuid,
  readiness_status text,
  readiness_checked_at timestamptz,
  readiness_report jsonb
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode = '42501';
  end if;

  return query
  select tp.firm_id, tp.readiness_status, tp.readiness_checked_at, tp.readiness_report
  from control.tenant_projects tp
  order by tp.updated_at desc;
end;
$function$;

create or replace function public.owner_list_platform_readiness()
returns table (
  firm_id uuid,
  readiness_status text,
  readiness_checked_at timestamptz,
  readiness_report jsonb
)
language sql
stable
security invoker
set search_path = ''
as $function$
  select * from control.owner_list_platform_readiness();
$function$;

create or replace function public.record_tenant_readiness(
  p_job_id uuid,
  p_worker_id text,
  p_lease_token uuid,
  p_project_ref text,
  p_template_version text,
  p_checks jsonb
)
returns boolean
language sql
security invoker
set search_path = ''
as $function$
  select control.record_tenant_readiness(
    p_job_id, p_worker_id, p_lease_token,
    p_project_ref, p_template_version, p_checks
  );
$function$;

revoke all on function control.enforce_tenant_project_readiness() from public, anon, authenticated;
revoke all on function control.record_tenant_readiness(uuid,text,uuid,text,text,jsonb) from public, anon, authenticated;
revoke all on function control.owner_list_platform_readiness() from public, anon;
revoke all on function public.record_tenant_readiness(uuid,text,uuid,text,text,jsonb) from public, anon, authenticated;
revoke all on function public.owner_list_platform_readiness() from public, anon;

grant usage on schema control to authenticated, service_role;
grant execute on function control.owner_list_platform_readiness() to authenticated;
grant execute on function public.owner_list_platform_readiness() to authenticated;
grant execute on function control.record_tenant_readiness(uuid,text,uuid,text,text,jsonb) to service_role;
grant execute on function public.record_tenant_readiness(uuid,text,uuid,text,text,jsonb) to service_role;

commit;
