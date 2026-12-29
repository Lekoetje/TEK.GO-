-- TEK.Go Phase 2: unattended tenant connection monitoring.
-- Runs from the control plane only. Tenant checks remain schema/service probes;
-- no tenant records, documents, or storage contents are read.
--
-- The scheduled job invokes verify-tenant-connection every five minutes.
-- A random monitor secret is generated directly into Supabase Vault (never
-- committed to source control) and is checked by a service-role-only RPC.

begin;

create extension if not exists pg_cron;
create extension if not exists pg_net with schema extensions;

do $vault_secret$
begin
  if not exists (
    select 1 from vault.decrypted_secrets where name = 'tekgo-monitor-secret'
  ) then
    perform vault.create_secret(
      encode(extensions.gen_random_bytes(48), 'hex'),
      'tekgo-monitor-secret'
    );
  end if;
end;
$vault_secret$;

create or replace function control.owner_validate_monitor_secret(p_secret text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if coalesce((select auth.jwt())->>'role','') <> 'service_role' then
    return false;
  end if;

  return p_secret is not null and exists (
    select 1
      from vault.decrypted_secrets
     where name = 'tekgo-monitor-secret'
       and decrypted_secret = p_secret
  );
end;
$function$;

revoke all on function control.owner_validate_monitor_secret(text) from public, anon, authenticated;
grant execute on function control.owner_validate_monitor_secret(text) to service_role;

-- PostgREST exposes public RPCs; keep the implementation and secret lookup
-- private in the control schema.
create or replace function public.owner_validate_monitor_secret(p_secret text)
returns boolean
language sql
stable
security invoker
set search_path = ''
as $function$
  select control.owner_validate_monitor_secret(p_secret);
$function$;

revoke all on function public.owner_validate_monitor_secret(text) from public, anon, authenticated;
grant execute on function public.owner_validate_monitor_secret(text) to service_role;


-- A scheduled service-role request has no browser owner session. Give it a
-- dedicated, narrowly scoped lookup RPC that returns only connection metadata.
create or replace function control.owner_get_tenant_verification_target_for_monitor(p_firm_id uuid)
returns table(project_ref text, project_url text, publishable_key text, template_version text)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if coalesce((select auth.jwt())->>'role','') <> 'service_role' then
    raise exception 'Service role required' using errcode='42501';
  end if;
  return query
    select tp.project_ref, tp.project_url, tp.publishable_key, tp.template_version
      from control.tenant_projects tp
     where tp.firm_id = p_firm_id;
end;
$function$;
revoke all on function control.owner_get_tenant_verification_target_for_monitor(uuid) from public, anon, authenticated;
grant execute on function control.owner_get_tenant_verification_target_for_monitor(uuid) to service_role;

create or replace function public.owner_get_tenant_verification_target_for_monitor(p_firm_id uuid)
returns table(project_ref text, project_url text, publishable_key text, template_version text)
language sql
stable
security invoker
set search_path = ''
as $function$
  select * from control.owner_get_tenant_verification_target_for_monitor(p_firm_id);
$function$;
revoke all on function public.owner_get_tenant_verification_target_for_monitor(uuid) from public, anon, authenticated;
grant execute on function public.owner_get_tenant_verification_target_for_monitor(uuid) to service_role;

create or replace function control.schedule_tenant_connection_monitor()
returns bigint
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_job_id bigint;
begin
  if not exists (
    select 1 from vault.decrypted_secrets where name = 'tekgo-monitor-secret'
  ) then
    raise exception 'TEK.Go monitoring secret is missing from Vault';
  end if;

  select jobid into v_job_id
    from cron.job
   where jobname = 'tekgo-tenant-connection-monitor';
  if v_job_id is not null then
    perform cron.unschedule(v_job_id);
  end if;

  select cron.schedule(
    'tekgo-tenant-connection-monitor',
    '*/5 * * * *',
    $job$
      select net.http_post(
        url := 'https://xpoyafgiwwcfmbdyaqkd.supabase.co/functions/v1/verify-tenant-connection',
        headers := jsonb_build_object(
          'Content-Type', 'application/json',
          'apikey', 'sb_publishable_dTcmETN7YkwWKGdSllEqRg_ORhYH9t1',
          'x-tekgo-monitor-secret',
            (select decrypted_secret
               from vault.decrypted_secrets
              where name = 'tekgo-monitor-secret')
        ),
        body := jsonb_build_object('firm_id', tp.firm_id)
      )
      from control.tenant_projects tp
      where tp.project_ref is not null
    $job$
  ) into v_job_id;

  return v_job_id;
end;
$function$;

revoke all on function control.schedule_tenant_connection_monitor() from public, anon, authenticated;

-- Keep the scheduler idempotent when this migration is reapplied manually.
select control.schedule_tenant_connection_monitor();

commit;
