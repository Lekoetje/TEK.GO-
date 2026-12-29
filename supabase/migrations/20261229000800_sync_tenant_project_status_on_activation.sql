-- Keep tenant project lifecycle state in sync with platform activation.
-- Activation is still blocked unless the independent tenant connection was verified.

begin;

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
    raise exception 'Platform owner access required' using errcode='42501';
  end if;
  if p_firm_id is null or p_status not in ('active','suspended') then
    raise exception 'A firm and valid status are required' using errcode='22023';
  end if;

  select f.status into v_old_status
    from control.platform_firms f
   where f.id=p_firm_id
   for update;
  if not found then
    raise exception 'Firm not found' using errcode='P0002';
  end if;

  if p_status='active' and not exists (
    select 1
      from control.tenant_projects tp
     where tp.firm_id=p_firm_id
       and tp.connection_status='verified'
       and tp.connection_checked_at is not null
  ) then
    raise exception 'The firm Supabase connection has not been verified';
  end if;

  update control.platform_firms
     set status=p_status,updated_at=clock_timestamp()
   where id=p_firm_id;

  update control.tenant_projects
     set project_status=case
           when p_status='suspended' then 'suspended'
           when p_status='active' then 'ready'
           else project_status
         end,
         updated_at=clock_timestamp()
   where firm_id=p_firm_id;

  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'firm.status.changed','success',
         jsonb_build_object('from',v_old_status,'to',p_status));
  return true;
end;
$function$;

create or replace function public.owner_set_platform_firm_status(
  p_firm_id uuid,
  p_status text
)
returns boolean
language sql
security invoker
set search_path = ''
as $function$
  select control.owner_set_platform_firm_status(p_firm_id,p_status);
$function$;

commit;
