begin;

create or replace function public.set_tekgo_reminder_cron_config(
  p_project_url text,
  p_anon_jwt text,
  p_hmac_secret text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_secret_id uuid;
begin
  if (select auth.role()) is distinct from 'service_role' then
    raise exception 'Service role required';
  end if;
  if p_project_url is null or p_project_url !~ '^https://[a-z0-9]{20}[.]supabase[.]co$' then
    raise exception 'Invalid tenant project URL';
  end if;
  if p_anon_jwt is null or length(p_anon_jwt)<20 or length(p_anon_jwt)>4096
    or p_anon_jwt ~ '[[:space:]]'
    or not (
      p_anon_jwt ~ '^[A-Za-z0-9_-]+[.][A-Za-z0-9_-]+[.][A-Za-z0-9_-]+$'
      or p_anon_jwt ~ '^sb_publishable_[A-Za-z0-9_-]+$'
    ) then
    raise exception 'Invalid tenant cron gateway token';
  end if;
  if p_hmac_secret is null or p_hmac_secret !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid reminder HMAC secret';
  end if;

  select id into v_secret_id from vault.decrypted_secrets where name='project_url';
  if v_secret_id is null then
    perform vault.create_secret(p_project_url,'project_url','TEK.Go tenant Supabase project URL for calendar cron');
  else
    perform vault.update_secret(v_secret_id,p_project_url,'project_url','TEK.Go tenant Supabase project URL for calendar cron');
  end if;

  select id into v_secret_id from vault.decrypted_secrets where name='anon_jwt';
  if v_secret_id is null then
    perform vault.create_secret(p_anon_jwt,'anon_jwt','TEK.Go tenant calendar cron gateway token; legacy anon JWT or publishable key');
  else
    perform vault.update_secret(v_secret_id,p_anon_jwt,'anon_jwt','TEK.Go tenant calendar cron gateway token; legacy anon JWT or publishable key');
  end if;

  select id into v_secret_id from vault.decrypted_secrets where name='tekgo_reminder_cron_hmac';
  if v_secret_id is null then
    perform vault.create_secret(p_hmac_secret,'tekgo_reminder_cron_hmac','TEK.Go calendar reminder HMAC secret');
  else
    perform vault.update_secret(v_secret_id,p_hmac_secret,'tekgo_reminder_cron_hmac','TEK.Go calendar reminder HMAC secret');
  end if;

  return true;
end;
$function$;

revoke all on function public.set_tekgo_reminder_cron_config(text,text,text)
  from public,anon,authenticated,service_role;
grant execute on function public.set_tekgo_reminder_cron_config(text,text,text)
  to service_role;


-- Recreate the reminder job with one timestamp value shared by the header and HMAC.
select cron.unschedule(jobid)
from cron.job
where jobname='tekgo-send-calendar-reminders';

select cron.schedule(
  'tekgo-send-calendar-reminders',
  '*/5 * * * *',
  $cron$
    with request_context as (
      select
        extract(epoch from clock_timestamp())::bigint::text as request_timestamp,
        (select decrypted_secret from vault.decrypted_secrets where name = 'project_url') as project_url,
        (select decrypted_secret from vault.decrypted_secrets where name = 'anon_jwt') as gateway_token,
        (select decrypted_secret from vault.decrypted_secrets where name = 'tekgo_reminder_cron_hmac') as hmac_secret
    )
    select net.http_post(
      url := request_context.project_url || '/functions/v1/send-calendar-reminders',
      headers := jsonb_strip_nulls(jsonb_build_object(
        'Content-Type', 'application/json',
        'apikey', request_context.gateway_token,
        'Authorization', case
          when request_context.gateway_token ~ '^[A-Za-z0-9_-]+[.][A-Za-z0-9_-]+[.][A-Za-z0-9_-]+$'
            then 'Bearer ' || request_context.gateway_token
          else null
        end,
        'x-tekgo-cron-timestamp', request_context.request_timestamp,
        'x-tekgo-cron-signature', encode(
          extensions.hmac(
            convert_to(request_context.request_timestamp || '.{}', 'UTF8'),
            convert_to(request_context.hmac_secret, 'UTF8'),
            'sha256'
          ),
          'hex'
        )
      )),
      body := '{}'::jsonb,
      timeout_milliseconds := 10000
    ) as request_id
    from request_context;
  $cron$
);
commit;
