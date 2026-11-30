begin;

do $test$
declare
  scenario record;
  effective record;
  owner_id uuid;
  billing_id uuid;
  company_id uuid;
  checkout_id uuid;
  provider_reference text;
  legacy_pro boolean;
  api_role text;
begin
  for scenario in
    select * from (values
      ('pending', 'unclassified', null, null, null, false, false, 'free'),
      ('pending', 'internal', null, null, null, false, false, 'free'),
      ('trial', 'external', 'future', null, null, false, false, 'trial'),
      ('trial', 'external', 'expired', null, null, false, false, 'free'),
      ('trial', 'external', 'unstarted', null, null, false, false, 'free'),
      ('active', 'external', null, 'future', null, false, false, 'free'),
      ('active', 'external', null, 'future', 'card', false, false, 'paid'),
      ('active', 'external', null, 'future', 'pix', false, false, 'paid'),
      ('active', 'external', null, 'expired', 'card', false, false, 'free'),
      ('canceled', 'external', null, 'future', 'card', false, false, 'paid'),
      ('canceled', 'external', null, 'expired', 'card', false, false, 'free'),
      ('past_due', 'external', null, 'future', 'card', false, false, 'free'),
      ('paused', 'external', null, 'future', 'card', false, false, 'free'),
      ('pending', 'homologation', null, null, null, true, false, 'exempt'),
      ('active', 'external', null, 'future', null, true, false, 'exempt'),
      ('active', 'external', null, 'future', 'card', true, false, 'paid'),
      ('active', 'internal', null, 'future', 'card', true, true, 'blocked'),
      ('pending', 'homologation', null, null, null, true, true, 'blocked')
    ) cases(billing_status, classification, trial_period, paid_period, evidence, waiver, blocked, access_state)
  loop
    owner_id := gen_random_uuid();
    insert into auth.users(id, email) values (owner_id, owner_id || '@example.invalid');
    insert into xrmovi.billing_accounts(owner_id, plan_code, status)
      values (owner_id, 'pro', 'pending') returning id into billing_id;
    insert into xrmovi.companies(name) values ('Empresa sintética') returning id into company_id;
    insert into xrmovi.account_companies values (billing_id, company_id);

    provider_reference := case scenario.evidence
      when 'card' then 'card-' || billing_id
      when 'pix' then 'pix:' || billing_id
    end;
    update xrmovi.billing_accounts set
      status = scenario.billing_status,
      trial_started_at = case when scenario.trial_period in ('future', 'expired') then now() - interval '2 days' end,
      trial_end = case
        when scenario.trial_period in ('future', 'unstarted') then now() + interval '5 days'
        when scenario.trial_period = 'expired' then now()
      end,
      paid_through = case
        when scenario.paid_period = 'future' then now() + interval '1 month'
        when scenario.paid_period = 'expired' then now()
      end,
      provider = case scenario.evidence when 'card' then 'mercadopago' when 'pix' then 'mercadopago_pix' end,
      provider_subscription_id = provider_reference
    where id = billing_id;

    if scenario.evidence = 'card' then
      insert into xrmovi.billing_checkout_intents (account_id, plan_code, requested_by, amount_brl, status)
        values (billing_id, 'pro', owner_id, 39.90, 'paid') returning id into checkout_id;
      insert into xrmovi.billing_ledger (account_id, checkout_id, provider, event_id, amount_brl)
        values (billing_id, checkout_id, 'mercadopago', 'event-' || billing_id, 39.90);
    elsif scenario.evidence = 'pix' then
      insert into xrmovi.pix_payment_intents
        (account_id, company_id, plan_code, amount_brl, status, provider_payment_id)
        values (billing_id, company_id, 'pro', 39.90, 'paid', billing_id::text);
    end if;

    if scenario.classification <> 'unclassified' then
      insert into xrmovi.account_commercial_labels (account_id, classification, reason, classified_by)
        values (billing_id, scenario.classification, 'Cenário sintético', owner_id);
    end if;

    if scenario.waiver then
      insert into xrmovi.manual_access_grants(account_id, valid_until, reason, granted_by)
        values (billing_id, now() + interval '1 day', 'Cenário sintético', owner_id);
    end if;

    if scenario.blocked then
      insert into xrmovi.client_access(account_id, blocked, reason, changed_by)
        values (billing_id, true, 'Cenário sintético', owner_id);
    end if;

    select * into strict effective from xrmovi.billing_account_commercial_access(billing_id);
    if effective.access_state is distinct from scenario.access_state
      or effective.billing_status is distinct from scenario.billing_status
      or effective.billing_plan_code is distinct from 'pro'
      or effective.classification is distinct from scenario.classification then
      raise exception 'Unexpected result for case %, got %', scenario, effective;
    end if;

    if scenario.access_state = 'blocked' then
      if effective.tier_code is not null or effective.active_vehicle_limit is not null then
        raise exception 'Blocked account has commercial access';
      end if;
    elsif scenario.access_state = 'free' then
      if effective.tier_code is distinct from 'free' or effective.company_limit is distinct from 1
        or effective.active_vehicle_limit is distinct from 3 or effective.active_driver_limit is distinct from 3
        or effective.employee_limit is distinct from 0 or effective.owner_limit is distinct from 1
        or effective.contract_limit is distinct from 0 then
        raise exception 'Free rights are inconsistent: %', effective;
      end if;
    elsif effective.tier_code is distinct from 'pro' or effective.seat_limit is distinct from 3
      or effective.active_vehicle_limit is distinct from (case when scenario.access_state = 'trial' then 5 else 15 end)
      or effective.access_ends_at is null then
      raise exception 'Pro rights are inconsistent: %', effective;
    end if;

    legacy_pro := xrmovi.company_is_paid(company_id);
    if legacy_pro is distinct from (scenario.access_state in ('trial', 'paid', 'exempt')) then
      raise exception 'Legacy paid-only predicate changed for %', scenario;
    end if;
  end loop;

  if exists (select from xrmovi.billing_account_commercial_access(gen_random_uuid()))
    or exists (select from xrmovi.billing_account_commercial_access(null))
    or xrmovi.company_is_paid(gen_random_uuid()) then
    raise exception 'Unknown account or company must have no access';
  end if;

  foreach api_role in array array['anon', 'authenticated', 'service_role'] loop
    if has_function_privilege(api_role, 'xrmovi.billing_account_commercial_access(uuid)', 'EXECUTE') then
      raise exception 'Unexpected execution access for %', api_role;
    end if;
  end loop;
end;
$test$;

rollback;
