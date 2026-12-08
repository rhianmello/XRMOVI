-- Load the audited commercial baseline and Freemium migrations in a disposable database.
begin;

do $test$
declare
  fixture record;
  owner_id uuid;
  fixture_account uuid;
  fixture_company uuid;
  card_owner uuid;
  card_company uuid;
  pix_owner uuid;
  pix_company uuid;
  fresh_owner uuid;
  fresh_company uuid;
  fresh_account uuid;
  renewed_owner uuid;
  renewed_company uuid;
  forged_owner uuid;
  forged_company uuid;
  onboarding_owner uuid := gen_random_uuid();
  card_id uuid;
  pix_id uuid;
  old_date timestamptz := now() - interval '1 day';
  result jsonb;
begin
  if (select freemium_checkout_only from public.xrmovi_billing_launch_control where id = 1) is distinct from false
    or has_table_privilege('anon', 'public.xrmovi_billing_launch_control', 'insert, update, delete')
    or has_table_privilege('authenticated', 'public.xrmovi_billing_launch_control', 'insert, update, delete') then
    raise exception 'Cutover should be staged off with no browser writes';
  end if;

  for fixture in select * from (values
    ('card', 'start', null, null), ('pix', 'fleet_5', null, null), ('fresh', 'start', null, null),
    ('renewed', 'fleet_5', 'pix:198701001', '198701001'), ('forged', 'fleet_5', 'pix:198701099', '198701002')
  ) as cases(name, sku, provider_ref, paid_payment) loop
    owner_id := gen_random_uuid();
    insert into auth.users(id, email, email_confirmed_at) values (owner_id, owner_id || '@example.invalid', now());
    insert into xrmovi.billing_accounts(owner_id, plan_code, status)
      values (owner_id, fixture.sku, 'pending') returning id into fixture_account;
    insert into xrmovi.companies(name) values ('Cutover ' || fixture.name) returning id into fixture_company;
    insert into xrmovi.account_companies(account_id, company_id) values (fixture_account, fixture_company);
    insert into xrmovi.subscriptions(company_id, plan_code, status) values (fixture_company, fixture.sku, 'pending');
    if fixture.provider_ref is not null then
      update xrmovi.billing_accounts set provider = 'mercadopago_pix', provider_subscription_id = fixture.provider_ref,
        status = 'active', paid_through = now() + interval '2 days' where id = fixture_account;
      insert into xrmovi.pix_payment_intents
        (account_id, company_id, plan_code, amount_brl, provider_payment_id, status, paid_at)
      values (fixture_account, fixture_company, fixture.sku, 19.90, fixture.paid_payment, 'paid', now() - interval '1 month');
    end if;
    case fixture.name
      when 'card' then card_owner := owner_id; card_company := fixture_company;
      when 'pix' then pix_owner := owner_id; pix_company := fixture_company;
      when 'fresh' then fresh_owner := owner_id; fresh_company := fixture_company; fresh_account := fixture_account;
      when 'renewed' then renewed_owner := owner_id; renewed_company := fixture_company;
      when 'forged' then forged_owner := owner_id; forged_company := fixture_company;
    end case;
  end loop;

  perform set_config('request.jwt.claim.sub', card_owner::text, true);
  result := public.xrmovi_checkout_prepare(card_company, 'start');
  card_id := (result ->> 'intent_id')::uuid;
  if card_id is null or (result ->> 'amount_brl')::numeric is distinct from 19.90 then
    raise exception 'Staged cutover changed the legacy card checkout';
  end if;
  update xrmovi.billing_checkout_intents set status = 'pending', provider_subscription_id = 'real-legacy-preapproval'
  where id = card_id;

  perform set_config('request.jwt.claim.sub', pix_owner::text, true);
  result := public.xrmovi_pix_prepare(pix_company);
  pix_id := (result ->> 'id')::uuid;
  if pix_id is null or (result ->> 'amount')::numeric is distinct from 19.90 then
    raise exception 'Staged cutover changed the legacy Pix checkout';
  end if;
  update xrmovi.pix_payment_intents set status = 'pending', provider_payment_id = '198701005', expires_at = old_date
  where id = pix_id;

  update public.xrmovi_billing_launch_control set freemium_checkout_only = true where id = 1;
  perform set_config('request.jwt.claim.sub', fresh_owner::text, true);
  begin
    perform public.xrmovi_checkout_prepare(fresh_company, 'start');
    raise exception 'Cutover created a new legacy card checkout';
  exception when check_violation then null;
  end;
  begin
    perform public.xrmovi_pix_prepare(fresh_company);
    raise exception 'Cutover created a new legacy Pix checkout';
  exception when check_violation then null;
  end;
  if exists (select from xrmovi.billing_checkout_intents i where i.account_id = fresh_account)
    or exists (select from xrmovi.pix_payment_intents i where i.account_id = fresh_account) then
    raise exception 'Rejected sales persisted checkout records';
  end if;

  insert into auth.users(id, email, email_confirmed_at) values (onboarding_owner, 'cutover-onboarding@example.invalid', now());
  perform set_config('request.jwt.claim.sub', onboarding_owner::text, true);
  begin
    perform public.xrmovi_onboarding_complete('Cadastro legado desatualizado', null, 'fleet_5');
    raise exception 'Superseded onboarding created a legacy account';
  exception when check_violation then null;
  end;
  if exists (select from xrmovi.billing_accounts a where a.owner_id = onboarding_owner) then
    raise exception 'Expired onboarding created a billing account before refusing';
  end if;

  perform set_config('request.jwt.claim.sub', card_owner::text, true);
  result := public.xrmovi_checkout_prepare(card_company, 'start');
  if result is distinct from jsonb_build_object('intent_id', card_id, 'amount_brl', 19.90, 'plan', 'start',
    'payer_email', card_owner || '@example.invalid', 'existing', true,
    'provider_subscription_id', 'real-legacy-preapproval', 'intent_status', 'pending') then
    raise exception 'Cutover changed the original card identity or price: %', result;
  end if;
  begin
    perform public.xrmovi_checkout_prepare(card_company, 'pro');
    raise exception 'Cutover allowed repricing an open legacy card';
  exception when check_violation then null;
  end;

  perform set_config('request.jwt.claim.sub', pix_owner::text, true);
  result := public.xrmovi_pix_prepare(pix_company);
  if result is distinct from jsonb_build_object('id', pix_id, 'amount', 19.90, 'plan', 'fleet_5',
    'payment_id', '198701005', 'reused', true, 'expires_at', old_date) then
    raise exception 'Cutover skipped the open legacy Pix past local expiry: %', result;
  end if;
  update xrmovi.pix_payment_intents set provider_payment_id = null where id = pix_id;
  begin
    perform public.xrmovi_pix_prepare(pix_company);
    raise exception 'Cutover exposed an expired unlinked Pix to the legacy Edge';
  exception when check_violation then
    if sqlerrm not like '%reconciliação%' then raise; end if;
  end;
  if (public.xrmovi_pix_lookup(pix_company) ->> 'id')::uuid is distinct from pix_id then
    raise exception 'Cutover hid the original Pix from the reconciliation lookup';
  end if;
  update xrmovi.pix_payment_intents set provider_payment_id = '198701005' where id = pix_id;
  result := public.xrmovi_set_checkout_capacity(pix_company, 5);
  if result ->> 'code' is distinct from 'fleet_5' or (result ->> 'changed')::boolean is distinct from false then
    raise exception 'Refreshing the original legacy Pix capacity could not preserve the SKU';
  end if;
  begin
    perform public.xrmovi_set_checkout_capacity(pix_company, 6);
    raise exception 'Stale capacity UI repriced the open legacy Pix';
  exception when check_violation then null;
  end;
  begin
    perform public.xrmovi_onboarding_update(pix_company, 'Nome atualizado', null, 'start');
    raise exception 'Stale onboarding repriced the open legacy Pix';
  exception when check_violation then null;
  end;

  perform set_config('request.jwt.claim.sub', renewed_owner::text, true);
  result := public.xrmovi_pix_prepare(renewed_company);
  if result ->> 'plan' is distinct from 'fleet_5' or (result ->> 'amount')::numeric is distinct from 19.90
    or (result ->> 'reused')::boolean is distinct from false then
    raise exception 'Same-SKU proven legacy Pix renewal lost its original price: %', result;
  end if;
  perform set_config('request.jwt.claim.sub', forged_owner::text, true);
  begin
    perform public.xrmovi_pix_prepare(forged_company);
    raise exception 'A mismatched Pix reference was treated as an approved legacy renewal';
  exception when check_violation then null;
  end;

  perform set_config('request.jwt.claim.sub', fresh_owner::text, true);
  perform public.xrmovi_freemium_checkout_offer(fresh_company, 5);
  result := public.xrmovi_checkout_prepare(fresh_company, 'freemium_pro_5');
  if result ->> 'plan' is distinct from 'freemium_pro_5' or (result ->> 'amount_brl')::numeric is distinct from 29.90 then
    raise exception 'The new offer is unavailable during Freemium-only checkout: %', result;
  end if;

  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  result := public.xrmovi_checkout_settle(card_id, 'real-legacy-preapproval', 'pre-cutover-invoice',
    'pre-cutover-payment', 19.90, now());
  if result ->> 'status' is distinct from 'paid' or result ->> 'plan' is distinct from 'start' then
    raise exception 'Cutover blocked confirmation of a prior recurring card checkout: %', result;
  end if;
  result := public.xrmovi_pix_settle(pix_id, '198701005', 19.90, now());
  if result ->> 'status' is distinct from 'paid' then
    raise exception 'Cutover blocked confirmation of a prior Pix: %', result;
  end if;
end;
$test$;

rollback;
