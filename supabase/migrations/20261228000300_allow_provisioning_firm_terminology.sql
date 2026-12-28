-- Allow active members of a provisioning firm to read that firm's own profile.
-- Keep suspended firms hidden and do not expose any other firm's row.
drop policy if exists "Members can view own firm" on public.firm_accounts;
create policy "Members can view own firm"
on public.firm_accounts
for select
to authenticated
using (
  id = private.current_firm_id()
  and status in ('active', 'provisioning')
);

-- A firm administrator may set terminology during onboarding as well as after activation.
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

  if p_profile is null or p_profile not in ('legal', 'logistics') then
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
    and status in ('active', 'provisioning');

  if not found then
    raise exception 'Firm not found or suspended';
  end if;

  return p_profile;
end;
$$;

revoke all on function public.admin_set_firm_terminology(text) from public, anon;
grant execute on function public.admin_set_firm_terminology(text) to authenticated;
