begin;

do $test$
declare
  card_owner uuid := gen_random_uuid();
  pix_owner uuid := gen_random_uuid();
  old_owner uuid := gen_random_uuid();
  card_account uuid;
  card_company uuid;
  pix_account uuid;
  pix_company uuid;
  old_account uuid;
  old_company uuid;
  row_id uuid;
  result jsonb;
begin
  insert into auth.users(id, email, email_confirmed_at) values
    (card_owner, 'quote-card@example.invalid', now()), (pix_owner, 'quote-pix@example.invalid', now()),
    (old_owner, 'quote-legacy@example.invalid', now());
  perform set_config('request.jwt.claim.sub', card_owner::text, true);
  result := public.xrmovi_freemium_register('Cotação cartão');
  card_account := (result ->> 'account_id')::uuid;
  card_company := (result ->> 'company_id')::uuid;
  perform set_config('request.jwt.claim.sub', pix_owner::text, true);
  result := public.xrmovi_freemium_register('Cotação Pix');
  pix_account := (result ->> 'account_id')::uuid;
  pix_company := (result ->> 'company_id')::uuid;

  if has_table_privilege('authenticated', 'xrmovi.freemium_checkout_offers', 'select, insert, update, delete')
    or has_function_privilege('anon', 'public.xrmovi_freemium_checkout_offer(uuid,integer)', 'execute') then
    raise exception 'Offer state is accessible without owner authorization';
  end if;
  begin
    perform public.xrmovi_freemium_checkout_offer(card_company, 7);
    raise exception 'Another owner selected an offer';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub', card_owner::text, true);
  begin
    perform public.xrmovi_set_checkout_capacity(card_company, 7);
    raise exception 'A Freemium account converted into a legacy quote';
  exception when check_violation then null;
  end;
  begin
    perform public.xrmovi_onboarding_update(card_company, 'Outra empresa', null, 'start');
    raise exception 'Legacy onboarding repriced a Freemium account';
  exception when check_violation then null;
  end;
  begin
    perform public.xrmovi_checkout_prepare(card_company, 'start');
    raise exception 'Freemium account obtained a legacy checkout';
  exception when check_violation then null;
  end;

  result := public.xrmovi_freemium_checkout_offer(card_company, 7);
  if result ->> 'code' is distinct from 'freemium_pro_7'
    or (result ->> 'monthly_brl')::numeric is distinct from 37.90
    or not exists (select from xrmovi.billing_accounts a where a.id = card_account
      and a.plan_code = 'freemium_pro_5' and a.paid_through is null)
    or not exists (select from xrmovi.subscriptions s where s.company_id = card_company and s.plan_code = 'freemium_pro_5') then
    raise exception 'Selecting a quote modified the stored subscription or price: %', result;
  end if;
  begin
    perform public.xrmovi_checkout_prepare(card_company, 'freemium_pro_5');
    raise exception 'Checkout ignored the selected price';
  exception when check_violation then null;
  end;

  result := public.xrmovi_checkout_prepare(card_company, 'freemium_pro_7');
  row_id := (result ->> 'intent_id')::uuid;
  if row_id is null or (result ->> 'amount_brl')::numeric is distinct from 37.90 then
    raise exception 'Card checkout did not bind the selected quote: %', result;
  end if;
  begin
    perform public.xrmovi_freemium_checkout_offer(card_company, 6);
    raise exception 'Owner changed an open quote';
  exception when check_violation then null;
  end;
  update xrmovi.billing_checkout_intents set provider_subscription_id = 'synthetic-card-quote', status = 'pending' where id = row_id;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  result := public.xrmovi_checkout_settle(row_id, 'synthetic-card-quote', 'synthetic-quote-invoice', 'synthetic-quote-payment', 37.90, now());
  if result ->> 'status' is distinct from 'paid'
    or not exists (select from xrmovi.billing_accounts a where a.id = card_account and a.plan_code = 'freemium_pro_7') then
    raise exception 'Verified card settlement did not promote the selected plan';
  end if;

  perform set_config('request.jwt.claims', '{}', true);
  perform set_config('request.jwt.claim.sub', pix_owner::text, true);
  perform public.xrmovi_freemium_checkout_offer(pix_company, 6);
  result := public.xrmovi_pix_prepare(pix_company);
  row_id := (result ->> 'id')::uuid;
  if result ->> 'plan' is distinct from 'freemium_pro_6' or (result ->> 'amount')::numeric is distinct from 33.90
    or not exists (select from xrmovi.billing_accounts a where a.id = pix_account and a.plan_code = 'freemium_pro_5') then
    raise exception 'Pix must use the offer without prematurely changing the billing plan';
  end if;
  update xrmovi.pix_payment_intents set provider_payment_id = '602611001', status = 'pending' where id = row_id;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  result := public.xrmovi_pix_settle(row_id, '602611001', 33.90, now());
  if result ->> 'status' is distinct from 'paid'
    or not exists (select from xrmovi.billing_accounts a where a.id = pix_account and a.plan_code = 'freemium_pro_6')
    or not exists (select from xrmovi.subscriptions s where s.company_id = pix_company and s.plan_code = 'freemium_pro_6') then
    raise exception 'Verified Pix settlement did not promote the selected price and capacity';
  end if;

  perform set_config('request.jwt.claims', '{}', true);
  perform set_config('request.jwt.claim.sub', old_owner::text, true);
  insert into xrmovi.billing_accounts(owner_id, plan_code, status)
    values (old_owner, 'start', 'pending') returning id into old_account;
  insert into xrmovi.companies(name) values ('Cotação legada') returning id into old_company;
  insert into xrmovi.account_companies values (old_account, old_company);
  insert into xrmovi.subscriptions (company_id, plan_code, status) values (old_company, 'start', 'pending');
  result := public.xrmovi_checkout_prepare(old_company, 'start');
  row_id := (result ->> 'intent_id')::uuid;
  if (result ->> 'amount_brl')::numeric is distinct from 19.90 then
    raise exception 'Legacy purchase amount changed: %', result;
  end if;
  begin
    perform public.xrmovi_freemium_checkout_offer(old_company, 7);
    raise exception 'A legacy 19.90 checkout was replaced while still open';
  exception when check_violation then null;
  end;

  update xrmovi.billing_checkout_intents set provider_subscription_id = 'synthetic-legacy-quote', status = 'pending' where id = row_id;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  result := public.xrmovi_checkout_settle(row_id, 'synthetic-legacy-quote', 'synthetic-old-invoice', 'synthetic-old-pay', 19.90, now());
  if result ->> 'status' is distinct from 'paid' then
    raise exception 'Legacy checkout could not be completed';
  end if;
  perform set_config('request.jwt.claims', '{}', true);
  perform public.xrmovi_freemium_checkout_offer(old_company, 8);
  if not exists (select from xrmovi.billing_accounts a where a.id = old_account and a.plan_code = 'start'
    and a.provider_subscription_id = 'synthetic-legacy-quote')
    or not exists (select from xrmovi.subscriptions s where s.company_id = old_company and s.plan_code = 'start') then
    raise exception 'Selecting an offer replaced the legacy subscription';
  end if;
  begin
    perform public.xrmovi_checkout_prepare(old_company, 'freemium_pro_8');
    raise exception 'A second recurring obligation was created before the previous one stopped';
  exception when check_violation then null;
  end;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  result := public.xrmovi_checkout_settle(row_id, 'synthetic-legacy-quote', 'synthetic-old-renewal', 'synthetic-old-pay-2', 19.90, now());
  if result ->> 'status' is distinct from 'paid' or result ->> 'plan' is distinct from 'start' then
    raise exception 'Open offer affected price of an existing subscription renewal';
  end if;
end;
$test$;

rollback;
