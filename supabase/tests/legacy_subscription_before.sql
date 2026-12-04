create temporary table preserve_legacy_fixture(account_id uuid, company_id uuid, owner_id uuid, snapshot jsonb);

create function pg_temp.legacy_snapshot(p_account uuid,p_company uuid)
returns jsonb language sql stable set search_path='' as $function$
  select jsonb_build_object(
    'account',(select to_jsonb(a) from xrmovi.billing_accounts a where a.id=p_account),
    'subscription',(select to_jsonb(s) from xrmovi.subscriptions s where s.company_id=p_company),
    'prices',(select jsonb_object_agg(code,monthly_brl) from xrmovi.plans where code in ('fleet_5','pro')),
    'members',(select jsonb_agg(to_jsonb(m) order by user_id) from xrmovi.memberships m where m.company_id=p_company),
    'vehicles',(select jsonb_agg(to_jsonb(v) order by id) from xrmovi.vehicles v where v.company_id=p_company),
    'drivers',(select jsonb_agg(to_jsonb(d) order by id) from xrmovi.drivers d where d.company_id=p_company),
    'receipts',(select jsonb_agg(to_jsonb(l) order by id) from xrmovi.billing_ledger l where l.account_id=p_account)
  );
$function$;

do $fixture$
declare
  holder uuid := coalesce(nullif(current_setting('xrmovi.test_owner',true),'')::uuid,gen_random_uuid());
  account uuid;
  company uuid;
  checkout uuid;
  driver uuid;
  paid_until timestamptz := now()+interval '19 days';
begin
  insert into auth.users(id,email,email_confirmed_at) values (holder,'legacy-holder@example.invalid',now())
    on conflict (id) do nothing;
  insert into xrmovi.billing_accounts(owner_id,plan_code,status,paid_through,provider,provider_subscription_id)
    values (holder,'fleet_5','active',paid_until,'mercadopago','fixture-existing-contract') returning id into account;
  insert into xrmovi.companies(name) values ('Frota sintética legada') returning id into company;
  insert into xrmovi.account_companies(account_id,company_id) values (account,company);
  insert into xrmovi.subscriptions(company_id,plan_code,status,paid_through,provider_subscription_id)
    values (company,'fleet_5','active',paid_until,'fixture-existing-contract');
  insert into xrmovi.billing_checkout_intents(account_id,plan_code,requested_by,amount_brl,status,provider_subscription_id)
    values (account,'fleet_5',holder,19.90,'paid','fixture-existing-contract') returning id into checkout;
  insert into xrmovi.billing_ledger(account_id,checkout_id,provider,event_id,provider_payment_id,amount_brl)
    values (account,checkout,'mercadopago','fixture-existing-event','fixture-existing-payment',19.90);
  insert into xrmovi.memberships(company_id,user_id,role) values(company,holder,'owner');
  insert into xrmovi.drivers(company_id,name) values(company,'Motorista sintético legado') returning id into driver;
  insert into xrmovi.vehicles(company_id,plate,model,odometer_value,driver_id)
    values(company,'LEG1A23','Veículo sintético legado',10050,driver);
  insert into preserve_legacy_fixture values(account,company,holder,pg_temp.legacy_snapshot(account,company));
end;
$fixture$;
