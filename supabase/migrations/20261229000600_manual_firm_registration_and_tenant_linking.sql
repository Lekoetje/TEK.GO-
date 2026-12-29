-- TEK.Go Owners Platform: manual tenant registration and connection metadata.
-- Owners Dashboard creates only a firm registry record and an access key.
-- Tenant Supabase projects are created and configured independently by the firm owner.

begin;

alter table control.platform_firms
  alter column admin_email drop not null,
  add column if not exists access_key text;

update control.platform_firms
   set access_key = replace(gen_random_uuid()::text, '-', '')
 where access_key is null;

alter table control.platform_firms
  alter column access_key set not null;

create unique index if not exists platform_firms_access_key_uidx
  on control.platform_firms(access_key);

-- Manual connections do not use the automated provisioning secret bundle.
alter table control.tenant_projects
  alter column secret_bundle_ref drop not null;

create or replace function control.owner_register_firm(p_name text)
returns table(firm_id uuid, firm_name text, access_key text, firm_status text)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_name text := btrim(coalesce(p_name,''));
  v_id uuid := gen_random_uuid();
  v_slug text;
  v_key text := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode = '42501';
  end if;
  if char_length(v_name) < 2 or char_length(v_name) > 120 then
    raise exception 'Firm name must be between 2 and 120 characters' using errcode = '22023';
  end if;

  v_slug := trim(both '-' from regexp_replace(lower(v_name), '[^a-z0-9]+', '-', 'g'));
  if v_slug = '' then v_slug := 'firm'; end if;
  v_slug := left(v_slug, 90) || '-' || left(replace(v_id::text, '-', ''), 8);

  insert into control.platform_firms(id,name,slug,admin_email,status,created_by,access_key)
  values(v_id,v_name,v_slug,null,'provisioning',(select auth.uid()),v_key);

  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),v_id,'firm.registered','success',
         jsonb_build_object('name',v_name,'registration_mode','manual_tenant_setup'));

  return query select v_id,v_name,v_key,'provisioning'::text;
end;
$function$;

create or replace function public.owner_register_firm(p_name text)
returns table(firm_id uuid, firm_name text, access_key text, firm_status text)
language sql
security invoker
set search_path = ''
as $function$
  select * from control.owner_register_firm(p_name);
$function$;

create or replace function control.owner_list_platform_access_keys()
returns table(firm_id uuid, access_key text)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode = '42501';
  end if;
  return query select f.id,f.access_key from control.platform_firms f order by f.created_at desc;
end;
$function$;

create or replace function public.owner_list_platform_access_keys()
returns table(firm_id uuid, access_key text)
language sql
stable
security invoker
set search_path = ''
as $function$
  select * from control.owner_list_platform_access_keys();
$function$;

drop function if exists public.owner_link_tenant_project(uuid,text,text,text);
drop function if exists control.owner_link_tenant_project(uuid,text,text,text);

create or replace function control.owner_link_tenant_project(
  p_firm_id uuid, p_project_ref text, p_region text,
  p_publishable_key text, p_template_version text
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_ref text := lower(btrim(coalesce(p_project_ref,'')));
  v_region text := lower(btrim(coalesce(p_region,'')));
  v_key text := btrim(coalesce(p_publishable_key,''));
  v_template text := btrim(coalesce(p_template_version,''));
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode = '42501';
  end if;
  if p_firm_id is null then raise exception 'Firm ID is required' using errcode = '22023'; end if;
  if v_ref !~ '^[a-z0-9]{20}$' then raise exception 'Invalid Supabase project reference' using errcode = '22023'; end if;
  if v_region !~ '^[a-z0-9-]{3,32}$' then raise exception 'Invalid Supabase project region' using errcode = '22023'; end if;
  if length(v_key) <= 10 or length(v_key) > 4096 then raise exception 'Enter the public publishable or anon key for this project' using errcode = '22023'; end if;
  if v_template !~ '^[0-9]+\.[0-9]+\.[0-9]+$' then
    raise exception 'Enter a valid TEK.Go template version (major.minor.patch)' using errcode = '22023';
  end if;
  if not exists (select 1 from control.platform_firms f where f.id=p_firm_id) then
    raise exception 'Firm not found' using errcode = 'P0002';
  end if;
  if exists (select 1 from control.tenant_projects tp where tp.project_ref=v_ref and tp.firm_id<>p_firm_id) then
    raise exception 'This Supabase project is already linked to another firm' using errcode = '23505';
  end if;

  insert into control.tenant_projects(
    firm_id,project_ref,project_url,publishable_key,secret_bundle_ref,
    region,template_version,project_status,readiness_status,
    readiness_checked_at,readiness_report,updated_at
  ) values (
    p_firm_id,v_ref,'https://'||v_ref||'.supabase.co',v_key,null,
    v_region,v_template,'creating','pending',null,'{}'::jsonb,clock_timestamp()
  )
  on conflict (firm_id) do update set
    project_ref=excluded.project_ref,
    project_url=excluded.project_url,
    publishable_key=excluded.publishable_key,
    secret_bundle_ref=null,
    region=excluded.region,
    template_version=excluded.template_version,
    project_status='creating',
    readiness_status='pending',
    readiness_checked_at=null,
    readiness_report='{}'::jsonb,
    updated_at=clock_timestamp();

  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'tenant.project.linked','success',
    jsonb_build_object('project_ref',v_ref,'region',v_region,'template_version',v_template,
                       'connection_mode','manual_public_key'));
end;
$function$;

create or replace function public.owner_link_tenant_project(
  p_firm_id uuid,p_project_ref text,p_region text,
  p_publishable_key text,p_template_version text
)
returns void
language sql
security invoker
set search_path = ''
as $function$
  select control.owner_link_tenant_project(
    p_firm_id,p_project_ref,p_region,p_publishable_key,p_template_version
  );
$function$;

-- Manual tenant activation requires a verified tenant connection only.
create or replace function control.owner_set_platform_firm_status(
  p_firm_id uuid,
  p_status text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_old_status text;
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode = '42501';
  end if;
  if p_firm_id is null then raise exception 'Firm ID is required' using errcode = '22023'; end if;
  if p_status not in ('active','suspended') then
    raise exception 'Status must be active or suspended' using errcode = '22023';
  end if;

  select f.status into v_old_status
    from control.platform_firms f where f.id=p_firm_id for update;
  if not found then raise exception 'Firm not found' using errcode = 'P0002'; end if;

  if p_status='active' and not exists (
    select 1 from control.tenant_projects tp
     where tp.firm_id=p_firm_id
       and tp.project_status in ('ready','suspended')
       and tp.readiness_status='ready'
       and tp.readiness_checked_at is not null
  ) then
    raise exception 'Firm connection has not been verified successfully';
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

revoke all on function control.owner_register_firm(text) from public,anon;
grant execute on function control.owner_register_firm(text) to authenticated;
revoke all on function public.owner_register_firm(text) from public,anon;
grant execute on function public.owner_register_firm(text) to authenticated;

revoke all on function control.owner_list_platform_access_keys() from public,anon;
grant execute on function control.owner_list_platform_access_keys() to authenticated;
revoke all on function public.owner_list_platform_access_keys() from public,anon;
grant execute on function public.owner_list_platform_access_keys() to authenticated;

revoke all on function control.owner_link_tenant_project(uuid,text,text,text,text) from public,anon;
grant execute on function control.owner_link_tenant_project(uuid,text,text,text,text) to authenticated;
revoke all on function public.owner_link_tenant_project(uuid,text,text,text,text) from public,anon;
grant execute on function public.owner_link_tenant_project(uuid,text,text,text,text) to authenticated;

revoke all on function control.owner_set_platform_firm_status(uuid,text) from public,anon;
grant execute on function control.owner_set_platform_firm_status(uuid,text) to authenticated;
revoke all on function public.owner_set_platform_firm_status(uuid,text) from public,anon;
grant execute on function public.owner_set_platform_firm_status(uuid,text) to authenticated;

commit;
 then
    raise exception 'Enter a valid TEK.Go template version (major.minor.patch)' using errcode = '22023';
  end if;
  if not exists (select 1 from control.platform_firms f where f.id=p_firm_id) then
    raise exception 'Firm not found' using errcode = 'P0002';
  end if;
  if exists (select 1 from control.tenant_projects tp where tp.project_ref=v_ref and tp.firm_id<>p_firm_id) then
    raise exception 'This Supabase project is already linked to another firm' using errcode = '23505';
  end if;

  insert into control.tenant_projects(
    firm_id,project_ref,project_url,publishable_key,secret_bundle_ref,
    region,template_version,project_status,readiness_status,
    readiness_checked_at,readiness_report,updated_at
  ) values (
    p_firm_id,v_ref,'https://'||v_ref||'.supabase.co',v_key,null,
    v_region,v_template,'creating','pending',null,'{}'::jsonb,clock_timestamp()
  )
  on conflict (firm_id) do update set
    project_ref=excluded.project_ref,
    project_url=excluded.project_url,
    publishable_key=excluded.publishable_key,
    secret_bundle_ref=null,
    region=excluded.region,
    template_version=excluded.template_version,
    project_status='creating',
    readiness_status='pending',
    readiness_checked_at=null,
    readiness_report='{}'::jsonb,
    updated_at=clock_timestamp();

  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'tenant.project.linked','success',
    jsonb_build_object('project_ref',v_ref,'region',v_region,'template_version',v_template,
                       'connection_mode','manual_public_key'));
end;
$function$;

create or replace function public.owner_link_tenant_project(
  p_firm_id uuid,p_project_ref text,p_region text,
  p_publishable_key text,p_template_version text
)
returns void
language sql
security invoker
set search_path = ''
as $function$
  select control.owner_link_tenant_project(
    p_firm_id,p_project_ref,p_region,p_publishable_key,p_template_version
  );
$function$;

-- Manual tenant activation requires a verified tenant connection only.
create or replace function control.owner_set_platform_firm_status(
  p_firm_id uuid,
  p_status text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_old_status text;
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode = '42501';
  end if;
  if p_firm_id is null then raise exception 'Firm ID is required' using errcode = '22023'; end if;
  if p_status not in ('active','suspended') then
    raise exception 'Status must be active or suspended' using errcode = '22023';
  end if;

  select f.status into v_old_status
    from control.platform_firms f where f.id=p_firm_id for update;
  if not found then raise exception 'Firm not found' using errcode = 'P0002'; end if;

  if p_status='active' and not exists (
    select 1 from control.tenant_projects tp
     where tp.firm_id=p_firm_id
       and tp.project_status in ('ready','suspended')
       and tp.readiness_status='ready'
       and tp.readiness_checked_at is not null
  ) then
    raise exception 'Firm connection has not been verified successfully';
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

revoke all on function control.owner_register_firm(text) from public,anon;
grant execute on function control.owner_register_firm(text) to authenticated;
revoke all on function public.owner_register_firm(text) from public,anon;
grant execute on function public.owner_register_firm(text) to authenticated;

revoke all on function control.owner_list_platform_access_keys() from public,anon;
grant execute on function control.owner_list_platform_access_keys() to authenticated;
revoke all on function public.owner_list_platform_access_keys() from public,anon;
grant execute on function public.owner_list_platform_access_keys() to authenticated;

revoke all on function control.owner_link_tenant_project(uuid,text,text,text,text) from public,anon;
grant execute on function control.owner_link_tenant_project(uuid,text,text,text,text) to authenticated;
revoke all on function public.owner_link_tenant_project(uuid,text,text,text,text) from public,anon;
grant execute on function public.owner_link_tenant_project(uuid,text,text,text,text) to authenticated;

revoke all on function control.owner_set_platform_firm_status(uuid,text) from public,anon;
grant execute on function control.owner_set_platform_firm_status(uuid,text) to authenticated;
revoke all on function public.owner_set_platform_firm_status(uuid,text) from public,anon;
grant execute on function public.owner_set_platform_firm_status(uuid,text) to authenticated;

commit;
