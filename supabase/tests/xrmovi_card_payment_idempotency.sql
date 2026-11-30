-- Load the audited commercial baseline in a disposable database before running.
begin;

do $test$
declare
  first_owner uuid := gen_random_uuid();
  other_owner uuid := gen_random_uuid();
  first_company uuid;
  other_company uuid;
  first_account uuid;
  other_account uuid;
  first_intent uuid;
  other_intent uuid;
  first_reference text := 'test-preapproval-first';
  other_reference text := 'test-preapproval-other';
  first_payment text := 'test-payment-1';
  first_event text := 'test-invoice-1';
  first_due timestamptz;
  result jsonb;
begin
  insert into auth.users (id, email) values
    (first_owner, 'first-card@example.invalid'), (other_owner, 'other-card@example.invalid');
  insert into xrmovi.billing_accounts (owner_id, plan_code, status)
    values (first_owner, 'start', 'pending') returning id into first_account;
  insert into xrmovi.billing_accounts (owner_id, plan_code, status)
    values (other_owner, 'start', 'pending') returning id into other_account;
  insert into xrmovi.companies (name) values ('Empresa teste cartão um') returning id into first_company;
  insert into xrmovi.companies (name) values ('Empresa teste cartão dois') returning id into other_company;
  insert into xrmovi.account_companies (account_id, company_id) values
    (first_account, first_company), (other_account, other_company);
  insert into xrmovi.subscriptions (company_id, plan_code, status) values
    (first_company, 'start', 'pending'), (other_company, 'start', 'pending');
  insert into xrmovi.billing_checkout_intents
    (account_id, plan_code, requested_by, amount_brl, status, provider_subscription_id)
    values (first_account, 'start', first_owner, 19.90, 'pending', first_reference)
    returning id into first_intent;
  insert into xrmovi.billing_checkout_intents
    (account_id, plan_code, requested_by, amount_brl, status, provider_subscription_id)
    values (other_account, 'start', other_owner, 19.90, 'pending', other_reference)
    returning id into other_intent;

  if has_function_privilege('anon', 'public.xrmovi_checkout_settle(uuid,text,text,text,numeric,timestamptz)', 'EXECUTE')
    or has_function_privilege('authenticated', 'public.xrmovi_checkout_settle(uuid,text,text,text,numeric,timestamptz)', 'EXECUTE')
    or not has_function_privilege('service_role', 'public.xrmovi_checkout_settle(uuid,text,text,text,numeric,timestamptz)', 'EXECUTE') then
    raise exception 'Unexpected card settlement grants';
  end if;
  perform set_config('request.jwt.claims', '{"role":"authenticated"}', true);
  begin
    perform public.xrmovi_checkout_settle(first_intent, first_reference, first_event, first_payment, 19.90, now());
    raise exception 'Settlement accepted a caller outside service_role';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);

  result := public.xrmovi_checkout_settle(first_intent, first_reference, first_event, first_payment, 19.90, now());
  first_due := (result ->> 'paid_through')::timestamptz;
  if result is distinct from jsonb_build_object(
    'status', 'paid', 'account_id', first_account, 'plan', 'start', 'paid_through', now() + interval '1 month'
  ) or first_due is null then
    raise exception 'Initial settlement did not preserve the legacy return: %', result;
  end if;

  if public.xrmovi_checkout_settle(first_intent, first_reference, first_event, first_payment, 19.90, now())
    is distinct from jsonb_build_object('status', 'duplicate', 'account_id', first_account) then
    raise exception 'Replayed invoice was not idempotent';
  end if;
  if public.xrmovi_checkout_settle(first_intent, first_reference, 'test-invoice-alias', first_payment, 19.90, now())
    is distinct from jsonb_build_object('status', 'duplicate', 'account_id', first_account) then
    raise exception 'The confirmed payment was settled again under a different event';
  end if;

  begin
    perform public.xrmovi_checkout_settle(other_intent, other_reference, 'test-invoice-other', first_payment, 19.90, now());
    raise exception 'Payment accepted for a different account and checkout';
  exception when check_violation then null;
  end;
  begin
    perform public.xrmovi_checkout_settle(first_intent, first_reference, first_event, 'test-payment-other', 19.90, now());
    raise exception 'An invoice was accepted with a different payment';
  exception when check_violation then null;
  end;
  begin
    perform public.xrmovi_checkout_settle(other_intent, first_reference, 'test-invoice-other', 'test-payment-other', 19.90, now());
    raise exception 'Provider subscription mismatch allowed';
  exception when check_violation then null;
  end;
  begin
    perform public.xrmovi_checkout_settle(other_intent, other_reference, 'test-invoice-other', 'test-payment-other', 29.90, now());
    raise exception 'Amount mismatch allowed';
  exception when check_violation then null;
  end;

  if (select count(*) from xrmovi.billing_ledger where account_id in (first_account, other_account)) <> 1
    or (select paid_through from xrmovi.billing_accounts where id = first_account) is distinct from first_due
    or (select paid_through from xrmovi.subscriptions where company_id = first_company) is distinct from first_due
    or (select status from xrmovi.billing_accounts where id = other_account) is distinct from 'pending'
    or exists (select from xrmovi.subscriptions where company_id = other_company and paid_through is not null) then
    raise exception 'A duplicate or conflict incorrectly granted time or changed the other account';
  end if;

  insert into xrmovi.billing_ledger (account_id, checkout_id, provider, event_id, amount_brl)
    values (first_account, first_intent, 'mercadopago', 'test-invoice-old-no-payment-id', 19.90);
  if public.xrmovi_checkout_settle(first_intent, first_reference, 'test-invoice-old-no-payment-id', 'test-payment-old', 19.90, now())
    is distinct from jsonb_build_object('status', 'duplicate', 'account_id', first_account)
    or exists (select from xrmovi.billing_ledger
               where event_id = 'test-invoice-old-no-payment-id' and provider_payment_id is not null) then
    raise exception 'Legacy event without payment identity was modified or settled again';
  end if;

  result := public.xrmovi_checkout_settle(first_intent, first_reference, 'test-invoice-new', 'test-payment-new', 19.90, now());
  if result ->> 'status' is distinct from 'paid'
    or (result ->> 'paid_through')::timestamptz is distinct from first_due + interval '1 month'
    or (select count(*) from xrmovi.billing_ledger where account_id in (first_account, other_account)) <> 3 then
    raise exception 'A legitimate renewal was not settled independently';
  end if;
end;
$test$;

rollback;
