-- Load the audited commercial baseline in a disposable database before running.
begin;

do $test$
declare
  titular uuid := gen_random_uuid();
  account_id uuid;
  company_id uuid;
  oldest_intent uuid;
  next_intent uuid;
  paid_intent uuid;
  open_reversal_intent uuid;
  old_expiry timestamptz := now() - interval '1 day';
  old_creation timestamptz := now() - interval '2 days';
  due timestamptz;
  result jsonb;
  resolved_status text;
begin
  insert into auth.users (id, email) values (titular, 'pix-recovery@example.invalid');
  insert into xrmovi.billing_accounts (owner_id, plan_code, status)
    values (titular, 'start', 'pending') returning id into account_id;
  insert into xrmovi.companies (name) values ('Empresa teste recuperação Pix') returning id into company_id;
  insert into xrmovi.account_companies (account_id, company_id) values (account_id, company_id);
  insert into xrmovi.subscriptions (company_id, plan_code, status) values (company_id, 'start', 'pending');
  insert into xrmovi.pix_payment_intents (account_id, company_id, plan_code, amount_brl, status, created_at, expires_at)
    values (account_id, company_id, 'start', 19.90, 'created', old_creation, old_expiry)
    returning id into oldest_intent;
  insert into xrmovi.pix_payment_intents (account_id, company_id, plan_code, amount_brl, status, created_at)
    values (account_id, company_id, 'start', 19.90, 'created', now() - interval '2 hours')
    returning id into next_intent;
  insert into xrmovi.pix_payment_intents (account_id, company_id, plan_code, amount_brl, status, created_at)
    values (account_id, company_id, 'start', 19.90, 'failed', now() - interval '1 hour');

  perform set_config('request.jwt.claim.sub', titular::text, true);
  result := public.xrmovi_pix_prepare(company_id);
  if (result ->> 'id')::uuid is distinct from oldest_intent
    or (result ->> 'reused')::boolean is distinct from true
    or (result ->> 'expires_at')::timestamptz is distinct from old_expiry
    or result ->> 'payment_id' is not null then
    raise exception 'Preparation replaced or skipped the oldest unresolved Pix: %', result;
  end if;
  result := public.xrmovi_pix_lookup(company_id);
  if (result ->> 'id')::uuid is distinct from oldest_intent
    or (result ->> 'created_at')::timestamptz is distinct from old_creation
    or (result ->> 'expires_at')::timestamptz is distinct from old_expiry then
    raise exception 'Lookup hid the oldest unresolved Pix or omitted timestamps: %', result;
  end if;

  if has_function_privilege('anon', 'public.xrmovi_pix_record_unpaid(uuid,text,numeric,text,text)', 'EXECUTE')
    or has_function_privilege('authenticated', 'public.xrmovi_pix_record_unpaid(uuid,text,numeric,text,text)', 'EXECUTE')
    or not has_function_privilege('service_role', 'public.xrmovi_pix_record_unpaid(uuid,text,numeric,text,text)', 'EXECUTE')
    or has_function_privilege('anon', 'public.xrmovi_pix_recover_reference(uuid,text,numeric)', 'EXECUTE')
    or has_function_privilege('authenticated', 'public.xrmovi_pix_recover_reference(uuid,text,numeric)', 'EXECUTE')
    or not has_function_privilege('service_role', 'public.xrmovi_pix_recover_reference(uuid,text,numeric)', 'EXECUTE')
    or has_function_privilege('anon', 'public.xrmovi_pix_intent_for_provider_reference(uuid)', 'EXECUTE')
    or has_function_privilege('authenticated', 'public.xrmovi_pix_intent_for_provider_reference(uuid)', 'EXECUTE')
    or not has_function_privilege('service_role', 'public.xrmovi_pix_intent_for_provider_reference(uuid)', 'EXECUTE') then
    raise exception 'Unexpected Pix recovery privileges';
  end if;
  perform set_config('request.jwt.claims', '{"role":"authenticated"}', true);
  begin
    perform public.xrmovi_pix_recover_reference(oldest_intent, '111111001', 19.90);
    raise exception 'Recovery accepted a non-service caller';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.xrmovi_pix_record_unpaid(oldest_intent, '111111001', 19.90, 'cancelled', 'expired');
    raise exception 'Terminal status accepted a non-service caller';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.xrmovi_pix_intent_for_provider_reference(oldest_intent);
    raise exception 'Provider-reference lookup accepted a non-service caller';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  if public.xrmovi_pix_intent_for_provider_reference(gen_random_uuid()) is not null
    or public.xrmovi_pix_intent_for_provider_reference(oldest_intent) is distinct from
      jsonb_build_object('id', oldest_intent, 'amount', 19.90, 'payment_id', null) then
    raise exception 'Provider-reference lookup must expose only exact intent ID, price and payment reference';
  end if;
  begin
    perform public.xrmovi_pix_recover_reference(oldest_intent, '111111001', 29.90);
    raise exception 'Recovery accepted a divergent amount';
  exception when check_violation then null;
  end;
  if public.xrmovi_pix_recover_reference(oldest_intent, '111111001', 19.90) is distinct from true then
    raise exception 'Failed to recover the remote Pix identity';
  end if;
  if public.xrmovi_pix_recover_reference(oldest_intent, '111111001', 19.90) is distinct from true then
    raise exception 'The exact same reference was not idempotent';
  end if;
  if not exists (select from xrmovi.pix_payment_intents p where p.id = oldest_intent
      and p.status = 'pending' and p.provider_payment_id = '111111001' and p.expires_at = old_expiry) then
    raise exception 'Reference recovery failed or changed the original expiry';
  end if;
  begin
    perform public.xrmovi_pix_recover_reference(next_intent, '111111001', 19.90);
    raise exception 'Recovery attached another intent''s payment ID';
  exception when unique_violation then null;
  end;
  begin
    perform public.xrmovi_pix_recover_reference(oldest_intent, '111111099', 19.90);
    raise exception 'Recovery replaced an existing provider reference';
  exception when check_violation then null;
  end;
  begin
    perform public.xrmovi_pix_record_unpaid(oldest_intent, '111111001', 19.90, 'pending', 'expired');
    raise exception 'A local-looking expiration resolved an open provider payment';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.xrmovi_pix_record_unpaid(oldest_intent, '111111002', 19.90, 'cancelled', 'expired');
    raise exception 'Terminal status accepted a divergent provider reference';
  exception when check_violation then null;
  end;
  begin
    perform public.xrmovi_pix_record_unpaid(oldest_intent, '111111001', 29.90, 'cancelled', 'expired');
    raise exception 'Terminal status accepted a divergent amount';
  exception when check_violation then null;
  end;
  resolved_status := public.xrmovi_pix_record_unpaid(oldest_intent, '111111001', 19.90, 'cancelled', 'expired');
  if resolved_status is distinct from 'expired'
    or public.xrmovi_pix_record_unpaid(oldest_intent, '111111001', 19.90, 'rejected', 'bank_error') is distinct from 'expired'
    or (public.xrmovi_pix_lookup(company_id) ->> 'id')::uuid is distinct from next_intent then
    raise exception 'An expired remote payment was not terminal and idempotent';
  end if;
  resolved_status := public.xrmovi_pix_record_unpaid(next_intent, '111111002', 19.90, 'rejected', 'bank_error');
  if resolved_status is distinct from 'failed'
    or not exists (select from xrmovi.pix_payment_intents p
      where p.id = next_intent and p.status = 'failed' and p.provider_payment_id = '111111002') then
    raise exception 'A verified rejection did not close the previously unlinked intent';
  end if;

  result := public.xrmovi_pix_prepare(company_id);
  paid_intent := (result ->> 'id')::uuid;
  if paid_intent is null or (result ->> 'reused')::boolean is distinct from false then
    raise exception 'A new Pix could not be created after every open intent was resolved';
  end if;
  perform public.xrmovi_pix_recover_reference(paid_intent, '111111003', 19.90);
  due := (public.xrmovi_pix_settle(paid_intent, '111111003', 19.90, now()) ->> 'paid_through')::timestamptz;
  if due is null or public.xrmovi_pix_record_unpaid(paid_intent, '111111003', 19.90, 'cancelled', 'expired') is distinct from 'paid'
    or (select a.paid_through from xrmovi.billing_accounts a where a.id = account_id) is distinct from due then
    raise exception 'A confirmed Pix was revoked by a delayed unpaid report';
  end if;
  insert into xrmovi.pix_payment_intents
    (account_id, company_id, plan_code, amount_brl, status, provider_payment_id)
    values (account_id, company_id, 'start', 19.90, 'pending', '111111004')
    returning id into open_reversal_intent;
  if public.xrmovi_pix_revoke(open_reversal_intent, '111111004', 'charged_back') is distinct from true then
    raise exception 'A verified reversal did not resolve the still-open Pix';
  end if;
  if not exists (select from xrmovi.pix_payment_intents p where p.id = open_reversal_intent and p.status = 'charged_back')
    or (select a.paid_through from xrmovi.billing_accounts a where a.id = account_id) is distinct from due then
    raise exception 'A reversal of an open Pix changed a prior paid entitlement';
  end if;
  if public.xrmovi_pix_revoke(paid_intent, '111111003', 'refunded') is distinct from true then
    raise exception 'Could not record the refund of the settled Pix';
  end if;
  if public.xrmovi_pix_record_unpaid(paid_intent, '111111003', 19.90, 'rejected', 'bank_error') is distinct from 'refunded'
    or public.xrmovi_pix_recover_reference(paid_intent, '111111003', 19.90) is distinct from true
    or public.xrmovi_pix_intent_for_provider_reference(paid_intent) is distinct from
      jsonb_build_object('id', paid_intent, 'amount', 19.90, 'payment_id', '111111003')
    or not exists (select from xrmovi.pix_payment_intents p where p.id = paid_intent and p.status = 'refunded')
    or (select a.status from xrmovi.billing_accounts a where a.id = account_id) is distinct from 'past_due' then
    raise exception 'A verified refund or idempotent terminal reference was not preserved';
  end if;
end;
$test$;

rollback;
