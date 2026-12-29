-- TEK.Go Owners Platform: verified manual tenant connection status.
-- Verification checks the tenant's public Supabase API and expected TEK.Go schema.
-- It does not read tenant records or change the tenant project.

begin;

alter table control.tenant_projects
  add column if not exists connection_status text not null default 'pending',
  add column if not exists connection_checked_at timestamptz,
  add column if not exists connection_report jsonb not null default '{}'::jsonb;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid='control.tenant_projects'::regclass
      and conname='tenant_projects_connection_status_check'
  ) then
    alter table control.tenant_projects
      add constraint tenant_projects_connection_status_check
      check (connection_status in ('pending','verified','failed'));
  end if;
end;
$$;

create or replace function control.reset_tenant_connection_on_change()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  if new.project_ref is distinct from old.project_ref
     or new.project_url is distinct from old.project_url
     or new.publishable_key is distinct from old.publishable_key
     or new.region is distinct from old.region
     or new.template_version is distinct from old.template_version then
    new.connection_status := 'pending';
    new.connection_checked_at := null;
    new.connection_report := '{}'::jsonb;
  end if;
  return new;
end;
$function$;

drop trigger if exists tenant_projects_reset_connection_on_change on control.tenant_projects;
create trigger tenant_projects_reset_connection_on_change
before update of project_ref,project_url,publishable_key,region,template_version
on control.tenant_projects
for each row execute function control.reset_tenant_connection_on_change();

create or replace function control.owner_get_tenant_verification_target(p_firm_id uuid)
returns table(project_ref text,project_url text,publishable_key text,template_version text)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode='42501';
  end if;
  return query
    select tp.project_ref,tp.project_url,tp.publishable_key,tp.template_version
      from control.tenant_projects tp
     where tp.firm_id=p_firm_id;
end;
$function$;

create or replace function public.owner_get_tenant_verification_target(p_firm_id uuid)
returns table(project_ref text,project_url text,publishable_key text,template_version text)
language sql
stable
security invoker
set search_path = ''
as $function$
  select * from control.owner_get_tenant_verification_target(p_firm_id);
$function$;

create or replace function control.owner_list_platform_connection_status()
returns table(firm_id uuid,connection_status text,connection_checked_at timestamptz,connection_report jsonb)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode='42501';
  end if;
  return query
    select tp.firm_id,tp.connection_status,tp.connection_checked_at,tp.connection_report
      from control.tenant_projects tp
     order by tp.updated_at desc;
end;
$function$;

create or replace function public.owner_list_platform_connection_status()
returns table(firm_id uuid,connection_status text,connection_checked_at timestamptz,connection_report jsonb)
language sql
stable
security invoker
set search_path = ''
as $function$
  select * from control.owner_list_platform_connection_status();
$function$;

create or replace function control.owner_record_tenant_connection_check(
  p_firm_id uuid,p_project_ref text,p_connection_status text,p_report jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if coalesce((select auth.jwt())->>'role','') <> 'service_role' then
    raise exception 'Service role required' using errcode='42501';
  end if;
  if p_connection_status not in ('verified','failed') then
    raise exception 'Invalid connection status' using errcode='22023';
  end if;
  if jsonb_typeof(p_report) <> 'object' then
    raise exception 'Connection report must be an object' using errcode='22023';
  end if;
  update control.tenant_projects
     set connection_status=p_connection_status,
         connection_checked_at=clock_timestamp(),
         connection_report=p_report,
         updated_at=clock_timestamp()
   where firm_id=p_firm_id and project_ref=p_project_ref;
  if not found then
    raise exception 'Registered tenant project was not found' using errcode='P0002';
  end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values(null,p_firm_id,'tenant.connection.checked',p_connection_status,
         jsonb_build_object('project_ref',p_project_ref,'report',p_report));
end;
$function$;

create or replace function public.owner_record_tenant_connection_check(
  p_firm_id uuid,p_project_ref text,p_connection_status text,p_report jsonb
)
returns void
language sql
security invoker
set search_path = ''
as $function$
  select control.owner_record_tenant_connection_check(
    p_firm_id,p_project_ref,p_connection_status,p_report
  );
$function$;

create or replace function control.owner_set_platform_firm_status(p_firm_id uuid,p_status text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare v_old_status text;
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode='42501';
  end if;
  if p_firm_id is null or p_status not in ('active','suspended') then
    raise exception 'A firm and valid status are required' using errcode='22023';
  end if;
  select f.status into v_old_status from control.platform_firms f
   where f.id=p_firm_id for update;
  if not found then raise exception 'Firm not found' using errcode='P0002'; end if;
  if p_status='active' and not exists(
    select 1 from control.tenant_projects tp
     where tp.firm_id=p_firm_id and tp.connection_status='verified'
       and tp.connection_checked_at is not null
  ) then
    raise exception 'The firm's Supabase connection has not been verified';
  end if;
  update control.platform_firms set status=p_status,updated_at=clock_timestamp()
   where id=p_firm_id;
  update control.tenant_projects
     set project_status=case when p_status='suspended' then 'suspended'
       when p_status='active' and project_status='suspended' then 'ready'
       else project_status end,
       updated_at=clock_timestamp()
   where firm_id=p_firm_id;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'firm.status.changed','success',
         jsonb_build_object('from',v_old_status,'to',p_status));
  return true;
end;
$function$;

create or replace function public.owner_set_platform_firm_status(p_firm_id uuid,p_status text)
returns boolean
language sql
security invoker
set search_path = ''
as $function$
  select control.owner_set_platform_firm_status(p_firm_id,p_status);
$function$;

revoke all on function control.reset_tenant_connection_on_change() from public,anon,authenticated;\nrevoke all on function control.owner_get_tenant_verification_target(uuid) from public,anon;
grant execute on function control.owner_get_tenant_verification_target(uuid) to authenticated;
revoke all on function public.owner_get_tenant_verification_target(uuid) from public,anon;
grant execute on function public.owner_get_tenant_verification_target(uuid) to authenticated;

revoke all on function control.owner_list_platform_connection_status() from public,anon;
grant execute on function control.owner_list_platform_connection_status() to authenticated;
revoke all on function public.owner_list_platform_connection_status() from public,anon;
grant execute on function public.owner_list_platform_connection_status() to authenticated;

revoke all on function control.owner_record_tenant_connection_check(uuid,text,text,jsonb) from public,anon,authenticated;
grant execute on function control.owner_record_tenant_connection_check(uuid,text,text,jsonb) to service_role;
revoke all on function public.owner_record_tenant_connection_check(uuid,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.owner_record_tenant_connection_check(uuid,text,text,jsonb) to service_role;

revoke all on function control.owner_set_platform_firm_status(uuid,text) from public,anon;
grant execute on function control.owner_set_platform_firm_status(uuid,text) to authenticated;
revoke all on function public.owner_set_platform_firm_status(uuid,text) from public,anon;
grant execute on function public.owner_set_platform_firm_status(uuid,text) to authenticated;

commit;
