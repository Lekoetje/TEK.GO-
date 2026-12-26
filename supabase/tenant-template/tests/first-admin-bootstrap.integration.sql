-- Tenant first-admin bootstrap integration tests; run only in isolated PostgreSQL.
do $$
declare
  v_firm uuid;
  v_user uuid := 'f1111111-1111-4111-8111-111111111111';
  v_other uuid := 'f2222222-2222-4222-8222-222222222222';
  v_token text := 'first-admin-invitation-token-0123456789abcdef';
  v_token2 text := 'replacement-admin-invitation-token-0123456789';
  v_expired_token text := 'expired-admin-invitation-token-0123456789abcdef';
  v_result boolean;
begin
  insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data)
  values(v_user,'first-admin@tenant.test',now(),'{}'),(v_other,'other@tenant.test',now(),'{}')
  on conflict (id) do nothing;
  select public.initialize_tenant_firm('First Admin Test','first-admin-test') into v_firm;
  if (select status from public.firm_accounts where id=v_firm) <> 'provisioning' then raise exception 'New tenant firm must start in provisioning state'; end if;
  perform set_config('request.jwt.claim.role','service_role',false);
  if not public.install_firm_admin_invitation('f3333333-3333-4333-8333-333333333333',v_firm,'first-admin@tenant.test',
    encode(extensions.digest(convert_to(v_token,'UTF8'),'sha256'),'hex'),now()+interval '1 day') then
    raise exception 'Initial tenant invitation installation failed';
  end if;
  if not public.install_firm_admin_invitation('f5555555-5555-4555-8555-555555555555',v_firm,'first-admin@tenant.test',
    encode(extensions.digest(convert_to(v_token2,'UTF8'),'sha256'),'hex'),now()+interval '1 day') then
    raise exception 'Replacement tenant invitation installation failed';
  end if;
  if not exists(select 1 from public.firm_admin_invitations where central_invitation_id='f3333333-3333-4333-8333-333333333333' and revoked_at is not null) then
    raise exception 'Previous pending tenant invitation was not revoked';
  end if;
  perform set_config('request.jwt.claim.role','',false);
  perform set_config('request.jwt.claim.sub',v_user::text,false);
  select public.bootstrap_first_firm_admin(v_token2) into v_result;
  if not v_result then raise exception 'First admin bootstrap returned false'; end if;
  if not exists(select 1 from public.firm_members where user_id=v_user and firm_id=v_firm and role='admin' and active is true) then
    raise exception 'First administrator membership was not activated';
  end if;
  if (select status from public.firm_accounts where id=v_firm) <> 'active' then raise exception 'Firm did not activate with first administrator'; end if;
  if not exists(
    select 1 from public.get_first_admin_bootstrap_status('f5555555-5555-4555-8555-555555555555') s
    where s.bootstrap_complete is true and s.admin_user_id=v_user
      and s.admin_email='first-admin@tenant.test' and s.email_confirmed_at is not null and s.firm_id=v_firm and s.bootstrap_completed_at is not null
  ) then raise exception 'Central provisioning service cannot verify first-admin bootstrap'; end if;
  perform set_config('request.jwt.claim.role','service_role',false);
  if not public.install_firm_admin_invitation('f5555555-5555-4555-8555-555555555555',v_firm,'first-admin@tenant.test',
    encode(extensions.digest(convert_to(v_token2,'UTF8'),'sha256'),'hex'),now()-interval '1 day') then
    raise exception 'Completed first-admin invitation retry was not idempotent';
  end if;
  select public.bootstrap_first_firm_admin(v_token2) into v_result;
  if not v_result then raise exception 'Same-user idempotent replay failed'; end if;
  perform set_config('request.jwt.claim.role','service_role',false);
  if not public.set_tekgo_reminder_cron_secret(repeat('a',64)) then raise exception 'Reminder HMAC secret creation failed'; end if;
  if not public.set_tekgo_reminder_cron_secret(repeat('b',64)) then raise exception 'Reminder HMAC secret rotation failed'; end if;
  if (select decrypted_secret from vault.decrypted_secrets where name='tekgo_reminder_cron_hmac')<>repeat('b',64) then
    raise exception 'Reminder HMAC secret was not rotated in Vault';
  end if;
  perform set_config('request.jwt.claim.role','',false);
  if (select count(*) from private.firm_first_admin_audit where firm_id=v_firm)<>1 then
    raise exception 'First-admin audit must be written exactly once';
  end if;

  insert into public.firm_admin_invitations(central_invitation_id,firm_id,email,token_hash,expires_at,created_at)
  values('f4444444-4444-4444-8444-444444444444',v_firm,'other@tenant.test',
    encode(extensions.digest(convert_to(v_expired_token,'UTF8'),'sha256'),'hex'),now()-interval '1 hour',now()-interval '2 hours');
  perform set_config('request.jwt.claim.sub',v_other::text,false);
  begin
    perform public.bootstrap_first_firm_admin(v_expired_token);
    raise exception 'Expired invitation was accepted';
  exception when others then
    if sqlerrm='Expired invitation was accepted' then raise; end if;
    if sqlerrm<>'Invitation is invalid or expired' then
      raise exception 'Unexpected expired invitation rejection: %',sqlerrm;
    end if;
  end;
end
$$;

do $$
begin
  if has_column_privilege('authenticated','public.firm_accounts','join_code','select') then
    raise exception 'Authenticated users can directly read firm join codes';
  end if;
  if not has_column_privilege('authenticated','public.firm_accounts','name','select') then
    raise exception 'Authenticated users cannot read allowed firm metadata';
  end if;
  if has_function_privilege('anon','public.initialize_tenant_firm(text,text)','execute') then
    raise exception 'Anonymous users can initialize a tenant firm';
  end if;
  if not has_function_privilege('service_role','public.initialize_tenant_firm(text,text)','execute') then
    raise exception 'Service role cannot initialize a tenant firm';
  end if;
  if has_table_privilege('authenticated','public.firm_admin_invitations','select') then
    raise exception 'Authenticated users can directly read invitation hashes';
  end if;
  if has_function_privilege('anon','public.bootstrap_first_firm_admin(text)','execute') then
    raise exception 'Anonymous users can execute first-admin bootstrap';
  end if;
  if not has_function_privilege('authenticated','public.bootstrap_first_firm_admin(text)','execute') then
    raise exception 'Authenticated users cannot execute first-admin bootstrap';
  end if;
  if has_function_privilege('authenticated','public.install_firm_admin_invitation(uuid,uuid,text,text,timestamptz)','execute') then
    raise exception 'Authenticated users can install tenant invitations';
  end if;
  if not has_function_privilege('service_role','public.install_firm_admin_invitation(uuid,uuid,text,text,timestamptz)','execute') then
    raise exception 'Service role cannot install tenant invitations';
  end if;
  if has_function_privilege('authenticated','public.get_first_admin_bootstrap_status(uuid)','execute') then
    raise exception 'Authenticated users can read bootstrap confirmation status';
  end if;
  if has_function_privilege('authenticated','public.set_tekgo_reminder_cron_secret(text)','execute') then
    raise exception 'Authenticated users can change reminder Vault secrets';
  end if;
end
$$;
