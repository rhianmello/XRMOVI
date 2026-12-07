begin;
do $test$
declare
  customer uuid := gen_random_uuid();
  payment_account uuid;
  expires_account uuid;
  active_trial uuid;
  expired_trial uuid;
  checkout uuid;
  company uuid;
  claim record;
  retried record;
  count_claimed integer;
begin
  if has_function_privilege('authenticated','public.xrmovi_subscription_mail_claim(integer)','EXECUTE')
    or has_table_privilege('anon','xrmovi.subscription_mail','SELECT') then
    raise exception 'Notice queue is exposed';
  end if;
  begin
    perform public.xrmovi_subscription_mail_claim();
    raise exception 'Unauthorized notices claimed';
  exception when insufficient_privilege then null;
  end;

  update xrmovi.subscription_mail_start set activated_at=now()-interval '72 hours';
  insert into auth.users(id,email,email_confirmed_at) values(customer,'notice@example.invalid',now());
  insert into xrmovi.billing_accounts(owner_id,plan_code,status,trial_started_at,trial_end)
    values(customer,'fleet_5','trial',now()-interval '1 hour',now()+interval '6 days') returning id into active_trial;
  insert into xrmovi.billing_accounts(owner_id,plan_code,status,trial_started_at,trial_end)
    values(customer,'fleet_5','trial',now()-interval '7 days',now()-interval '1 hour') returning id into expired_trial;
  insert into xrmovi.billing_accounts(owner_id,plan_code,status,paid_through,provider,provider_subscription_id)
    values(customer,'fleet_5','active',now()+interval '30 days','mercadopago','synthetic-preapproval') returning id into payment_account;
  insert into xrmovi.billing_accounts(owner_id,plan_code,status,paid_through,provider,provider_subscription_id)
    values(customer,'fleet_5','canceled',now()-interval '30 minutes','mercadopago','past-preapproval') returning id into expires_account;

  insert into xrmovi.billing_checkout_intents(account_id,plan_code,requested_by,amount_brl,status)
    values(payment_account,'fleet_5',customer,19.90,'paid') returning id into checkout;
  insert into xrmovi.billing_ledger(account_id,checkout_id,provider,event_id,provider_payment_id,amount_brl)
    values(payment_account,checkout,'mercadopago','fixture-new-event','fixture-same-receipt',19.90);
  insert into xrmovi.companies(name) values('Empresa de e-mail sintética') returning id into company;
  insert into xrmovi.pix_payment_intents(account_id,company_id,plan_code,amount_brl,status,paid_at,provider_payment_id)
    values(payment_account,company,'fleet_5',19.90,'paid',now(),'fixture-same-receipt');

  insert into xrmovi.billing_checkout_intents(account_id,plan_code,requested_by,amount_brl,status)
    values(expires_account,'fleet_5',customer,19.90,'paid') returning id into checkout;
  insert into xrmovi.billing_ledger(account_id,checkout_id,provider,event_id,provider_payment_id,amount_brl,confirmed_at)
    values(expires_account,checkout,'mercadopago','fixture-old-event','fixture-old-receipt',19.90,now()-interval '1 month');

  perform set_config('request.jwt.claims','{"role":"service_role"}',true);
  select * into strict claim from public.xrmovi_subscription_mail_claim(1);
  if claim.kind <> 'trial_started' and claim.kind <> 'trial_ended' then
    raise exception 'Missing trial service notice';
  end if;
  if (select array_agg(m.kind order by m.kind) from xrmovi.subscription_mail m)
    is distinct from array['payment','returned_free','trial_ended','trial_started'] then
    raise exception 'Queue missed a transition or duplicated a receipt across methods';
  end if;
  if not public.xrmovi_subscription_mail_finish(claim.id,claim.lease,false) then
    raise exception 'A known delivery lease could not be released';
  end if;
  update xrmovi.subscription_mail m set available_at=now()-interval '1 second' where m.id=claim.id;
  select * into strict retried from public.xrmovi_subscription_mail_claim(1);
  if retried.id<>claim.id or retried.lease=claim.lease
    or public.xrmovi_subscription_mail_finish(claim.id,claim.lease,true)
    or not public.xrmovi_subscription_mail_finish(retried.id,retried.lease,true) then
    raise exception 'Retry did not retain the notice identity or an obsolete lease was accepted';
  end if;
  select count(*) into count_claimed from public.xrmovi_subscription_mail_claim(100);
  if count_claimed<>3 or exists(select from public.xrmovi_subscription_mail_claim()) then
    raise exception 'Batch limit or leasing failed';
  end if;
end;
$test$;
rollback;
