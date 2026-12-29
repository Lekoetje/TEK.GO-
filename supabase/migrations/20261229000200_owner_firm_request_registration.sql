-- TEK.Go Owners Platform: reproducible firm-request registration RPC.
-- This is control-plane metadata only. It never connects to or mutates a tenant project.
begin;

create or replace function public.owner_create_firm_request(
  p_name text,
  p_slug text,
  p_admin_email text,
  p_region text,
  p_template_version text,
  p_canonical_origin text,
  p_idempotency_key uuid
)
returns table (
  firm_id uuid,
  job_id uuid,
  canonical_origin text,
  verification_token text
)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_name text := btrim(coalesce(p_name,''));
  v_slug text := lower(btrim(coalesce(p_slug,'')));
  v_email text := lower(btrim(coalesce(p_admin_email,'')));
  v_fingerprint text;
  v_origin text := lower(btrim(coalesce(p_canonical_origin,'')));
  v_origin_token text;
  v_existing control.provisioning_jobs%rowtype;
  v_firm_id uuid;
  v_job_id uuid;
begin
  if not control.is_platform_owner() then
    raise exception 'Platform owner access required' using errcode = '42501';
  end if;
  if char_length(v_name) < 2 or char_length(v_name) > 120 then
    raise exception 'Invalid firm name' using errcode = '22023';
  end if;
  if v_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$' then
    raise exception 'Invalid firm slug' using errcode = '22023';
  end if;
  if v_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' then
    raise exception 'Invalid administrator email' using errcode = '22023';
  end if;
  if p_region is null or btrim(p_region) = '' then
    raise exception 'A project region is required' using errcode = '22023';
  end if;
  if v_origin !~ '^https://[^/?#@]+$' then
    raise exception 'Canonical origin must be an HTTPS origin without path, query, fragment or credentials' using errcode = '22023';
  end if;
  if p_idempotency_key is null then
    raise exception 'An idempotency key is required' using errcode = '22023';
  end if;
  if not exists (
    select 1 from control.release_versions rv
    where rv.template_version = p_template_version
      and rv.release_state = 'approved'
  ) then
    raise exception 'The requested template release is not approved';
  end if;

  v_fingerprint := pg_catalog.md5(concat_ws('|',v_name,v_slug,v_email,p_region,p_template_version,v_origin));
  select * into v_existing
  from control.provisioning_jobs j
  where j.idempotency_key = p_idempotency_key;

  if found then
    if v_existing.request_fingerprint <> v_fingerprint then
      raise exception 'Idempotency key was already used for a different request';
    end if;
    return query
      select v_existing.firm_id,v_existing.id,o.canonical_origin,o.verification_token
      from control.tenant_origins o
      where o.firm_id = v_existing.firm_id and o.origin_id = 'tekgo-primary';
    return;
  end if;

  v_firm_id := gen_random_uuid();
  insert into control.platform_firms(id,name,slug,admin_email,status,created_by)
  values(v_firm_id,v_name,v_slug,v_email,'provisioning',(select auth.uid()));

  insert into control.tenant_licenses(firm_id,plan_code,status)
  values(v_firm_id,'pending','pending');

  v_origin_token := gen_random_uuid()::text;
  insert into control.tenant_origins(
    firm_id,origin_id,canonical_origin,status,verification_method,
    verification_token_hash,verification_token
  )
  values(
    v_firm_id,'tekgo-primary',v_origin,'pending','dns_txt',
    encode(extensions.digest(convert_to(v_origin_token,'UTF8'),'sha256'),'hex'),
    v_origin_token
  );

  insert into control.provisioning_jobs(
    firm_id,idempotency_key,request_fingerprint,requested_by,
    requested_template_version,requested_region
  )
  values(
    v_firm_id,p_idempotency_key,v_fingerprint,(select auth.uid()),
    p_template_version,btrim(p_region)
  )
  returning id into v_job_id;

  insert into control.provisioning_events(
    job_id,actor_kind,actor_id,to_state,step,outcome,metadata
  )
  values(
    v_job_id,'owner',(select auth.uid())::text,'REQUESTED','VALIDATE','completed',
    jsonb_build_object(
      'firm_slug',v_slug,
      'template_version',p_template_version,
      'region',p_region
    )
  );

  insert into control.platform_audit_events(
    actor_user_id,firm_id,action,outcome,metadata
  )
  values(
    (select auth.uid()),v_firm_id,'firm.provisioning.requested','success',
    jsonb_build_object('job_id',v_job_id,'slug',v_slug)
  );

  return query select v_firm_id,v_job_id,v_origin,v_origin_token;
end;
$function$;

revoke all on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) from public, anon;
grant execute on function public.owner_create_firm_request(text,text,text,text,text,text,uuid) to authenticated;

commit;
