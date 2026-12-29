-- TEK.Go tenant-side opt-in usage and backup reporting.
-- Replace __TEKGO_REPORT_TOKEN__ with the one-time token from the Owners Dashboard.
-- Run this only in the firm's OWN Supabase SQL editor. This does not expose
-- tenant records: only counts, aggregate file bytes and backup status are sent.
begin;

create extension if not exists pg_cron;
create extension if not exists pg_net with schema extensions;

do $report_secret$
declare v_secret_id uuid;
begin
  select id into v_secret_id from vault.secrets where name='tekgo-usage-report-token';
  if v_secret_id is null then
    perform vault.create_secret(
      '__TEKGO_REPORT_TOKEN__',
      'tekgo-usage-report-token',
      'TEK.Go aggregate usage and backup reporting credential'
    );
  else
    perform vault.update_secret(
      v_secret_id,
      '__TEKGO_REPORT_TOKEN__',
      'tekgo-usage-report-token',
      'TEK.Go aggregate usage and backup reporting credential'
    );
  end if;
end;
$report_secret$;

create schema if not exists tekgo_reporting;

create or replace function tekgo_reporting.aggregate_snapshot()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_firm_id uuid;
  v_members integer;
  v_files bigint;
  v_bytes bigint;
  v_backup_status text := 'none';
  v_backup_at timestamptz;
  v_success integer;
  v_failed integer;
begin
  select id into v_firm_id from public.firm_accounts order by created_at limit 1;
  if v_firm_id is null then
    raise exception 'This tenant has no firm account to report';
  end if;

  select count(*)::integer into v_members
    from public.firm_members where firm_id=v_firm_id and active=true;
  select count(*)::bigint, coalesce(sum(greatest(file_size,0)),0)::bigint
    into v_files,v_bytes
    from public.case_documents where firm_id=v_firm_id;

  select
    case
      when lower(status) in ('success','succeeded','completed') then 'succeeded'
      when lower(status) in ('failed','error') then 'failed'
      when lower(status) in ('running','started','pending') then 'running'
      else 'unknown'
    end,
    coalesce(completed_at,started_at)
    into v_backup_status,v_backup_at
    from public.firm_backup_runs
   where firm_id=v_firm_id
   order by coalesce(completed_at,started_at) desc nulls last
   limit 1;
  if not found then v_backup_status := 'none'; v_backup_at := null; end if;

  select count(*) filter (where lower(status) in ('success','succeeded','completed'))::integer,
         count(*) filter (where lower(status) in ('failed','error'))::integer
    into v_success,v_failed
    from public.firm_backup_runs
   where firm_id=v_firm_id
     and coalesce(completed_at,started_at) >= now() - interval '30 days';

  return jsonb_build_object(
    'member_count',coalesce(v_members,0),
    'file_count',coalesce(v_files,0),
    'storage_bytes',coalesce(v_bytes,0),
    'last_backup_status',coalesce(v_backup_status,'none'),
    'last_backup_at',v_backup_at,
    'successful_backups_30d',coalesce(v_success,0),
    'failed_backups_30d',coalesce(v_failed,0)
  );
end;
$function$;

revoke all on function tekgo_reporting.aggregate_snapshot() from public, anon, authenticated;

do $schedule$
declare v_job bigint;
begin
  select jobid into v_job from cron.job where jobname='tekgo-usage-backup-report';
  if v_job is not null then perform cron.unschedule(v_job); end if;
  perform cron.schedule(
    'tekgo-usage-backup-report',
    '0 */6 * * *',
    $job$
      select net.http_post(
        url := 'https://xpoyafgiwwcfmbdyaqkd.supabase.co/functions/v1/receive-tenant-usage-report',
        headers := jsonb_build_object(
          'Content-Type','application/json',
          'Authorization','Bearer '||(select decrypted_secret from vault.decrypted_secrets where name='tekgo-usage-report-token')
        ),
        body := tekgo_reporting.aggregate_snapshot()
      );
    $job$
  );
end;
$schedule$;

-- Send the first aggregate snapshot immediately; subsequent reports run every six hours.
select net.http_post(
  url := 'https://xpoyafgiwwcfmbdyaqkd.supabase.co/functions/v1/receive-tenant-usage-report',
  headers := jsonb_build_object(
    'Content-Type','application/json',
    'Authorization','Bearer '||(select decrypted_secret from vault.decrypted_secrets where name='tekgo-usage-report-token')
  ),
  body := tekgo_reporting.aggregate_snapshot()
);

commit;
