begin;

do $test$
declare
  owner_id uuid := gen_random_uuid();
  staff_id uuid := gen_random_uuid();
  account_id uuid;
  company_id uuid;
  checkout_id uuid;
  plan_code text;
  page jsonb;
begin
  if has_function_privilege('anon','public.xrmovi_subscription_history(uuid,integer)','execute') then
    raise exception 'Anonymous role has access';
  end if;
  insert into auth.users (id,email,email_confirmed_at) values
    (owner_id,'subscription-owner@example.invalid',now()),(staff_id,'subscription-staff@example.invalid',now());
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  page := public.xrmovi_freemium_register('Empresa sintética');
  account_id := (page->>'account_id')::uuid;
  company_id := (page->>'company_id')::uuid;
  select a.plan_code into plan_code from xrmovi.billing_accounts a where a.id = account_id;
  if jsonb_array_length(public.xrmovi_subscription_history(company_id)->'events') <> 0 then
    raise exception 'New Free account has a payment';
  end if;
  perform public.xrmovi_start_trial(company_id);

  insert into xrmovi.billing_checkout_intents (account_id,plan_code,requested_by,amount_brl)
    values (account_id,plan_code,owner_id,29.90) returning id into checkout_id;
  insert into xrmovi.billing_ledger
    (account_id,checkout_id,provider,event_id,provider_payment_id,amount_brl,confirmed_at)
    select account_id,checkout_id,'mercadopago','private-event-'||n,'private-payment-'||n,29.90,now()-interval '1 day'
    from generate_series(1,20) n;
  insert into xrmovi.pix_payment_intents
    (account_id,company_id,plan_code,amount_brl,status,provider_payment_id,paid_at)
    values (account_id,company_id,plan_code,29.90,'paid','private-pix',clock_timestamp()),
      (account_id,company_id,plan_code,29.90,'paid','private-payment-1',now()),
      (account_id,company_id,plan_code,29.90,'pending','private-pending',null);

  page := public.xrmovi_subscription_history(company_id);
  if jsonb_array_length(page->'events') <> 20 or page->>'has_more' <> 'true'
    or page #>> '{events,0,kind}' <> 'pix_confirmed' or page::text like '%private-%'
    or (page #>> '{events,0,amount_brl}')::numeric <> 29.90 then
    raise exception 'Incorrect first page: %',page;
  end if;
  page := public.xrmovi_subscription_history(company_id,20);
  if jsonb_array_length(page->'events') <> 2 or page->>'has_more' <> 'false' then
    raise exception 'Incorrect second page: %',page;
  end if;

  insert into xrmovi.memberships (company_id,user_id,role) values (company_id,staff_id,'manager');
  perform set_config('request.jwt.claim.sub',staff_id::text,true);
  begin
    perform public.xrmovi_subscription_history(company_id);
    raise exception 'Staff can read billing history';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  begin
    perform public.xrmovi_subscription_history(gen_random_uuid());
    raise exception 'Unknown company returned billing data';
  exception when insufficient_privilege then null;
  end;
end;
$test$;

rollback;
