-- Firm-specific terminology profile. Defaults to legal so existing law firms are unchanged.
alter table public.firm_accounts
  add column if not exists terminology_profile text not null default 'legal';

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'firm_accounts_terminology_profile_check'
      and conrelid = 'public.firm_accounts'::regclass
  ) then
    alter table public.firm_accounts
      add constraint firm_accounts_terminology_profile_check
      check (terminology_profile in ('legal', 'logistics'));
  end if;
end
$$;

create or replace function public.admin_set_firm_terminology(p_profile text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_firm_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  if p_profile not in ('legal', 'logistics') then
    raise exception 'Unsupported terminology profile';
  end if;

  v_firm_id := private.current_firm_id();

  if v_firm_id is null or not exists (
    select 1
    from public.firm_members fm
    where fm.firm_id = v_firm_id
      and fm.user_id = auth.uid()
      and fm.active = true
      and fm.role = 'admin'
  ) then
    raise exception 'Firm administrator access required';
  end if;

  update public.firm_accounts
  set terminology_profile = p_profile
  where id = v_firm_id
    and status = 'active';

  if not found then
    raise exception 'Firm not found or inactive';
  end if;

  return p_profile;
end;
$$;

revoke all on function public.admin_set_firm_terminology(text) from public, anon;
grant execute on function public.admin_set_firm_terminology(text) to authenticated;
