-- TEK.Go Owners Platform: platform registry management RPCs.
-- This migration is scoped to the control-plane project only. It does not touch tenant projects.
begin;

create or replace function control.owner_list_platform_firms()
returns table (
  id uuid,
  name text,
  slug text,
  admin_email text,
  status text,
  created_at timestamptz,
  project_ref text,
  project_url text,
  region text,
  template_version text,
  project_status text
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode = '42501';
  end if;

  return query
  select f.id, f.name, f.slug, f.admin_email, f.status, f.created_at,
         p.project_ref, p.project_url, p.region, p.template_version, p.project_status
  from control.platform_firms f
  left join control.tenant_projects p on p.firm_id = f.id
  order by f.created_at desc;
end;
$$;

create or replace function control.owner_update_platform_firm(
  p_firm_id uuid,
  p_name text,
  p_admin_email text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode = '42501';
  end if;

  if p_firm_id is null then
    raise exception 'Firm ID is required' using errcode = '22023';
  end if;
  if nullif(btrim(coalesce(p_name, '')), '') is null then
    raise exception 'Firm name is required' using errcode = '22023';
  end if;
  if nullif(btrim(coalesce(p_admin_email, '')), '') is null
     or btrim(p_admin_email) !~* '^[A-Z0-9.!#$%&''*+/=?^_`{|}~-]+@[A-Z0-9.-]+\.[A-Z]{2,}
         updated_at = now()
   where id = p_firm_id;

  if not found then
    raise exception 'Firm not found' using errcode = 'P0002';
  end if;

  insert into control.platform_audit_events(actor_user_id, firm_id, action, outcome, metadata)
  values ((select auth.uid()), p_firm_id, 'firm.updated', 'success',
          jsonb_build_object('name', btrim(p_name), 'admin_email', lower(btrim(p_admin_email))));
end;
$$;

create or replace function control.owner_set_platform_firm_status(
  p_firm_id uuid,
  p_status text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode = '42501';
  end if;
  if p_firm_id is null then
    raise exception 'Firm ID is required' using errcode = '22023';
  end if;
  if p_status is null or p_status not in ('active', 'suspended') then
    raise exception 'Status must be active or suspended' using errcode = '22023';
  end if;

  update control.platform_firms
     set status = p_status, updated_at = now()
   where id = p_firm_id;

  if not found then
    raise exception 'Firm not found' using errcode = 'P0002';
  end if;

  insert into control.platform_audit_events(actor_user_id, firm_id, action, outcome, metadata)
  values ((select auth.uid()), p_firm_id, 'firm.status_changed', 'success',
          jsonb_build_object('status', p_status));
end;
$$;

create or replace function control.owner_delete_platform_firm(p_firm_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode = '42501';
  end if;
  if p_firm_id is null then
    raise exception 'Firm ID is required' using errcode = '22023';
  end if;

  if exists (select 1 from control.tenant_projects where firm_id = p_firm_id)
     or exists (select 1 from control.provisioning_jobs where firm_id = p_firm_id)
     or exists (select 1 from control.tenant_admin_invitations where firm_id = p_firm_id)
     or exists (select 1 from control.tenant_licenses where firm_id = p_firm_id) then
    raise exception 'This firm has linked platform records. Suspend it instead of deleting it.' using errcode = '23503';
  end if;

  delete from control.platform_firms where id = p_firm_id;
  if not found then
    raise exception 'Firm not found' using errcode = 'P0002';
  end if;

  insert into control.platform_audit_events(actor_user_id, firm_id, action, outcome, metadata)
  values ((select auth.uid()), null, 'firm.deleted', 'success',
          jsonb_build_object('firm_id', p_firm_id));
end;
$$;

create or replace function control.owner_list_platform_activity(p_limit integer default 100)
returns table (
  id bigint,
  firm_id uuid,
  firm_name text,
  action text,
  outcome text,
  metadata jsonb,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode = '42501';
  end if;

  return query
  select a.id, a.firm_id, f.name, a.action, a.outcome, a.metadata, a.created_at
  from control.platform_audit_events a
  left join control.platform_firms f on f.id = a.firm_id
  order by a.created_at desc
  limit greatest(1, least(coalesce(p_limit, 100), 500));
end;
$$;

grant usage on schema control to authenticated;
grant execute on function control.is_platform_owner() to authenticated;

revoke all on function control.owner_list_platform_firms() from public, anon;
revoke all on function control.owner_update_platform_firm(uuid,text,text) from public, anon;
revoke all on function control.owner_set_platform_firm_status(uuid,text) from public, anon;
revoke all on function control.owner_delete_platform_firm(uuid) from public, anon;
revoke all on function control.owner_list_platform_activity(integer) from public, anon;

grant execute on function control.owner_list_platform_firms() to authenticated;
grant execute on function control.owner_update_platform_firm(uuid,text,text) to authenticated;
grant execute on function control.owner_set_platform_firm_status(uuid,text) to authenticated;
grant execute on function control.owner_delete_platform_firm(uuid) to authenticated;
grant execute on function control.owner_list_platform_activity(integer) to authenticated;

commit;
 then
    raise exception 'A valid admin email is required' using errcode = '22023';
  end if;

  update control.platform_firms
     set name = btrim(p_name),
         admin_email = lower(btrim(p_admin_email)),
         updated_at = now()
   where id = p_firm_id;

  if not found then
    raise exception 'Firm not found' using errcode = 'P0002';
  end if;

  insert into control.platform_audit_events(actor_user_id, firm_id, action, outcome, metadata)
  values ((select auth.uid()), p_firm_id, 'firm.updated', 'success',
          jsonb_build_object('name', btrim(p_name), 'admin_email', lower(btrim(p_admin_email))));
end;
$$;

create or replace function control.owner_set_platform_firm_status(
  p_firm_id uuid,
  p_status text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode = '42501';
  end if;
  if p_status not in ('active', 'suspended') then
    raise exception 'Status must be active or suspended' using errcode = '22023';
  end if;

  update control.platform_firms
     set status = p_status, updated_at = now()
   where id = p_firm_id;

  if not found then
    raise exception 'Firm not found' using errcode = 'P0002';
  end if;

  insert into control.platform_audit_events(actor_user_id, firm_id, action, outcome, metadata)
  values ((select auth.uid()), p_firm_id, 'firm.status_changed', 'success',
          jsonb_build_object('status', p_status));
end;
$$;

create or replace function control.owner_delete_platform_firm(p_firm_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode = '42501';
  end if;

  if exists (select 1 from control.tenant_projects where firm_id = p_firm_id)
     or exists (select 1 from control.provisioning_jobs where firm_id = p_firm_id)
     or exists (select 1 from control.tenant_admin_invitations where firm_id = p_firm_id)
     or exists (select 1 from control.tenant_licenses where firm_id = p_firm_id) then
    raise exception 'This firm has linked platform records. Suspend it instead of deleting it.' using errcode = '23503';
  end if;

  delete from control.platform_firms where id = p_firm_id;
  if not found then
    raise exception 'Firm not found' using errcode = 'P0002';
  end if;

  insert into control.platform_audit_events(actor_user_id, firm_id, action, outcome, metadata)
  values ((select auth.uid()), null, 'firm.deleted', 'success',
          jsonb_build_object('firm_id', p_firm_id));
end;
$$;

create or replace function control.owner_list_platform_activity(p_limit integer default 100)
returns table (
  id bigint,
  firm_id uuid,
  firm_name text,
  action text,
  outcome text,
  metadata jsonb,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode = '42501';
  end if;

  return query
  select a.id, a.firm_id, f.name, a.action, a.outcome, a.metadata, a.created_at
  from control.platform_audit_events a
  left join control.platform_firms f on f.id = a.firm_id
  order by a.created_at desc
  limit greatest(1, least(coalesce(p_limit, 100), 500));
end;
$$;

grant usage on schema control to authenticated;
grant execute on function control.is_platform_owner() to authenticated;

revoke all on function control.owner_list_platform_firms() from public, anon;
revoke all on function control.owner_update_platform_firm(uuid,text,text) from public, anon;
revoke all on function control.owner_set_platform_firm_status(uuid,text) from public, anon;
revoke all on function control.owner_delete_platform_firm(uuid) from public, anon;
revoke all on function control.owner_list_platform_activity(integer) from public, anon;

grant execute on function control.owner_list_platform_firms() to authenticated;
grant execute on function control.owner_update_platform_firm(uuid,text,text) to authenticated;
grant execute on function control.owner_set_platform_firm_status(uuid,text) to authenticated;
grant execute on function control.owner_delete_platform_firm(uuid) to authenticated;
grant execute on function control.owner_list_platform_activity(integer) to authenticated;

commit;
