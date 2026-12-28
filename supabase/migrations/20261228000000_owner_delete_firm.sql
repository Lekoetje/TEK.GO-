create or replace function public.owner_delete_firm(p_firm_id uuid)
returns text
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if not private.is_platform_owner() then
    raise exception 'Platform owner access required';
  end if;

  if not exists (select 1 from public.firm_accounts where id = p_firm_id) then
    raise exception 'Firm not found';
  end if;

  delete from public.activity_logs where firm_id = p_firm_id;
  delete from public.calendar_reminders where firm_id = p_firm_id;
  delete from public.calendar_events where firm_id = p_firm_id;
  delete from public.case_documents where firm_id = p_firm_id;
  delete from public.matter_cases where firm_id = p_firm_id;
  delete from public.firm_accounts where id = p_firm_id;

  return 'Firm permanently deleted.';
end;
$function$;

revoke all on function public.owner_delete_firm(uuid) from public;
revoke all on function public.owner_delete_firm(uuid) from anon;
grant execute on function public.owner_delete_firm(uuid) to authenticated;
