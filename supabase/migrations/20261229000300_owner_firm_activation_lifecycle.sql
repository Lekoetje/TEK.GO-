-- TEK.Go Owners Platform: explicit firm activation and suspension lifecycle.
-- Activation is owner-triggered and only succeeds after tenant readiness checks pass.
-- This migration changes control-plane metadata only; it never accesses tenant records.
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
    raise exception 'Platform owner access required' using errcode = '42501';
  end if;

  if p_firm_id is null then
    raise exception 'Firm ID is required' using errcode = '22023';
  end if;

  if p_status is null or p_status not in ('active','suspended') then
    raise exception 'Status must be active or suspended' using errcode = '22023';
  end if;

  select f.status
    into v_old_status
    from control.platform_firms f
   where f.id = p_firm_id
   for update;

  if not found then
    raise exception 'Firm not found' using errcode = 'P0002';
  end if;

  if p_status = 'active' then
    if not exists (
      select 1
        from control.tenant_projects tp
        join control.tenant_licenses l
          on l.firm_id = tp.firm_id
         and l.status in ('trial','active')
         and (l.starts_at is null or l.starts_at <= now())
         and (l.ends_at is null or l.ends_at > now())
        join control.tenant_origins o
          on o.firm_id = tp.firm_id
         and o.origin_id = 'tekgo-primary'
         and o.status = 'verified'
         and o.verified_at is not null
        join control.tenant_admin_invitations i
          on i.firm_id = tp.firm_id
         and i.revoked_at is null
         and i.consumed_at is not null
         and i.admin_user_id is not null
         and i.admin_email_confirmed_at is not null
         and i.bootstrap_completed_at is not null
       where tp.firm_id = p_firm_id
         and tp.project_status in ('ready','suspended')
         and tp.readiness_status = 'ready'
         and tp.readiness_checked_at is not null
    ) then
      raise exception 'Firm is not ready: verify its project, app origin, active license and first administrator setup before activation';
    end if;
  end if;

  update control.platform_firms
     set status = p_status,
         updated_at = now()
   where id = p_firm_id;

  update control.tenant_projects
     set project_status = case
           when p_status = 'suspended' then 'suspended'
           when p_status = 'active' and project_status = 'suspended' then 'ready'
           else project_status
         end,
         updated_at = now()
   where firm_id = p_firm_id;

  insert into control.platform_audit_events(
    actor_user_id,firm_id,action,outcome,metadata
  )
  values(
    (select auth.uid()),
    p_firm_id,
    'firm.status.changed',
    'success',
    jsonb_build_object('from',v_old_status,'to',p_status)
  );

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

grant usage on schema control to authenticated;
grant execute on function control.is_platform_owner() to authenticated;
revoke all on function control.owner_set_platform_firm_status(uuid,text) from public,anon;
grant execute on function control.owner_set_platform_firm_status(uuid,text) to authenticated;
revoke all on function public.owner_set_platform_firm_status(uuid,text) from public,anon;
grant execute on function public.owner_set_platform_firm_status(uuid,text) to authenticated;

commit;
