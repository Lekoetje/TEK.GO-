-- TEK.Go Owners Platform: securely register an existing tenant Supabase project.
-- Saves metadata only. It does not connect to, inspect, or mutate the tenant database.
begin;

create or replace function control.owner_link_tenant_project(
  p_firm_id uuid, p_project_ref text, p_region text, p_template_version text
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_ref text := lower(btrim(coalesce(p_project_ref,'')));
  v_region text := lower(btrim(coalesce(p_region,'')));
  v_template text := btrim(coalesce(p_template_version,''));
  v_firm control.platform_firms%rowtype;
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode = '42501';
  end if;
  if p_firm_id is null then raise exception 'Firm ID is required' using errcode = '22023'; end if;
  if v_ref !~ '^[a-z0-9]{20}$' then raise exception 'Invalid Supabase project reference' using errcode = '22023'; end if;
  if v_region !~ '^[a-z0-9-]{3,32}$' then raise exception 'Invalid Supabase project region' using errcode = '22023'; end if;
  if not exists (select 1 from control.release_versions r where r.template_version=v_template and r.release_state='approved') then
    raise exception 'The firm template release is not approved' using errcode = '22023';
  end if;
  select * into v_firm from control.platform_firms f where f.id=p_firm_id for update;
  if not found then raise exception 'Firm not found' using errcode = 'P0002'; end if;
  if exists (select 1 from control.tenant_projects tp where tp.project_ref=v_ref and tp.firm_id<>p_firm_id) then
    raise exception 'This Supabase project is already linked to another firm' using errcode = '23505';
  end if;

  insert into control.tenant_projects(
    firm_id,project_ref,project_url,region,template_version,project_status,
    readiness_status,readiness_checked_at,readiness_report,updated_at
  ) values (
    p_firm_id,v_ref,'https://'||v_ref||'.supabase.co',v_region,v_template,
    'creating','pending',null,'{}'::jsonb,clock_timestamp()
  )
  on conflict (firm_id) do update set
    project_ref=excluded.project_ref,project_url=excluded.project_url,
    region=excluded.region,template_version=excluded.template_version,
    project_status='creating',readiness_status='pending',
    readiness_checked_at=null,readiness_report='{}'::jsonb,
    updated_at=clock_timestamp();

  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'tenant.project.linked','success',
    jsonb_build_object('project_ref',v_ref,'region',v_region,'template_version',v_template));
end;
$function$;

create or replace function public.owner_link_tenant_project(
  p_firm_id uuid,p_project_ref text,p_region text,p_template_version text
)
returns void language sql security invoker set search_path = ''
as $function$
  select control.owner_link_tenant_project(p_firm_id,p_project_ref,p_region,p_template_version);
$function$;

revoke all on function control.owner_link_tenant_project(uuid,text,text,text) from public,anon;
grant execute on function control.owner_link_tenant_project(uuid,text,text,text) to authenticated;
revoke all on function public.owner_link_tenant_project(uuid,text,text,text) from public,anon;
grant execute on function public.owner_link_tenant_project(uuid,text,text,text) to authenticated;

commit;
