begin;

do $test$
declare
  owner_id uuid := gen_random_uuid();
  unlinked_account uuid;
  card_account uuid;
  other_account uuid;
  pix_account uuid;
  pix_company uuid;
  pix_status record;
  api_role text;
  initial_time timestamptz := '2026-11-01 12:00:00+00';
  paid_time timestamptz := '2026-11-01 12:15:00+00';
  canceled_time timestamptz := '2026-11-01 12:30:00+00';
begin
  insert into auth.users (id, email) values (owner_id, 'provider-replacement@example.invalid');
  insert into xrmovi.billing_accounts (owner_id, plan_code, status)
    values (owner_id, 'start', 'pending') returning id into unlinked_account;
  if xrmovi.billing_provider_replacement_allowed(unlinked_account) is distinct from true then
    raise exception 'An account without a linked instrument should be eligible';
  end if;
  if xrmovi.billing_provider_replacement_allowed(gen_random_uuid()) is distinct from false
    or xrmovi.billing_provider_replacement_allowed(null) is distinct from false then
    raise exception 'Unknown or missing account must fail closed';
  end if;

  insert into xrmovi.billing_accounts (owner_id, plan_code, status, provider, provider_subscription_id)
    values (owner_id, 'start', 'canceled', 'mercadopago', 'replacement-card-1') returning id into card_account;
  insert into xrmovi.billing_accounts (owner_id, plan_code, status, provider, provider_subscription_id)
    values (owner_id, 'start', 'canceled', 'mercadopago', 'replacement-card-2') returning id into other_account;
  insert into xrmovi.billing_cancellations
    (account_id, provider_subscription_id, canceled_by, channel, reason, canceled_at, provider_status)
    values (other_account, 'replacement-card-1', owner_id, 'customer', 'Test cancellation evidence', canceled_time, 'canceled'),
      (card_account, 'replacement-previous-card', owner_id, 'customer', 'Test cancellation evidence', canceled_time, 'canceled');

  if xrmovi.billing_provider_replacement_allowed(card_account) is distinct from false then
    raise exception 'Cancellation evidence must match both account and current card reference';
  end if;

  update xrmovi.billing_cancellations c set account_id = card_account, provider_status = 'paused'
    where c.provider_subscription_id = 'replacement-card-1';
  if xrmovi.billing_provider_replacement_allowed(card_account) is distinct from false then
    raise exception 'Non-canceled provider evidence cannot release a card';
  end if;
  update xrmovi.billing_cancellations c set provider_status = 'canceled'
    where c.provider_subscription_id = 'replacement-card-1';
  update xrmovi.billing_accounts a set status = 'active' where a.id = card_account;
  if xrmovi.billing_provider_replacement_allowed(card_account) is distinct from false then
    raise exception 'An active recurring card cannot be replaced based on past cancellation evidence';
  end if;
  update xrmovi.billing_accounts a set status = 'canceled' where a.id = card_account;
  if xrmovi.billing_provider_replacement_allowed(card_account) is distinct from true
    or xrmovi.billing_provider_replacement_allowed(card_account, canceled_time + interval '1 second') is distinct from true
    or xrmovi.billing_provider_replacement_allowed(card_account, canceled_time) is distinct from false
    or xrmovi.billing_provider_replacement_allowed(card_account, canceled_time - interval '1 second') is distinct from false then
    raise exception 'A replacement card intent must be strictly newer than trusted cancellation';
  end if;

  insert into xrmovi.billing_accounts (owner_id, plan_code, status, provider, provider_subscription_id)
    values (owner_id, 'start', 'active', 'mercadopago_pix', 'pix:857100') returning id into pix_account;
  insert into xrmovi.companies (name) values ('Synthetic company') returning id into pix_company;
  insert into xrmovi.pix_payment_intents
    (account_id, company_id, plan_code, amount_brl, status, provider_payment_id, created_at, paid_at)
    values (other_account, pix_company, 'start', 19.90, 'paid', '857100', initial_time, paid_time),
      (pix_account, pix_company, 'start', 19.90, 'paid', '857101', initial_time, paid_time);
  if xrmovi.billing_provider_replacement_allowed(pix_account) is distinct from false then
    raise exception 'Pix evidence must match both account and current payment reference';
  end if;

  update xrmovi.billing_accounts a set provider_subscription_id = 'pix:857101' where a.id = pix_account;
  for pix_status in
    select * from (values
      ('created', false), ('pending', false), ('paid', true), ('refunded', true),
      ('charged_back', true), ('expired', true), ('failed', true)
    ) as scenarios(status, eligible)
  loop
    update xrmovi.pix_payment_intents i set status = pix_status.status
      where i.provider_payment_id = '857101';
    if xrmovi.billing_provider_replacement_allowed(pix_account) is distinct from pix_status.eligible then
      raise exception 'Unexpected replacement eligibility for Pix status %', pix_status.status;
    end if;
  end loop;

  update xrmovi.pix_payment_intents i set status = 'paid' where i.provider_payment_id = '857101';
  if xrmovi.billing_provider_replacement_allowed(pix_account, paid_time + interval '1 second') is distinct from true
    or xrmovi.billing_provider_replacement_allowed(pix_account, paid_time) is distinct from false
    or xrmovi.billing_provider_replacement_allowed(pix_account, initial_time + interval '1 second') is distinct from false then
    raise exception 'A Pix replacement must postdate the verified payment when present';
  end if;
  update xrmovi.pix_payment_intents i set status = 'expired', paid_at = null
    where i.provider_payment_id = '857101';
  if xrmovi.billing_provider_replacement_allowed(pix_account, initial_time + interval '1 second') is distinct from true
    or xrmovi.billing_provider_replacement_allowed(pix_account, initial_time) is distinct from false then
    raise exception 'A Pix replacement without a paid timestamp must postdate original creation';
  end if;
  update xrmovi.billing_accounts a set provider_subscription_id = '857101' where a.id = pix_account;
  if xrmovi.billing_provider_replacement_allowed(pix_account) is distinct from false then
    raise exception 'A malformed Pix instrument reference must fail closed';
  end if;

  foreach api_role in array array['anon', 'authenticated', 'service_role'] loop
    if has_function_privilege(api_role, 'xrmovi.billing_provider_replacement_allowed(uuid,timestamptz)', 'EXECUTE') then
      raise exception 'Provider replacement predicate exposed to %', api_role;
    end if;
  end loop;
end;
$test$;

rollback;
