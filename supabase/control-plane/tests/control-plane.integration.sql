-- Integration checks for the isolated central control-plane migration.
-- Runs only against the disposable PostgreSQL CI database.
do $$
declare
  v_owner uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  v_admin uuid := 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  v_tenant_firm uuid := 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  v_firm uuid;
  v_firm2 uuid;
  v_canonical_origin text;
  v_origin_token text;
  v_job uuid;
  v_job2 uuid;
  v_lease uuid;
  v_lease2 uuid;
  v_admin_lease uuid;
  v_claimed_invitation uuid;
  v_claimed_tenant_firm uuid;
  v_license_price numeric(12,2);
  v_license_currency text;
  v_license_interval text;
  v_claimed_job uuid;
  v_invitation uuid;
  v_invitation_token text := 'central-first-admin-invitation-token-0123456789abcdef';
  v_invitation_hash text;
  v_invitation_created_at timestamptz;
  v_bootstrap_completed_at timestamptz;
  v_route_count integer;
begin
  insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data)
  values(v_owner,'owner@tekgo.test',now(),'{}'),(v_admin,'admin@firm.test',now(),'{}')
  on conflict (id) do nothing;
  insert into control.platform_owners(user_id) values(v_owner);

  insert into control.release_versions(template_version,manifest_sha256,release_state,minimum_platform_version,bundle_key,bundle_sha256)
  values('1.0.0',repeat('a',64),'approved','1.0.0','ci/tekgo-tenant-template.zip',repeat('b',64));

  perform set_config('request.jwt.claim.sub',v_owner::text,false);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_owner::text,'aal','aal1')::text,false);
  begin
    perform * from public.owner_list_platform_firms();
    raise exception 'Platform owner RPC accepted aal1';
  exception when others then
    if sqlerrm='Platform owner RPC accepted aal1' then raise; end if;
  end;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_owner::text,'aal','aal2')::text,false);
  perform public.owner_register_template_release('1.1.0',repeat('c',64),'1.0.0','releases/1.1.0/tenant-template.zip',repeat('d',64));
  begin
    perform public.owner_approve_template_release('1.1.0');
    raise exception 'Template release was approved without validation suites';
  exception when others then
    if sqlerrm='Template release was approved without validation suites' then raise; end if;
  end;
  perform public.record_release_validation('1.1.0',repeat('c',64),'deno_unit','passed',repeat('e',64));
  perform public.record_release_validation('1.1.0',repeat('c',64),'tenant_app_syntax','passed',repeat('e',64));
  perform public.record_release_validation('1.1.0',repeat('c',64),'schema_sql','passed',repeat('e',64));
  perform public.record_release_validation('1.1.0',repeat('c',64),'tenant_bootstrap','passed',repeat('e',64));
  perform public.record_release_validation('1.1.0',repeat('c',64),'oauth_state','passed',repeat('e',64));
  perform public.record_release_validation('1.1.0',repeat('c',64),'clean_supabase','passed',repeat('e',64));
  perform public.record_release_validation('1.1.0',repeat('c',64),'auth_config','passed',repeat('e',64));
  perform public.record_release_validation('1.1.0',repeat('c',64),'storage','passed',repeat('e',64));
  perform public.record_release_validation('1.1.0',repeat('c',64),'edge_functions','passed',repeat('e',64));
  perform public.record_release_validation('1.1.0',repeat('c',64),'backup_restore','passed',repeat('e',64));
  if (select count(*) from public.owner_list_release_validation('1.1.0'))<>10 then raise exception 'Release validation report is incomplete'; end if;
  if not public.owner_approve_template_release('1.1.0') then raise exception 'Fully validated release was not approved'; end if;
  if (select release_state from control.release_versions where template_version='1.1.0')<>'approved' then raise exception 'Release approval state was not persisted'; end if;
  perform public.owner_register_template_release('1.2.0',repeat('f',64),'1.0.0','releases/1.2.0/tenant-template.zip',repeat('1',64));
  insert into control.release_validation_runs(template_version,manifest_sha256,test_suite,result,report_sha256,created_at)
  select '1.2.0',repeat('f',64),suite,'passed',repeat('2',64),now()
  from unnest(array['deno_unit','tenant_app_syntax','schema_sql','tenant_bootstrap','oauth_state','clean_supabase','auth_config','storage','edge_functions','backup_restore']) as suites(suite);
  insert into control.release_validation_runs(template_version,manifest_sha256,test_suite,result,report_sha256,created_at)
  values('1.2.0',repeat('f',64),'schema_sql','failed',repeat('3',64),now()+interval '1 second');
  begin
    perform public.owner_approve_template_release('1.2.0');
    raise exception 'Release approved despite latest failed validation';
  exception when others then
    if sqlerrm='Release approved despite latest failed validation' then raise; end if;
  end;
  insert into control.release_validation_runs(template_version,manifest_sha256,test_suite,result,report_sha256,created_at)
  values('1.2.0',repeat('f',64),'schema_sql','passed',repeat('4',64),now()+interval '2 seconds');
  if not public.owner_approve_template_release('1.2.0') then raise exception 'Release with latest passing validation was not approved'; end if;
  select firm_id,job_id,canonical_origin,verification_token into v_firm,v_job,v_canonical_origin,v_origin_token
  from public.owner_create_firm_request('Test Firm','test-firm','admin@firm.test','eu-west-2','1.0.0','https://firm.example','cccccccc-cccc-4ccc-8ccc-cccccccccccc');

  select firm_id,job_id into v_firm,v_job2
  from public.owner_create_firm_request('Test Firm','test-firm','admin@firm.test','eu-west-2','1.0.0','https://firm.example','cccccccc-cccc-4ccc-8ccc-cccccccccccc');
  if v_job <> v_job2 then raise exception 'Idempotent request did not return the original job'; end if;

  if (select count(*) from control.platform_firms where id=v_firm) <> 1 then raise exception 'Duplicate firm created'; end if;
  if (select count(*) from public.owner_list_platform_firms()) <> 1 then raise exception 'Owner firm listing failed'; end if;
  if (select count(*) from public.owner_list_approved_releases()) <> 3 then raise exception 'Approved release listing failed'; end if;
  if not exists(select 1 from public.owner_list_platform_firms() where provisioning_state='REQUESTED' and current_step='VALIDATE') then
    raise exception 'Owner dashboard provisioning state is missing';
  end if;

  select lease_token into v_lease from public.claim_provisioning_job('ci-worker',180);
  if v_lease is not null then raise exception 'Provisioning started before a cost quote existed'; end if;
  if not public.owner_set_provisioning_cost_quote(v_job,0,'USD','monthly','Supabase project quote: zero monthly cost',now()+interval '1 day') then
    raise exception 'Zero-cost quote was not recorded';
  end if;
  select lease_token into v_lease from public.claim_provisioning_job('ci-worker',180);
  if v_lease is not null then raise exception 'Project was provisioned before license activation'; end if;
  perform public.owner_set_tenant_license(v_firm,'pilot','trial',null);
  perform public.owner_set_tenant_license_pricing(v_firm,7500,'monthly');
  select price_amount,currency,billing_interval into v_license_price,v_license_currency,v_license_interval
  from public.owner_list_tenant_license_pricing() where firm_id=v_firm;
  if v_license_price<>7500 or v_license_currency<>'ZAR' or v_license_interval<>'monthly' then
    raise exception 'ZAR license pricing was not stored correctly';
  end if;
  select lease_token into v_lease from public.claim_provisioning_job('ci-worker',180);
  if v_lease is null then raise exception 'Licensed zero-cost provisioning job was not claimed'; end if;

  begin
    perform public.record_provisioning_step(v_job,'ci-worker',v_lease,'CLAIMED','VERIFYING','SKIP_TO_VERIFY');
    raise exception 'Worker unexpectedly skipped provisioning stages';
  exception when others then
    if sqlerrm='Worker unexpectedly skipped provisioning stages' then raise; end if;
  end;

  begin
    perform public.owner_set_platform_firm_status(v_firm,'active');
    raise exception 'Owner unexpectedly activated a tenant before first-admin bootstrap';
  exception when others then
    if sqlerrm='Owner unexpectedly activated a tenant before first-admin bootstrap' then raise; end if;
  end;

  if v_canonical_origin<>'https://firm.example' or v_origin_token is null then raise exception 'Canonical-origin verification challenge was not returned'; end if;
  if not public.mark_tenant_origin_verified(v_firm,'tekgo-primary',v_origin_token) then raise exception 'Canonical-origin verification failed'; end if;
  update control.tenant_licenses set status='trial' where firm_id=v_firm;

  if not public.record_provisioning_step(v_job,'ci-worker',v_lease,'CLAIMED','PROJECT_CREATING','PROJECT_CREATE') then raise exception 'PROJECT_CREATING transition failed'; end if;
  if not public.register_tenant_project(v_job,'ci-worker',v_lease,'abcdefghijklmnopqrst','https://abcdefghijklmnopqrst.supabase.co',
    'sb_publishable_test_key_123456','eu-west-2','1.0.0',format('tenant/%s/bundle.enc',v_firm)) then
    raise exception 'Tenant project registration failed';
  end if;
  if not public.record_provisioning_step(v_job,'ci-worker',v_lease,'PROJECT_CREATING','PROJECT_READY','PROJECT_READY') then raise exception 'PROJECT_READY transition failed'; end if;
  if not public.record_provisioning_step(v_job,'ci-worker',v_lease,'PROJECT_READY','TEMPLATE_INSTALLING','TEMPLATE_INSTALL') then raise exception 'TEMPLATE_INSTALLING transition failed'; end if;
  if not public.register_tenant_firm(v_job,'ci-worker',v_lease,v_tenant_firm) then raise exception 'Tenant firm identity registration failed'; end if;
  if not public.record_provisioning_step(v_job,'ci-worker',v_lease,'TEMPLATE_INSTALLING','CONFIGURING','CONFIGURE') then raise exception 'CONFIGURING transition failed'; end if;
  if not public.record_provisioning_step(v_job,'ci-worker',v_lease,'CONFIGURING','VERIFYING','VERIFY') then raise exception 'VERIFYING transition failed'; end if;
  if not public.record_provisioning_step(v_job,'ci-worker',v_lease,'VERIFYING','AWAITING_ADMIN','AWAITING_ADMIN') then raise exception 'AWAITING_ADMIN transition failed'; end if;

  v_invitation_hash := encode(extensions.digest(convert_to(v_invitation_token,'UTF8'),'sha256'),'hex');
  select public.create_tenant_admin_invitation(v_firm,'admin@firm.test',v_invitation_hash,clock_timestamp()+interval '1 second') into v_invitation;
  select created_at into v_invitation_created_at from control.tenant_admin_invitations where id=v_invitation;
  select count(*) into v_route_count from public.tenant_route_lookup('https://firm.example',null);
  if v_route_count <> 0 then raise exception 'Provisioning tenant route was exposed without invitation token'; end if;
  select count(*) into v_route_count from public.tenant_route_lookup('https://firm.example',v_invitation_token);
  if v_route_count <> 1 then raise exception 'Valid first-admin invitation could not resolve its tenant route'; end if;
  if v_invitation is null then raise exception 'Administrator invitation was not created'; end if;
  select invitation_id,lease_token,tenant_firm_id into v_claimed_invitation,v_admin_lease,v_claimed_tenant_firm
  from public.claim_admin_confirmation_job('ci-admin-worker',180);
  if v_claimed_invitation is distinct from v_invitation or v_admin_lease is null or v_claimed_tenant_firm is distinct from v_tenant_firm then
    raise exception 'Pending first-admin confirmation job was not claimed';
  end if;
  if not public.release_admin_confirmation_job(v_job,'ci-admin-worker',v_admin_lease) then
    raise exception 'Pending first-admin confirmation lease was not released';
  end if;

  select invitation_id,lease_token into v_claimed_invitation,v_admin_lease
  from public.claim_admin_confirmation_job('ci-admin-worker',180);
  if v_claimed_invitation is distinct from v_invitation or v_admin_lease is null then
    raise exception 'Completed first-admin confirmation job could not be reclaimed';
  end if;
  if not public.release_admin_confirmation_job(v_job,'ci-admin-worker',v_admin_lease) then
    raise exception 'First-admin confirmation lease could not be released before delayed retry';
  end if;
  v_bootstrap_completed_at := v_invitation_created_at + interval '500 milliseconds';
  perform pg_sleep(2);
  select invitation_id,lease_token into v_claimed_invitation,v_admin_lease
  from public.claim_admin_confirmation_job('ci-admin-worker',180);
  if v_claimed_invitation is distinct from v_invitation or v_admin_lease is null then
    raise exception 'Expired invitation was not returned for delayed bootstrap confirmation';
  end if;
  if not public.confirm_tenant_admin_bootstrap(
    v_invitation,v_invitation_hash,v_admin,'admin@firm.test',
    v_invitation_created_at,v_bootstrap_completed_at
  ) then
    raise exception 'Delayed first administrator bootstrap was not confirmed';
  end if;
  if (select bootstrap_completed_at from control.tenant_admin_invitations where id=v_invitation) is distinct from v_bootstrap_completed_at then
    raise exception 'Verified tenant bootstrap completion time was not persisted';
  end if;
  if not public.confirm_tenant_admin_bootstrap(
    v_invitation,v_invitation_hash,v_admin,'admin@firm.test',
    v_invitation_created_at,v_bootstrap_completed_at
  ) then
    raise exception 'Idempotent delayed bootstrap confirmation failed';
  end if;

  if (select status from control.platform_firms where id=v_firm) <> 'active' then raise exception 'Firm did not activate after verified admin bootstrap'; end if;
  select count(*) into v_route_count from public.tenant_route_lookup('https://firm.example');
  if v_route_count <> 1 then raise exception 'Active tenant route was not returned'; end if;

  -- A non-zero infrastructure quote must be explicitly approved at the exact amount.
  select firm_id,job_id into v_firm2,v_job2
  from public.owner_create_firm_request('Paid Test Firm','paid-test-firm','admin2@firm.test','eu-west-2','1.0.0','https://paid.example','dddddddd-dddd-4ddd-8ddd-dddddddddddd');
  perform public.owner_set_tenant_license(v_firm2,'pilot','trial',null);
  perform public.owner_set_provisioning_cost_quote(v_job2,5.00,'USD','monthly','Supabase project monthly cost quote',now()+interval '1 day');
  select job_id into v_claimed_job from public.claim_provisioning_job('ci-worker-2',180);
  if v_claimed_job is not null then raise exception 'Paid project was provisioned before cost approval'; end if;
  begin
    perform public.owner_approve_provisioning_cost(v_job2,4.00,'USD','monthly');
    raise exception 'Mismatched cost approval was accepted';
  exception when others then
    if sqlerrm='Mismatched cost approval was accepted' then raise; end if;
  end;
  if not public.owner_approve_provisioning_cost(v_job2,5.00,'USD','monthly') then raise exception 'Exact cost approval failed'; end if;
  select job_id,lease_token into v_claimed_job,v_lease2 from public.claim_provisioning_job('ci-worker-2',180);
  if v_claimed_job is distinct from v_job2 or v_lease2 is null then raise exception 'Approved paid project was not claimable'; end if;

  perform set_config('request.jwt.claim.sub','dddddddd-dddd-4ddd-8ddd-dddddddddddd',false);
  perform set_config('request.jwt.claims',jsonb_build_object('sub','dddddddd-dddd-4ddd-8ddd-dddddddddddd','aal','aal2')::text,false);
  begin
    perform * from public.owner_list_platform_firms();
    raise exception 'Non-owner unexpectedly listed firms';
  exception when others then
    if sqlerrm='Non-owner unexpectedly listed firms' then raise; end if;
  end;
end
$$;

do $$
begin
  if (select count(*) from pg_tables where schemaname='control' and rowsecurity) <> 11 then
    raise exception 'Expected RLS on all eleven control-plane tables';
  end if;
  if has_table_privilege('authenticated','control.platform_firms','select') then
    raise exception 'Authenticated role can directly read control-plane firms';
  end if;
  if not has_table_privilege('service_role','control.platform_firms','select') then
    raise exception 'Service role lacks control-plane table access';
  end if;
  if has_table_privilege('authenticated','control.release_validation_runs','select') then
    raise exception 'Authenticated users can directly read validation reports';
  end if;
  if not has_table_privilege('service_role','control.release_validation_runs','insert') then
    raise exception 'Service role cannot record release validation';
  end if;
  if has_function_privilege('anon','public.record_release_validation(text,text,text,text,text)','execute') then
    raise exception 'Anonymous users can record release validation';
  end if;
  if not has_function_privilege('service_role','public.record_release_validation(text,text,text,text,text)','execute') then
    raise exception 'Service role cannot record release validation';
  end if;
  if has_function_privilege('authenticated','public.register_tenant_project(uuid,text,uuid,text,text,text,text,text,text)','execute') then
    raise exception 'Authenticated users can register tenant projects';
  end if;
  if not has_function_privilege('service_role','public.register_tenant_project(uuid,text,uuid,text,text,text,text,text,text)','execute') then
    raise exception 'Service role cannot register tenant projects';
  end if;
  if has_function_privilege('authenticated','public.claim_admin_confirmation_job(text,integer)','execute') then
    raise exception 'Authenticated users can claim first-admin confirmation jobs';
  end if;
  if not has_function_privilege('service_role','public.claim_admin_confirmation_job(text,integer)','execute') then
    raise exception 'Service role cannot claim first-admin confirmation jobs';
  end if;
  if has_function_privilege('authenticated','public.release_admin_confirmation_job(uuid,text,uuid)','execute') then
    raise exception 'Authenticated users can release first-admin confirmation jobs';
  end if;
  if has_function_privilege('authenticated','public.register_tenant_firm(uuid,text,uuid,uuid)','execute') then
    raise exception 'Authenticated users can register tenant-local firm identities';
  end if;
  if not has_function_privilege('service_role','public.register_tenant_firm(uuid,text,uuid,uuid)','execute') then
    raise exception 'Service role cannot register tenant-local firm identities';
  end if;
  if has_function_privilege('authenticated','public.service_get_template_release_validation_context(text)','execute') then
    raise exception 'Authenticated users can read service release validation context';
  end if;
  if not has_function_privilege('service_role','public.service_get_template_release_validation_context(text)','execute') then
    raise exception 'Service role cannot read release validation context';
  end if;
end
$$;
