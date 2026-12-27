-- Run only in an isolated PostgreSQL database.
-- Verifies tenant isolation for case records, document metadata, and Storage object policies.
begin;

grant usage on schema storage to authenticated;
grant select, insert, update, delete on storage.objects to authenticated;

do $$
declare
  v_firm_a uuid := 'a1111111-1111-4111-8111-111111111111';
  v_firm_b uuid := 'b2222222-2222-4222-8222-222222222222';
  v_user_a uuid := 'a3333333-3333-4333-8333-333333333333';
  v_user_b uuid := 'b4444444-4444-4444-8444-444444444444';
  v_case_a uuid := 'a5555555-5555-4555-8555-555555555555';
  v_case_b uuid := 'b6666666-6666-4666-8666-666666666666';
begin
  insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data)
  values
    (v_user_a,'tenant-a@isolation.test',now(),'{}'),
    (v_user_b,'tenant-b@isolation.test',now(),'{}')
  on conflict (id) do nothing;

  insert into public.firm_accounts(id,name,slug,status)
  values
    (v_firm_a,'Isolation A','isolation-a','active'),
    (v_firm_b,'Isolation B','isolation-b','active')
  on conflict (id) do nothing;

  insert into public.firm_members(user_id,firm_id,role,active)
  values
    (v_user_a,v_firm_a,'lawyer',true),
    (v_user_b,v_firm_b,'lawyer',true)
  on conflict (user_id) do nothing;

  insert into public.matter_cases(id,case_number,title,created_by,firm_id)
  values
    (v_case_a,'ISO-A-001','Tenant A case',v_user_a,v_firm_a),
    (v_case_b,'ISO-B-001','Tenant B case',v_user_b,v_firm_b)
  on conflict (id) do nothing;

  insert into public.case_documents(
    id,case_id,file_name,display_name,category,storage_path,mime_type,file_size,uploaded_by,firm_id
  )
  values
    ('a7777777-7777-4777-8777-777777777777',v_case_a,'a.pdf','A.pdf','Pleading',v_firm_a::text||'/a.pdf','application/pdf',100,v_user_a,v_firm_a),
    ('b8888888-8888-4888-8888-888888888888',v_case_b,'b.pdf','B.pdf','Pleading',v_firm_b::text||'/b.pdf','application/pdf',100,v_user_b,v_firm_b)
  on conflict (id) do nothing;

  insert into storage.objects(bucket_id,name)
  values ('case-files',v_firm_a::text||'/a.pdf'),('case-files',v_firm_b::text||'/b.pdf')
  on conflict do nothing;
end
$$;

set local role authenticated;

do $$
declare
  v_firm_a text := 'a1111111-1111-4111-8111-111111111111';
  v_firm_b text := 'b2222222-2222-4222-8222-222222222222';
  v_user_a text := 'a3333333-3333-4333-8333-333333333333';
  v_user_b text := 'b4444444-4444-4444-8444-444444444444';
begin
  perform set_config('request.jwt.claim.sub',v_user_a,true);
  if (select count(*) from public.matter_cases) <> 1
     or exists(select 1 from public.matter_cases where case_number='ISO-B-001') then
    raise exception 'Tenant A can see another firm case';
  end if;
  if (select count(*) from public.case_documents) <> 1
     or exists(select 1 from public.case_documents where display_name='B.pdf') then
    raise exception 'Tenant A can see another firm document metadata';
  end if;
  if (select count(*) from storage.objects where bucket_id='case-files') <> 1
     or exists(select 1 from storage.objects where name=v_firm_b||'/b.pdf') then
    raise exception 'Tenant A can see another firm Storage object';
  end if;

  begin
    insert into storage.objects(bucket_id,name) values('case-files',v_firm_b||'/blocked.pdf');
    raise exception 'Tenant A uploaded into another firm Storage path';
  exception when insufficient_privilege then
    null;
  end;
  begin
    insert into public.matter_cases(case_number,title,created_by,firm_id)
    values('ISO-BLOCKED','Cross-tenant write',v_user_a::uuid,v_firm_b::uuid);
    raise exception 'Tenant A created a case in another firm';
  exception when insufficient_privilege then
    null;
  end;

  perform set_config('request.jwt.claim.sub',v_user_b,true);
  if (select count(*) from public.matter_cases) <> 1
     or exists(select 1 from public.matter_cases where case_number='ISO-A-001') then
    raise exception 'Tenant B can see another firm case';
  end if;
  if (select count(*) from public.case_documents) <> 1
     or exists(select 1 from public.case_documents where display_name='A.pdf') then
    raise exception 'Tenant B can see another firm document metadata';
  end if;
  if (select count(*) from storage.objects where bucket_id='case-files') <> 1
     or exists(select 1 from storage.objects where name=v_firm_a||'/a.pdf') then
    raise exception 'Tenant B can see another firm Storage object';
  end if;
end
$$;

reset role;
rollback;
