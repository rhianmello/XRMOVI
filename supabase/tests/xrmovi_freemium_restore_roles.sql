begin;

do $test$
declare
  holder uuid := gen_random_uuid();
  eligible uuid := gen_random_uuid();
  blocked uuid := gen_random_uuid();
  company uuid;
  account uuid;
  checkout uuid;
  available_plan text;
  started jsonb;
begin
  insert into auth.users(id,email,email_confirmed_at) values
    (holder,'holder@example.invalid',now()),(eligible,'eligible@example.invalid',now()),(blocked,'blocked@example.invalid',now());
  perform set_config('request.jwt.claim.sub',holder::text,true);
  started := public.xrmovi_freemium_register('Empresa Free sintética');
  company := (started->>'company_id')::uuid;
  account := (started->>'account_id')::uuid;
  begin
    perform public.xrmovi_account_add_company(company,'Segunda empresa Free');
    raise exception 'A segunda empresa Free foi criada';
  exception when insufficient_privilege or check_violation then null;
  end;
  if exists(select from xrmovi.companies where name='Segunda empresa Free') then
    raise exception 'O cadastro negado deixou registros';
  end if;

  perform public.xrmovi_start_trial(company);
  insert into xrmovi.memberships(company_id,user_id,role)
    values (company,eligible,'collaborator'),(company,blocked,'collaborator');
  insert into xrmovi.staff_members(company_id,user_id,full_name,status)
    values (company,eligible,'Funcionário elegível','active'),(company,blocked,'Funcionário bloqueado','blocked');
  perform public.xrmovi_staff_set_access(company,eligible,'collaborator','[{"module":"vehicles","operation":"view"}]');
  if exists(select from xrmovi.billing_accounts where owner_id in (eligible,blocked))
    or exists(select from xrmovi.billing_checkout_intents where requested_by in (eligible,blocked)) then
    raise exception 'O vínculo criou cobrança ou assinatura individual';
  end if;
  if has_table_privilege('authenticated','xrmovi.billing_accounts','update')
    or has_table_privilege('authenticated','xrmovi.subscriptions','update') then
    raise exception 'O papel autenticado pode alterar o plano diretamente';
  end if;
  update xrmovi.billing_accounts set trial_end=now()-interval '1 day' where id=account;
  perform set_config('request.jwt.claim.sub',eligible::text,true);
  if public.xrmovi_access_status(company)->>'access_state' is distinct from 'suspended'
    or xrmovi.staff_actor_has_permission(company,eligible,'vehicles','view') then
    raise exception 'A permissão sobreviveu ao retorno para Free';
  end if;

  select a.plan_code into available_plan from xrmovi.billing_accounts a where a.id=account;
  insert into xrmovi.billing_checkout_intents(account_id,plan_code,requested_by,amount_brl,status)
    values (account,available_plan,holder,29.90,'paid') returning id into checkout;
  insert into xrmovi.billing_ledger(account_id,checkout_id,provider,event_id,provider_payment_id,amount_brl)
    values (account,checkout,'mercadopago','fixture-upgrade-event','fixture-upgrade-payment',29.90);
  update xrmovi.billing_accounts set status='active',provider='mercadopago',paid_through=now()+interval '30 days',
    provider_subscription_id='fixture-provider-reference' where id=account;

  if public.xrmovi_access_status(company)->>'access_state' is distinct from 'paid'
    or not xrmovi.staff_actor_has_permission(company,eligible,'vehicles','view')
    or xrmovi.staff_actor_has_permission(company,eligible,'vehicles','edit') then
    raise exception 'O acesso pago não restaurou somente os direitos autorizados';
  end if;
  perform set_config('request.jwt.claim.sub',blocked::text,true);
  if public.xrmovi_access_status(company)->>'access_state' is distinct from 'blocked'
    or xrmovi.staff_actor_has_permission(company,blocked,'vehicles','view') then
    raise exception 'O upgrade restaurou um vínculo administrativamente bloqueado';
  end if;
end;
$test$;

rollback;
