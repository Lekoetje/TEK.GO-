-- PostgreSQL integration checks for the Dropbox OAuth state migrations.
do $$
declare
  v_firm uuid;
  v_user uuid := 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';
  v_result record;
  v_count integer;
begin
  insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data)
  values(v_user,'oauth-user@tekgo.test',now(),'{}')
  on conflict (id) do nothing;
  insert into public.firm_accounts(name,slug) values('OAuth Test Firm','oauth-test-firm') returning id into v_firm;

  insert into public.firm_dropbox_oauth_states(state_hash,firm_id,user_id,expires_at)
  values('valid-state-hash',v_firm,v_user,now()+interval '10 minutes');
  select * into v_result from public.consume_firm_dropbox_oauth_state('valid-state-hash');
  if v_result.firm_id is distinct from v_firm or v_result.user_id is distinct from v_user or v_result.origin_id is distinct from 'tekgo-primary' then
    raise exception 'OAuth state was not consumed with its trusted origin';
  end if;
  select count(*) into v_count from public.consume_firm_dropbox_oauth_state('valid-state-hash');
  if v_count <> 0 then raise exception 'OAuth state replay was accepted'; end if;

  insert into public.firm_dropbox_oauth_states(state_hash,firm_id,user_id,expires_at)
  values('expired-state-hash',v_firm,v_user,now()-interval '1 minute');
  select count(*) into v_count from public.consume_firm_dropbox_oauth_state('expired-state-hash');
  if v_count <> 0 then raise exception 'Expired OAuth state was consumed'; end if;
  if not exists (select 1 from public.firm_dropbox_oauth_states where state_hash='expired-state-hash') then
    raise exception 'Expired OAuth state should remain available for cleanup/audit';
  end if;
end
$$;

do $$
declare v_oid oid;
begin
  select 'public.consume_firm_dropbox_oauth_state(text)'::regprocedure into v_oid;
  if (select prosecdef from pg_proc where oid=v_oid) then raise exception 'OAuth consume RPC must be SECURITY INVOKER'; end if;
  if has_function_privilege('authenticated',v_oid,'execute') then raise exception 'Authenticated role can consume OAuth state'; end if;
  if not has_function_privilege('service_role',v_oid,'execute') then raise exception 'Service role cannot consume OAuth state'; end if;
  if (select pg_get_function_result(v_oid)) <> 'TABLE(firm_id uuid, user_id uuid, origin_id text)' then
    raise exception 'OAuth consume RPC does not return the origin ID';
  end if;
end
$$;
