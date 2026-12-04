do $test$
declare
  fixture record;
  overview jsonb;
begin
  select * into strict fixture from preserve_legacy_fixture;
  if pg_temp.legacy_snapshot(fixture.account_id,fixture.company_id) is distinct from fixture.snapshot then
    raise exception 'The migration changed a legacy price, subscription, payment, link or operation';
  end if;
  perform set_config('request.jwt.claim.sub',fixture.owner_id::text,true);
  overview := public.xrmovi_account_overview(fixture.company_id);
  if overview->>'plan_code' is distinct from 'fleet_5'
    or (overview->>'price_brl')::numeric is distinct from 19.90
    or overview #>> '{effective_access,tier}' is distinct from 'pro'
    or (public.xrmovi_subscription_history(fixture.company_id) #>> '{events,0,amount_brl}')::numeric is distinct from 19.90 then
    raise exception 'The old agreement is missing from the new subscription overview';
  end if;
end;
$test$;
