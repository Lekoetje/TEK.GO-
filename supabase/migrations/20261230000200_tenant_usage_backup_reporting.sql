-- TEK.Go Phase 3: privacy-safe tenant usage and backup reporting.
-- Tenant databases push aggregate-only snapshots; the platform never queries tenant rows.
begin;

create extension if not exists pgcrypto with schema extensions;

create table if not exists control.tenant_reporting_credentials (
  firm_id uuid primary key references control.platform_firms(id) on delete cascade,
  token_hash text not null,
  issued_at timestamptz not null default clock_timestamp(),
  last_report_at timestamptz,
  revoked_at timestamptz
);
alter table control.tenant_reporting_credentials enable row level security;
revoke all on control.tenant_reporting_credentials from public, anon, authenticated;

create table if not exists control.tenant_usage_reports (
  id bigint generated always as identity primary key,
  firm_id uuid not null references control.platform_firms(id) on delete cascade,
  reported_at timestamptz not null default clock_timestamp(),
  member_count integer not null check (member_count >= 0),
  file_count bigint not null check (file_count >= 0),
  storage_bytes bigint not null check (storage_bytes >= 0),
  last_backup_status text not null check (last_backup_status in ('succeeded','failed','running','none','unknown')),
  last_backup_at timestamptz,
  successful_backups_30d integer not null check (successful_backups_30d >= 0),
  failed_backups_30d integer not null check (failed_backups_30d >= 0)
);
create index if not exists tenant_usage_reports_firm_reported_idx
  on control.tenant_usage_reports(firm_id, reported_at desc);
alter table control.tenant_usage_reports enable row level security;
revoke all on control.tenant_usage_reports from public, anon, authenticated;

create or replace function control.owner_issue_tenant_usage_token(p_firm_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_token text;
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode='42501';
  end if;
  if not exists (select 1 from control.tenant_projects tp where tp.firm_id=p_firm_id and tp.project_ref is not null and tp.connection_status='verified') then
    raise exception 'Link and verify this firm project before enabling reporting' using errcode='22023';
  end if;
  v_token := encode(extensions.gen_random_bytes(32),'hex');
  insert into control.tenant_reporting_credentials(firm_id,token_hash,issued_at,last_report_at,revoked_at)
  values(p_firm_id,encode(extensions.digest(convert_to(v_token,'UTF8'),'sha256'),'hex'),clock_timestamp(),null,null)
  on conflict (firm_id) do update set
    token_hash=excluded.token_hash,
    issued_at=excluded.issued_at,
    last_report_at=null,
    revoked_at=null;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values(auth.uid(),p_firm_id,'tenant.reporting.token.issued','success',
    jsonb_build_object('scope','aggregate usage and backup metadata only'));
  return v_token;
end;
$function$;

create or replace function public.owner_issue_tenant_usage_token(p_firm_id uuid)
returns text
language sql
security invoker
set search_path = ''
as $function$
  select control.owner_issue_tenant_usage_token(p_firm_id);
$function$;

create or replace function control.validate_tenant_usage_token(p_token text)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare v_firm_id uuid;
begin
  if coalesce((select auth.jwt())->>'role','') <> 'service_role' then
    raise exception 'Service role required' using errcode='42501';
  end if;
  if p_token is null or length(p_token)<40 then return null; end if;
  select c.firm_id into v_firm_id
  from control.tenant_reporting_credentials c
  where c.revoked_at is null
    and c.token_hash=encode(extensions.digest(convert_to(p_token,'UTF8'),'sha256'),'hex');
  return v_firm_id;
end;
$function$;

create or replace function public.validate_tenant_usage_token(p_token text)
returns uuid
language sql
security invoker
set search_path = ''
as $function$
  select control.validate_tenant_usage_token(p_token);
$function$;

create or replace function control.record_tenant_usage_report(
  p_firm_id uuid,
  p_member_count integer,
  p_file_count bigint,
  p_storage_bytes bigint,
  p_last_backup_status text,
  p_last_backup_at timestamptz,
  p_successful_backups_30d integer,
  p_failed_backups_30d integer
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
  if p_member_count < 0 or p_file_count < 0 or p_storage_bytes < 0
     or p_successful_backups_30d < 0 or p_failed_backups_30d < 0
     or p_last_backup_status not in ('succeeded','failed','running','none','unknown') then
    raise exception 'Invalid aggregate report values' using errcode='22023';
  end if;
  insert into control.tenant_usage_reports(
    firm_id,member_count,file_count,storage_bytes,last_backup_status,last_backup_at,
    successful_backups_30d,failed_backups_30d
  ) values (
    p_firm_id,p_member_count,p_file_count,p_storage_bytes,p_last_backup_status,p_last_backup_at,
    p_successful_backups_30d,p_failed_backups_30d
  );
  update control.tenant_reporting_credentials
     set last_report_at=clock_timestamp()
   where firm_id=p_firm_id and revoked_at is null;
end;
$function$;

create or replace function public.record_tenant_usage_report(
  p_firm_id uuid,
  p_member_count integer,
  p_file_count bigint,
  p_storage_bytes bigint,
  p_last_backup_status text,
  p_last_backup_at timestamptz,
  p_successful_backups_30d integer,
  p_failed_backups_30d integer
)
returns void
language sql
security invoker
set search_path = ''
as $function$
  select control.record_tenant_usage_report(
    p_firm_id,p_member_count,p_file_count,p_storage_bytes,p_last_backup_status,p_last_backup_at,
    p_successful_backups_30d,p_failed_backups_30d
  );
$function$;

create or replace function control.owner_list_tenant_usage_reports()
returns table(
  firm_id uuid,
  reporting_enabled boolean,
  last_report_at timestamptz,
  reported_at timestamptz,
  member_count integer,
  file_count bigint,
  storage_bytes bigint,
  last_backup_status text,
  last_backup_at timestamptz,
  successful_backups_30d integer,
  failed_backups_30d integer
)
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
  select f.id,
         (c.firm_id is not null and c.revoked_at is null),
         c.last_report_at,
         r.reported_at,
         r.member_count,
         r.file_count,
         r.storage_bytes,
         r.last_backup_status,
         r.last_backup_at,
         r.successful_backups_30d,
         r.failed_backups_30d
    from control.platform_firms f
    left join control.tenant_reporting_credentials c on c.firm_id=f.id
    left join lateral (
      select x.* from control.tenant_usage_reports x
       where x.firm_id=f.id order by x.reported_at desc limit 1
    ) r on true
   order by f.created_at desc;
end;
$function$;

create or replace function public.owner_list_tenant_usage_reports()
returns table(
  firm_id uuid,
  reporting_enabled boolean,
  last_report_at timestamptz,
  reported_at timestamptz,
  member_count integer,
  file_count bigint,
  storage_bytes bigint,
  last_backup_status text,
  last_backup_at timestamptz,
  successful_backups_30d integer,
  failed_backups_30d integer
)
language sql
stable
security invoker
set search_path = ''
as $function$
  select * from control.owner_list_tenant_usage_reports();
$function$;

revoke all on function control.owner_issue_tenant_usage_token(uuid) from public, anon;
revoke all on function public.owner_issue_tenant_usage_token(uuid) from public, anon;
grant execute on function control.owner_issue_tenant_usage_token(uuid) to authenticated;
grant execute on function public.owner_issue_tenant_usage_token(uuid) to authenticated;

revoke all on function control.validate_tenant_usage_token(text) from public, anon, authenticated;
revoke all on function public.validate_tenant_usage_token(text) from public, anon, authenticated;
grant execute on function control.validate_tenant_usage_token(text) to service_role;
grant execute on function public.validate_tenant_usage_token(text) to service_role;

revoke all on function control.record_tenant_usage_report(uuid,integer,bigint,bigint,text,timestamptz,integer,integer) from public, anon, authenticated;
revoke all on function public.record_tenant_usage_report(uuid,integer,bigint,bigint,text,timestamptz,integer,integer) from public, anon, authenticated;
grant execute on function control.record_tenant_usage_report(uuid,integer,bigint,bigint,text,timestamptz,integer,integer) to service_role;
grant execute on function public.record_tenant_usage_report(uuid,integer,bigint,bigint,text,timestamptz,integer,integer) to service_role;

revoke all on function control.owner_list_tenant_usage_reports() from public, anon;
revoke all on function public.owner_list_tenant_usage_reports() from public, anon;
grant execute on function control.owner_list_tenant_usage_reports() to authenticated;
grant execute on function public.owner_list_tenant_usage_reports() to authenticated;

commit;
