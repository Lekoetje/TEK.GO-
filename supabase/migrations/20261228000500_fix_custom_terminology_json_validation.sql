-- Fix JSONB object-size validation and normalise labels before saving.
create or replace function public.admin_set_firm_terminology_preferences(
  p_profile text,
  p_overrides jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_firm_id uuid;
  v_item record;
  v_value text;
  v_normalized jsonb := '{}'::jsonb;
  v_allowed_keys text[] := array[
    'Case Files','Case file','Case number','Client','Opposing party','Court',
    'Assigned lawyer','Hearing / filing deadline','Create case',
    'Documents in this case','Research Assistant','Backups','Access & Members'
  ];
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  if p_profile is null or p_profile not in ('legal', 'logistics') then
    raise exception 'Unsupported terminology profile';
  end if;

  if p_overrides is null or jsonb_typeof(p_overrides) is distinct from 'object' then
    raise exception 'Custom terminology must be a JSON object';
  end if;

  if (select count(*) from jsonb_object_keys(p_overrides)) > 13 then
    raise exception 'Too many custom terminology labels';
  end if;

  for v_item in select key, value from jsonb_each(p_overrides)
  loop
    if not (v_item.key = any(v_allowed_keys)) or jsonb_typeof(v_item.value) <> 'string' then
      raise exception 'Unsupported custom terminology label';
    end if;

    v_value := btrim(v_item.value #>> '{}');
    if length(v_value) > 60 or v_value = '' or v_value ~ '[<>&"]' then
      raise exception 'Labels must be 1–60 characters and cannot contain markup characters';
    end if;

    v_normalized := v_normalized || jsonb_build_object(v_item.key, v_value);
  end loop;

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
  set terminology_profile = p_profile,
      terminology_overrides = v_normalized
  where id = v_firm_id
    and status in ('active', 'provisioning');

  if not found then
    raise exception 'Firm not found or inactive';
  end if;

  return jsonb_build_object(
    'profile', p_profile,
    'overrides', v_normalized
  );
end;
$$;

revoke all on function public.admin_set_firm_terminology_preferences(text, jsonb)
  from public, anon;
grant execute on function public.admin_set_firm_terminology_preferences(text, jsonb)
  to authenticated;
