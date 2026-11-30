-- Load the audited commercial baseline in a disposable database before running.
begin;

do $test$
declare
  card_owner uuid := gen_random_uuid();
  pix_owner uuid := gen_random_uuid();
  card_company uuid;
  pix_company uuid;
  other_pix_company uuid;
  card_account uuid;
  pix_account uuid;
  card_intent uuid;
  pix_intent uuid;
  result jsonb;
begin
  if not has_function_privilege('authenticated', 'public.xrmovi_checkout_prepare(uuid,text)', 'EXECUTE')
    or has_function_privilege('anon', 'public.xrmovi_checkout_prepare(uuid,text)', 'EXECUTE') then
    raise exception 'Unexpected card checkout privileges';
  end if;

  insert into auth.users (id, email) values
    (card_owner, 'legacy-card@example.invalid'),
    (pix_owner, 'legacy-pix@example.invalid');
  insert into xrmovi.billing_accounts (owner_id, plan_code, status)
    values (card_owner, 'start', 'pending') returning id into card_account;
  insert into xrmovi.billing_accounts (owner_id, plan_code, status, trial_started_at, trial_used_at, trial_end)
    values (pix_owner, 'fleet_5', 'trial', now(), now(), now() + interval '7 days') returning id into pix_account;
  insert into xrmovi.companies (name) values ('Empresa teste cartão') returning id into card_company;
  insert into xrmovi.companies (name) values ('Empresa teste Pix') returning id into pix_company;
  insert into xrmovi.companies (name) values ('Outra filial teste Pix') returning id into other_pix_company;
  insert into xrmovi.account_companies (account_id, company_id) values
    (card_account, card_company), (pix_account, pix_company), (pix_account, other_pix_company);

  perform set_config('request.jwt.claim.sub', pix_owner::text, true);
  begin
    perform public.xrmovi_checkout_prepare(card_company, 'start');
    raise exception 'Another account can start card checkout';
  exception when insufficient_privilege then null;
  end;

  result := public.xrmovi_pix_prepare(pix_company);
  pix_intent := (result ->> 'id')::uuid;
  if pix_intent is null or (result ->> 'amount')::numeric is distinct from 19.90 then
    raise exception 'Legacy Pix was not reserved as expected';
  end if;

  begin
    perform public.xrmovi_checkout_prepare(pix_company, 'fleet_5');
    raise exception 'Card reservation allowed while a Pix is created';
  exception when check_violation then
    if position('Pix' in sqlerrm) = 0 then raise; end if;
  end;

  update xrmovi.pix_payment_intents set status = 'pending', provider_payment_id = '123456789'
  where id = pix_intent;
  begin
    perform public.xrmovi_checkout_prepare(other_pix_company, 'fleet_5');
    raise exception 'Card reservation allowed on another company of the same account';
  exception when check_violation then
    if position('Pix' in sqlerrm) = 0 then raise; end if;
  end;

  update xrmovi.pix_payment_intents set expires_at = now() - interval '1 minute'
  where id = pix_intent;
  begin
    perform public.xrmovi_checkout_prepare(other_pix_company, 'fleet_5');
    raise exception 'Card reservation allowed while an expired-looking Pix is unresolved';
  exception when check_violation then
    if position('Pix' in sqlerrm) = 0 then raise; end if;
  end;
  if exists (select from xrmovi.billing_checkout_intents where account_id = pix_account) then
    raise exception 'Rejected card checkout left an intent behind';
  end if;

  perform set_config('request.jwt.claim.sub', card_owner::text, true);
  result := public.xrmovi_checkout_prepare(card_company, 'start');
  card_intent := (result ->> 'intent_id')::uuid;
  if card_intent is null or result is distinct from jsonb_build_object(
    'intent_id', card_intent, 'amount_brl', 19.90, 'plan', 'start',
    'payer_email', 'legacy-card@example.invalid', 'existing', false,
    'provider_subscription_id', null, 'intent_status', 'created'
  ) then
    raise exception 'Legacy card reservation changed shape or price: %', result;
  end if;

  begin
    perform public.xrmovi_pix_prepare(card_company);
    raise exception 'Pix reservation allowed while a card is created';
  exception when check_violation then
    if position('cartão' in sqlerrm) = 0 then raise; end if;
  end;

  update xrmovi.billing_checkout_intents set status = 'pending', provider_subscription_id = 'legacy-preapproval'
  where id = card_intent;
  result := public.xrmovi_checkout_prepare(card_company, 'start');
  if result is distinct from jsonb_build_object(
    'intent_id', card_intent, 'amount_brl', 19.90, 'plan', 'start',
    'payer_email', 'legacy-card@example.invalid', 'existing', true,
    'provider_subscription_id', 'legacy-preapproval', 'intent_status', 'pending'
  ) or (select count(*) from xrmovi.billing_checkout_intents where account_id = card_account) <> 1 then
    raise exception 'Legacy card recovery opened a second intent or changed the payload: %', result;
  end if;

  update xrmovi.pix_payment_intents set status = 'expired' where id = pix_intent;
  perform set_config('request.jwt.claim.sub', pix_owner::text, true);
  result := public.xrmovi_checkout_prepare(other_pix_company, 'fleet_5');
  if (result ->> 'intent_id')::uuid is null
    or (result ->> 'amount_brl')::numeric is distinct from 19.90
    or result ->> 'plan' is distinct from 'fleet_5'
    or (select count(*) from xrmovi.billing_checkout_intents where account_id = pix_account) <> 1 then
    raise exception 'Resolved Pix prevented legacy card reservation: %', result;
  end if;
end;
$test$;

rollback;
