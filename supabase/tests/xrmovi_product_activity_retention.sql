begin;

do $test$
declare
  actor uuid := gen_random_uuid();
  company uuid;
  account uuid;
  local_day date := (now() at time zone 'America/Sao_Paulo')::date;
  signup jsonb;
begin
  insert into auth.users(id,email,email_confirmed_at) values (actor,'retention@example.invalid',now());
  perform set_config('request.jwt.claim.sub',actor::text,true);
  signup := public.xrmovi_freemium_register('Retenção sintética');
  company := (signup->>'company_id')::uuid;
  account := (signup->>'account_id')::uuid;
  insert into xrmovi.product_activity_daily values (company,actor,local_day-90),(company,actor,local_day-89),(company,actor,local_day);
  insert into xrmovi.free_upgrade_demand_daily values (company,'alerts',local_day-90),(company,'alerts',local_day-89),(company,'alerts',local_day);

  perform xrmovi.prune_freemium_activity();
  perform xrmovi.prune_freemium_activity();

  if (select array_agg(activity_day order by activity_day) from xrmovi.product_activity_daily where company_id=company)
      is distinct from array[local_day-89,local_day]
    or (select array_agg(activity_day order by activity_day) from xrmovi.free_upgrade_demand_daily where company_id=company)
      is distinct from array[local_day-89,local_day]
    or not exists(select from xrmovi.free_account_acquisition where account_id=account)
    or not exists(select from xrmovi.account_companies where account_id=account and company_id=company)
    or has_function_privilege('authenticated','xrmovi.prune_freemium_activity()','EXECUTE') then
    raise exception 'Retention affected acquisition, company data, current metrics or ACL';
  end if;
end;
$test$;

rollback;
