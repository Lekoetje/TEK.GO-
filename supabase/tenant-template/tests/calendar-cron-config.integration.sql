-- Integration checks for the service-only per-tenant calendar Vault configuration RPC.
do $$
declare
  v_secret_count integer;
  v_oid oid;
  v_schedule text;
  v_command text;
  v_clock_count integer;
  v_timestamp text;
  v_stale_timestamp text;
  v_signature text;
  v_verify_oid oid;
begin
  perform set_config('request.jwt.claim.role','service_role',true);
  if public.set_tekgo_reminder_cron_config(
    'https://abcdefghijklmnopqrst.supabase.co',
    'sb_publishable_test_key_12345678901234567890',
    repeat('a',64)
  ) is not true then
    raise exception 'Calendar Vault configuration did not return true';
  end if;

  select count(*) into v_secret_count
  from vault.decrypted_secrets
  where name in ('project_url','anon_jwt','tekgo_reminder_cron_hmac');
  if v_secret_count <> 3 then raise exception 'Expected all three tenant Vault secrets'; end if;

  if not exists(select 1 from vault.decrypted_secrets where name='project_url' and decrypted_secret='https://abcdefghijklmnopqrst.supabase.co') then
    raise exception 'Project URL Vault secret was not stored';
  end if;
  if not exists(select 1 from vault.decrypted_secrets where name='anon_jwt' and decrypted_secret='sb_publishable_test_key_12345678901234567890') then
    raise exception 'Gateway token Vault secret was not stored';
  end if;
  if not exists(select 1 from vault.decrypted_secrets where name='tekgo_reminder_cron_hmac' and decrypted_secret=repeat('a',64)) then
    raise exception 'HMAC Vault secret was not stored';
  end if;

  perform public.set_tekgo_reminder_cron_config(
    'https://abcdefghijklmnopqrst.supabase.co',
    'sb_publishable_test_key_12345678901234567890',
    repeat('b',64)
  );
  if not exists(select 1 from vault.decrypted_secrets where name='tekgo_reminder_cron_hmac' and decrypted_secret=repeat('b',64)) then
    raise exception 'HMAC secret rotation did not update the existing Vault record';
  end if;

  select 'public.set_tekgo_reminder_cron_config(text,text,text)'::regprocedure into v_oid;
  if has_function_privilege('anon',v_oid,'execute')
     or has_function_privilege('authenticated',v_oid,'execute') then
    raise exception 'Untrusted API roles can execute the Vault configuration RPC';
  end if;
  if exists (
    select 1 from pg_proc p
    cross join lateral aclexplode(p.proacl) a
    where p.oid=v_oid and a.grantee=0 and a.privilege_type='EXECUTE'
  ) then
    raise exception 'PUBLIC can execute the Vault configuration RPC';
  end if;
  if not has_function_privilege('service_role',v_oid,'execute') then
    raise exception 'Service role cannot execute the Vault configuration RPC';
  end if;

  select schedule,command into v_schedule,v_command
  from cron.job where jobname='tekgo-send-calendar-reminders';
  if v_schedule is distinct from '*/5 * * * *' or v_command is null then
    raise exception 'Reminder cron job was not configured at the expected five-minute schedule';
  end if;
  v_clock_count := (length(v_command)-length(replace(v_command,'clock_timestamp()',''))) / length('clock_timestamp()');
  if v_clock_count <> 1 or position('request_context.request_timestamp' in v_command)=0 then
    raise exception 'Reminder cron timestamp is not computed once and reused for the HMAC';
  end if;
  if position('''apikey''' in v_command)=0 or position('''x-tekgo-cron-signature''' in v_command)=0 then
    raise exception 'Reminder cron is missing API-key or HMAC headers';
  end if;

  v_timestamp := extract(epoch from clock_timestamp())::bigint::text;
  v_signature := encode(extensions.hmac(convert_to(v_timestamp || '.{}','UTF8'),convert_to(repeat('a',64),'UTF8'),'sha256'),'hex');
  if public.verify_tekgo_reminder_cron(v_timestamp,v_signature) is not true then
    raise exception 'Valid current reminder HMAC was rejected';
  end if;
  if public.verify_tekgo_reminder_cron(v_timestamp,repeat('0',64)) is not false then
    raise exception 'Invalid reminder HMAC was accepted';
  end if;
  if public.verify_tekgo_reminder_cron(v_timestamp,upper(v_signature)) is not false then
    raise exception 'Uppercase reminder HMAC was accepted';
  end if;
  v_stale_timestamp := (extract(epoch from clock_timestamp())::bigint-301)::text;
  v_signature := encode(extensions.hmac(convert_to(v_stale_timestamp || '.{}','UTF8'),convert_to(repeat('a',64),'UTF8'),'sha256'),'hex');
  if public.verify_tekgo_reminder_cron(v_stale_timestamp,v_signature) is not false then
    raise exception 'Expired reminder HMAC was accepted';
  end if;
  if public.verify_tekgo_reminder_cron(null,repeat('a',64)) is not false
     or public.verify_tekgo_reminder_cron(v_timestamp,'malformed') is not false then
    raise exception 'Malformed reminder HMAC input was accepted';
  end if;

  select 'public.verify_tekgo_reminder_cron(text,text)'::regprocedure into v_verify_oid;
  if has_function_privilege('anon',v_verify_oid,'execute')
     or has_function_privilege('authenticated',v_verify_oid,'execute') then
    raise exception 'Untrusted API roles can execute the reminder verifier RPC';
  end if;
  if not has_function_privilege('service_role',v_verify_oid,'execute') then
    raise exception 'Service role cannot execute the reminder verifier RPC';
  end if;

  perform set_config('request.jwt.claim.role','authenticated',true);
  begin
    perform public.set_tekgo_reminder_cron_config(
      'https://abcdefghijklmnopqrst.supabase.co',
      'sb_publishable_test_key_12345678901234567890',
      repeat('c',64)
    );
    raise exception 'Authenticated JWT role unexpectedly configured Vault secrets';
  exception when others then
    if sqlerrm='Authenticated JWT role unexpectedly configured Vault secrets' then raise; end if;
  end;
end
$$;
