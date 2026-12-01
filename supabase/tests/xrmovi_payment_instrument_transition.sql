begin;

do $test$
declare
  owner_id uuid := gen_random_uuid();
  company_id uuid;
  billing_id uuid;
  legacy_intent uuid;
  pix_intent uuid;
  replacement_intent uuid;
  result jsonb;
  previous_due timestamptz;
  current_due timestamptz;
  reversed boolean;
begin
  insert into auth.users(id, email, email_confirmed_at)
    values (owner_id, 'instrument-switch@example.invalid', now());
  perform set_config('request.jwt.claim.sub', owner_id::text, true);
  result := public.xrmovi_freemium_register('Empresa substituição');
  company_id := (result ->> 'company_id')::uuid;
  billing_id := (result ->> 'account_id')::uuid;

  result := public.xrmovi_checkout_prepare(company_id, 'freemium_pro_5');
  legacy_intent := (result ->> 'intent_id')::uuid;
  update xrmovi.billing_checkout_intents
    set provider_subscription_id = 'synthetic-old-card', status = 'pending', created_at = now() - interval '2 days'
    where id = legacy_intent;

  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  result := public.xrmovi_checkout_settle(legacy_intent, 'synthetic-old-card', 'switch-invoice-1', 'switch-card-1', 29.90, now() - interval '1 day');
  previous_due := (result ->> 'paid_through')::timestamptz;
  perform set_config('request.jwt.claims', '{}', true);

  perform public.xrmovi_freemium_checkout_offer(company_id, 6);
  result := public.xrmovi_freemium_clear_checkout_offer(company_id);
  if result ->> 'billing_plan' is distinct from 'freemium_pro_5'
    or (result ->> 'cleared')::boolean is distinct from true then
    raise exception 'Owner could not keep the existing paid plan while discarding an offer';
  end if;
  perform public.xrmovi_freemium_checkout_offer(company_id, 6);
  begin
    perform public.xrmovi_checkout_prepare(company_id, 'freemium_pro_6');
    raise exception 'Existing card was replaced without a verified closure';
  exception when check_violation then null;
  end;
  begin
    perform public.xrmovi_pix_prepare(company_id);
    raise exception 'Pix started while the current recurring card remained authorized';
  exception when check_violation then null;
  end;

  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  result := public.xrmovi_billing_cancel_record(owner_id, billing_id, 'synthetic-old-card', 'customer', 'Cancelamento de teste');
  if result ->> 'status' is distinct from 'canceled' or (result ->> 'paid_through')::timestamptz is distinct from previous_due then
    raise exception 'Canceling removed paid access';
  end if;
  update xrmovi.billing_cancellations c set canceled_at = now() - interval '1 hour' where c.account_id = billing_id;
  perform set_config('request.jwt.claims', '{}', true);

  result := public.xrmovi_pix_prepare(company_id);
  pix_intent := (result ->> 'id')::uuid;
  if pix_intent is null or (result ->> 'amount')::numeric is distinct from 33.90
    or not exists (select from xrmovi.billing_accounts a where a.id = billing_id
      and a.provider_subscription_id = 'synthetic-old-card' and a.paid_through = previous_due) then
    raise exception 'Pix reservation after verified cancellation changed the old obligation';
  end if;
  begin
    perform public.xrmovi_freemium_clear_checkout_offer(company_id);
    raise exception 'An open checkout lost its offer';
  exception when check_violation then null;
  end;
  update xrmovi.pix_payment_intents set created_at = now() - interval '2 minutes',
    provider_payment_id = '612202601', status = 'pending' where id = pix_intent;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  result := public.xrmovi_pix_settle(pix_intent, '612202601', 33.90, now() - interval '1 minute');
  current_due := (result ->> 'paid_through')::timestamptz;
  if result ->> 'status' is distinct from 'paid' or current_due is distinct from (previous_due + interval '1 month')
    or not exists (select from xrmovi.billing_accounts a where a.id = billing_id
      and a.provider_subscription_id = 'pix:612202601' and a.plan_code = 'freemium_pro_6') then
    raise exception 'Confirmed Pix failed to preserve the paid period and promote the chosen obligation';
  end if;

  result := public.xrmovi_checkout_settle(legacy_intent, 'synthetic-old-card', 'switch-invoice-1', 'switch-card-1', 29.90, now());
  if result ->> 'status' is distinct from 'duplicate' then
    raise exception 'A replay of the former card did not remain idempotent';
  end if;
  begin
    perform public.xrmovi_checkout_settle(legacy_intent, 'synthetic-old-card', 'switch-late-invoice', 'switch-late-pay', 29.90, now());
    raise exception 'An unrelated late card settlement overwrote the current Pix';
  exception when check_violation then null;
  end;

  previous_due := current_due;
  perform set_config('request.jwt.claims', '{}', true);
  perform public.xrmovi_freemium_checkout_offer(company_id, 7);
  result := public.xrmovi_checkout_prepare(company_id, 'freemium_pro_7');
  replacement_intent := (result ->> 'intent_id')::uuid;
  if replacement_intent is null or (result ->> 'amount_brl')::numeric is distinct from 37.90
    or not exists (select from xrmovi.billing_accounts a where a.id = billing_id
      and a.provider_subscription_id = 'pix:612202601' and a.paid_through = previous_due) then
    raise exception 'Card renewal or upgrade repriced an existing Pix before verification';
  end if;
  update xrmovi.billing_checkout_intents set provider_subscription_id = 'synthetic-new-card', status = 'pending'
    where id = replacement_intent;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  result := public.xrmovi_checkout_settle(replacement_intent, 'synthetic-new-card', 'switch-invoice-2', 'switch-card-2', 37.90, now());
  current_due := (result ->> 'paid_through')::timestamptz;
  if result ->> 'status' is distinct from 'paid' or current_due is distinct from (previous_due + interval '1 month')
    or not exists (select from xrmovi.billing_accounts a where a.id = billing_id
      and a.provider_subscription_id = 'synthetic-new-card' and a.plan_code = 'freemium_pro_7') then
    raise exception 'Confirmed card failed to preserve the paid period and promote the new offer';
  end if;
  reversed := public.xrmovi_pix_revoke(pix_intent, '612202601', 'refunded');
  if not reversed
    or not exists (select from xrmovi.billing_accounts a where a.id = billing_id
        and a.provider_subscription_id = 'synthetic-new-card' and a.paid_through = current_due) then
    raise exception 'Reversal of the former Pix modified the newer account entitlement';
  end if;
end;
$test$;

rollback;
