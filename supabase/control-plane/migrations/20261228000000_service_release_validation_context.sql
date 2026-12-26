begin;

create or replace function public.service_get_template_release_validation_context(
  p_template_version text
)
returns table (
  template_version text,
  manifest_sha256 text,
  bundle_sha256 text,
  release_state text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if auth.role() <> 'service_role' then raise exception 'Service role access required'; end if;
  return query
    select r.template_version,r.manifest_sha256,r.bundle_sha256,r.release_state
    from control.release_versions r
    where r.template_version=p_template_version;
end;
$function$;

revoke all on function public.service_get_template_release_validation_context(text)
  from public,anon,authenticated,service_role;
grant execute on function public.service_get_template_release_validation_context(text)
  to service_role;

commit;
