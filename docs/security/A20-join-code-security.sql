-- A20: Join-code access hardening (REVIEW ONLY; do not run on the live project without separate approval).
-- Target: uqmvyivngvmmdafwiyuy
-- Apply only after reviewing the matching feature-branch frontend and testing on a safe staging project.

begin;

-- Remove existing table-level and column-level client access. Keep server-side
-- access through privileged database functions; RLS policies remain unchanged.
revoke all privileges on table public.firm_accounts from anon, authenticated;
revoke select (id, name, slug, join_code, status, created_at)
  on table public.firm_accounts from anon, authenticated;
grant select (id, name, slug, status, created_at)
  on table public.firm_accounts to authenticated;

-- The return signatures change, so recreate these RPCs after dependency review.
drop function public.owner_list_firms();
drop function public.owner_create_firm(text);
drop function public.owner_rotate_firm_code(uuid);

create function public.owner_list_firms()
returns table(
  id uuid, name text, slug text, status text, created_at timestamptz,
  member_count bigint, case_count bigint, document_count bigint
)
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not private.is_platform_owner() then
    raise exception 'Platform owner access required';
  end if;
  return query
  select f.id, f.name, f.slug, f.status, f.created_at,
    (select count(*) from public.firm_members m where m.firm_id=f.id),
    (select count(*) from public.matter_cases c where c.firm_id=f.id),
    (select count(*) from public.case_documents d where d.firm_id=f.id)
  from public.firm_accounts f
  order by f.created_at desc;
end;
$function$;

create function public.owner_create_firm(p_name text)
returns table(id uuid, name text, slug text, status text, created_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $function$
declare clean_name text; new_slug text; new_id uuid;
begin
  if not private.is_platform_owner() then
    raise exception 'Platform owner access required';
  end if;
  clean_name := btrim(coalesce(p_name,''));
  if char_length(clean_name)<2 or char_length(clean_name)>120 then
    raise exception 'Firm name must be between 2 and 120 characters';
  end if;
  new_slug := trim(both '-' from regexp_replace(lower(clean_name),'[^a-z0-9]+','-','g'))
    || '-' || substr(replace(gen_random_uuid()::text,'-',''),1,6);
  insert into public.firm_accounts(name,slug,status)
  values(clean_name,new_slug,'active')
  returning firm_accounts.id into new_id;
  return query
    select f.id,f.name,f.slug,f.status,f.created_at
    from public.firm_accounts f where f.id=new_id;
end;
$function$;

create function public.owner_rotate_firm_code(p_firm_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare new_code text;
begin
  if not private.is_platform_owner() then
    raise exception 'Platform owner access required';
  end if;
  new_code := encode(extensions.gen_random_bytes(12),'hex');
  update public.firm_accounts set join_code=new_code where id=p_firm_id;
  if not found then raise exception 'Firm not found'; end if;
  return true;
end;
$function$;

create function public.owner_get_firm_join_code(p_firm_id uuid)
returns table(firm_name text, join_code text)
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not private.is_platform_owner() then
    raise exception 'Platform owner access required';
  end if;
  return query
    select f.name, f.join_code
    from public.firm_accounts f
    where f.id=p_firm_id;
  if not found then raise exception 'Firm not found'; end if;
end;
$function$;

-- Functions are intentionally callable by authenticated users only after
-- their internal owner/admin checks; never leave PUBLIC/anon execution.
revoke all on function public.owner_list_firms() from public, anon;
revoke all on function public.owner_create_firm(text) from public, anon;
revoke all on function public.owner_rotate_firm_code(uuid) from public, anon;
revoke all on function public.owner_get_firm_join_code(uuid) from public, anon;
grant execute on function public.owner_list_firms() to authenticated, service_role;
grant execute on function public.owner_create_firm(text) to authenticated, service_role;
grant execute on function public.owner_rotate_firm_code(uuid) to authenticated, service_role;
grant execute on function public.owner_get_firm_join_code(uuid) to authenticated, service_role;

commit;

-- Existing admin_get_firm_join_code() remains unchanged: it checks an active
-- admin membership and returns only that user's active firm code.
-- handle_firm_signup() remains SECURITY DEFINER and continues reading join_code
-- server-side; validate signup on staging after the grants are changed.
-- Do not rotate existing codes until all regression checks pass and pending
-- invitations have been reviewed.
