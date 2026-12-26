begin;

alter table control.tenant_licenses
  add column if not exists price_amount numeric(12,2),
  add column if not exists currency text not null default 'ZAR',
  add column if not exists billing_interval text;

do $constraints$
begin
  if not exists(select 1 from pg_constraint where conname='tenant_licenses_price_amount_nonnegative') then
    alter table control.tenant_licenses add constraint tenant_licenses_price_amount_nonnegative
      check (price_amount is null or price_amount>=0);
  end if;
  if not exists(select 1 from pg_constraint where conname='tenant_licenses_currency_zar') then
    alter table control.tenant_licenses add constraint tenant_licenses_currency_zar
      check (currency='ZAR');
  end if;
  if not exists(select 1 from pg_constraint where conname='tenant_licenses_billing_interval_valid') then
    alter table control.tenant_licenses add constraint tenant_licenses_billing_interval_valid
      check (billing_interval is null or billing_interval in ('monthly','annual','one_time'));
  end if;
end;
$constraints$;

create or replace function public.owner_set_tenant_license_pricing(
  p_firm_id uuid,p_price_amount numeric,p_billing_interval text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_price_amount is not null and (p_price_amount<0 or p_price_amount>9999999999.99) then
    raise exception 'Invalid license price amount';
  end if;
  if p_price_amount is null and p_billing_interval is not null then
    raise exception 'Billing interval cannot be set without a price';
  end if;
  if p_billing_interval is not null and p_billing_interval not in ('monthly','annual','one_time') then
    raise exception 'Invalid billing interval';
  end if;
  update control.tenant_licenses
  set price_amount=p_price_amount,currency='ZAR',billing_interval=p_billing_interval,updated_at=clock_timestamp()
  where firm_id=p_firm_id;
  if not found then raise exception 'Firm license not found'; end if;
  insert into control.platform_audit_events(actor_user_id,firm_id,action,outcome,metadata)
  values((select auth.uid()),p_firm_id,'license.pricing_updated','success',
    jsonb_build_object('price_amount',p_price_amount,'currency','ZAR','billing_interval',p_billing_interval));
  return true;
end;
$function$;

create or replace function public.owner_list_tenant_license_pricing()
returns table (
  firm_id uuid,
  plan_code text,
  price_amount numeric(12,2),
  currency text,
  billing_interval text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not control.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  return query
    select l.firm_id,l.plan_code,l.price_amount,l.currency,l.billing_interval
    from control.tenant_licenses l
    order by l.firm_id;
end;
$function$;

revoke all on function public.owner_set_tenant_license_pricing(uuid,numeric,text) from public,anon,authenticated,service_role;
grant execute on function public.owner_set_tenant_license_pricing(uuid,numeric,text) to authenticated;
revoke all on function public.owner_list_tenant_license_pricing() from public,anon,authenticated,service_role;
grant execute on function public.owner_list_tenant_license_pricing() to authenticated;

commit;
