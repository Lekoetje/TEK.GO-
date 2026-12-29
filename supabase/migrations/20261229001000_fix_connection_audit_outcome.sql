-- Connection audit outcomes must match the control-plane audit enum/check constraint.

begin;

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
  values(null,p_firm_id,'tenant.connection.checked',
         case when p_connection_status='verified' then 'success' else 'failed' end,
         jsonb_build_object('project_ref',p_project_ref,
                            'connection_status',p_connection_status,
                            'report',p_report));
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


revoke all on function control.owner_record_tenant_connection_check(uuid,text,text,jsonb) from public,anon,authenticated;
grant execute on function control.owner_record_tenant_connection_check(uuid,text,text,jsonb) to service_role;
revoke all on function public.owner_record_tenant_connection_check(uuid,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.owner_record_tenant_connection_check(uuid,text,text,jsonb) to service_role;

commit;
