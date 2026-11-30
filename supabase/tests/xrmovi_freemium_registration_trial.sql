begin;

do $test$
declare
  owner_id uuid := gen_random_uuid();
  another_user uuid := gen_random_uuid();
  recovered_owner uuid := gen_random_uuid();
  paid_owner uuid := gen_random_uuid();
  registration jsonb;
  trial jsonb;
  billing_id uuid;
  target_company uuid;
  empty_account_id uuid;
  existing_paid_account_id uuid;
  trial_started timestamptz;
  trial_ends timestamptz;
begin
  if not has_function_privilege('authenticated', 'public.xrmovi_freemium_register(text)', 'EXECUTE')
    or has_function_privilege('anon', 'public.xrmovi_freemium_register(text)', 'EXECUTE') then
    raise exception 'Unexpected registration grants';
  end if;

  insert into auth.users (id, email, email_confirmed_at) values
    (owner_id, 'owner-free@example.invalid', now()),
    (another_user, 'different-owner@example.invalid', now()),
    (recovered_owner, 'owner-recovery@example.invalid', now()),
    (paid_owner, 'owner-paid@example.invalid', now());

  begin
    perform public.xrmovi_freemium_register('Empresa sintética');
    raise exception 'Registration requires an authenticated owner';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub', owner_id::text, true);
  begin
    perform public.xrmovi_freemium_register('  ');
    raise exception 'Invalid company name accepted';
  exception when invalid_parameter_value then null;
  end;

  perform set_config('request.jwt.claims', '{"is_anonymous":true}', true);
  begin
    perform public.xrmovi_freemium_register('Empresa sintética');
    raise exception 'Anonymous sessions cannot register a company';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claims', '{}', true);

  registration := public.xrmovi_freemium_register('Empresa sintética');
  billing_id := (registration ->> 'account_id')::uuid;
  target_company := (registration ->> 'company_id')::uuid;
  if billing_id is null or target_company is null or registration ->> 'status' is distinct from 'free'
    or not exists (select from xrmovi.billing_account_commercial_access(billing_id) where tier_code = 'free')
    or not exists (select from xrmovi.companies c where c.id = target_company and c.name = 'Empresa sintética')
    or not exists (select from xrmovi.memberships m where m.company_id = target_company and m.user_id = owner_id and m.role = 'owner')
    or exists (select from xrmovi.billing_checkout_intents ci where ci.account_id = billing_id)
    or exists (select from xrmovi.pix_payment_intents pi where pi.account_id = billing_id)
    or exists (select from xrmovi.contracts c where c.company_id = target_company) then
    raise exception 'Registration must create a Free company without a paid operation: %', registration;
  end if;

  if (public.xrmovi_freemium_register('Reenvio de cadastro') ->> 'account_id')::uuid is distinct from billing_id
    or (select count(*) from xrmovi.account_companies ac where ac.account_id = billing_id) <> 1
    or exists (select from xrmovi.companies where name = 'Reenvio de cadastro') then
    raise exception 'Retry created or changed a company';
  end if;

  if exists (select from jsonb_array_elements(public.xrmovi_list_plans()) p where p ->> 'code' like 'freemium_pro_%')
    or not exists (select from jsonb_array_elements(public.xrmovi_list_plans()) p where p ->> 'code' = 'start') then
    raise exception 'Legacy plan listing changed after materializing the new quote';
  end if;

  -- Starting a test does not depend on a selected plan in a form or payment details.
  perform set_config('request.jwt.claim.sub', another_user::text, true);
  begin
    perform public.xrmovi_start_trial(target_company);
    raise exception 'Only the current company owner can start a trial';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', owner_id::text, true);
  trial := public.xrmovi_start_trial(target_company);
  trial_started := (trial ->> 'trial_started_at')::timestamptz;
  trial_ends := (trial ->> 'trial_expires_at')::timestamptz;
  if trial ->> 'status' is distinct from 'trial' or trial_ends - trial_started is distinct from interval '168 hours'
    or not exists (select from xrmovi.billing_account_commercial_access(billing_id) where access_state = 'trial')
    or not exists (select from xrmovi.subscriptions s where s.company_id = target_company and s.status = 'trial') then
    raise exception 'Invalid trial: %', trial;
  end if;

  begin
    perform public.xrmovi_start_trial(target_company);
    raise exception 'Trial used twice';
  exception when check_violation then null;
  end;

  update xrmovi.billing_accounts set trial_end = now() where id = billing_id;
  if not exists (select from xrmovi.billing_account_commercial_access(billing_id) where access_state = 'free')
    or not exists (select from xrmovi.companies c where c.id = target_company)
    or not exists (select from xrmovi.billing_accounts a where a.id = billing_id and a.trial_used_at = trial_started) then
    raise exception 'Trial expiration must preserve company and trial history';
  end if;

  perform set_config('request.jwt.claim.sub', recovered_owner::text, true);
  insert into xrmovi.billing_accounts (owner_id, plan_code, status)
    values (recovered_owner, 'start', 'pending') returning id into empty_account_id;
  registration := public.xrmovi_freemium_register('Empresa recuperada');
  if (registration ->> 'account_id')::uuid is distinct from empty_account_id
    or (registration ->> 'recovered')::boolean is distinct from true then
    raise exception 'Recoverable pending account was replaced';
  end if;

  perform set_config('request.jwt.claim.sub', paid_owner::text, true);
  insert into xrmovi.billing_accounts (owner_id, plan_code, status, paid_through, provider, provider_subscription_id)
    values (paid_owner, 'start', 'active', now() + interval '2 days', 'mercadopago', 'synthetic-paid')
    returning id into existing_paid_account_id;
  begin
    perform public.xrmovi_freemium_register('Empresa indevida');
    raise exception 'Registration attempted to replace an existing contract';
  exception when check_violation then null;
  end;
  if not exists (select from xrmovi.billing_accounts a where a.id = existing_paid_account_id
    and a.plan_code = 'start' and a.provider_subscription_id = 'synthetic-paid') then
    raise exception 'Existing billing account was mutated by registration';
  end if;
end;
$test$;

rollback;
