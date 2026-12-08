-- A delayed replay may still belong to a past instrument. Never let it mutate
-- the current instrument or grant another paid period.
create or replace function xrmovi.card_payment_replay_matches(
  p_account uuid, p_intent uuid, p_invoice text, p_payment text, p_amount numeric
)
returns boolean
language sql
stable
security invoker
set search_path = ''
as $function$
  select bool_and(
    l.account_id = p_account and l.checkout_id = p_intent and l.amount_brl = p_amount
      and (l.provider_payment_id is null or l.provider_payment_id = p_payment)
  )
  from xrmovi.billing_ledger l
  where l.provider = 'mercadopago' and (l.event_id = p_invoice or l.provider_payment_id = p_payment);
$function$;

revoke all on function xrmovi.card_payment_replay_matches(uuid, uuid, text, text, numeric)
  from public, anon, authenticated, service_role;

create or replace function public.xrmovi_freemium_clear_checkout_offer(cid uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  billing_id uuid;
  billing_plan text;
  cleared boolean;
begin
  if actor is null or auth.jwt() ->> 'is_anonymous' = 'true' then
    raise exception 'Faça login para atualizar a cotação.' using errcode = '42501';
  end if;
  select a.id, a.plan_code into billing_id, billing_plan from xrmovi.billing_accounts a
    join xrmovi.account_companies ac on ac.account_id = a.id
    where ac.company_id = cid and a.owner_id = actor for update of a;
  if not found or exists (select 1 from xrmovi.billing_account_access_decision(billing_id) d
    where d.access_state = 'blocked') then
    raise exception 'Somente o titular autorizado pode atualizar a cotação.' using errcode = '42501';
  end if;
  if exists (select 1 from xrmovi.billing_checkout_intents i where i.account_id = billing_id
      and i.status in ('created', 'pending'))
    or exists (select 1 from xrmovi.pix_payment_intents i where i.account_id = billing_id
      and i.status in ('created', 'pending')) then
    raise exception 'Resolva a cobrança em andamento antes de alterar a cotação.' using errcode = '23514';
  end if;

  delete from xrmovi.freemium_checkout_offers o where o.account_id = billing_id;
  cleared := found;
  return jsonb_build_object('billing_plan', billing_plan, 'cleared', cleared);
end;
$function$;

revoke all on function public.xrmovi_freemium_clear_checkout_offer(uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_freemium_clear_checkout_offer(uuid) to authenticated;

-- Cash and recurring reservations use the same instrument rule under the account lock.
CREATE OR REPLACE FUNCTION public.xrmovi_checkout_prepare(cid uuid, chosen_plan text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 aid uuid; current_provider text; current_plan text; payable_plan text; amount numeric; intent_id uuid; payer_email text;
 capacity xrmovi.plans%rowtype; previous xrmovi.billing_checkout_intents%rowtype;
 ncompanies bigint; nvehicles bigint; ncontracts bigint; nusers bigint;
begin
 if auth.uid() is null then raise exception 'Autenticação necessária.' using errcode='42501';end if;
 select a.id,a.provider_subscription_id,a.plan_code into aid,current_provider,current_plan
 from xrmovi.billing_accounts a join xrmovi.account_companies ac on ac.account_id=a.id
 where ac.company_id=cid and a.owner_id=auth.uid() for update of a;
 if aid is null then raise exception 'Somente o titular pode contratar.' using errcode='42501';end if;
 if exists (select 1 from xrmovi.billing_account_access_decision(aid) a where a.access_state = 'blocked') then
   raise exception 'Acesso administrativo bloqueado.' using errcode = '42501';
 end if;
 payable_plan := xrmovi.checkout_offer_plan(aid, current_plan);
 if (current_plan ~ '^fleet_' or payable_plan ~ '^freemium_pro_' or chosen_plan ~ '^freemium_pro_')
   and chosen_plan is distinct from payable_plan then
  raise exception 'O valor selecionado difere da capacidade confirmada.' using errcode='23514';
 end if;
 if current_provider is not null and (chosen_plan !~ '^freemium_pro_'
   or not xrmovi.billing_provider_replacement_allowed(aid)) then
  raise exception 'Já existe assinatura recorrente vinculada. Verifique o pagamento em Minha assinatura antes de comprar novamente.' using errcode='23514';
 end if;
 -- Both reservations hold the same billing-account lock before looking for the other method.
 -- An elapsed local timestamp alone does not prove that a Pix was never paid.
 if exists (
   select 1 from xrmovi.pix_payment_intents pi
   where pi.account_id = aid and pi.status in ('created', 'pending')
 ) then
  raise exception 'Há um Pix pendente para esta conta. Verifique o Pix antes de iniciar uma cobrança por cartão.'
    using errcode = '23514';
 end if;
 select * into capacity from xrmovi.plans where code=chosen_plan and active and monthly_brl is not null;
 if not found then raise exception 'Plano indisponível para checkout.' using errcode='22023';end if;
 amount:=capacity.monthly_brl;
 select count(*) into ncompanies from xrmovi.account_companies where account_id=aid;
 select count(*) into nvehicles from xrmovi.vehicles v join xrmovi.account_companies ac on ac.company_id=v.company_id where ac.account_id=aid;
 select count(*) into ncontracts from xrmovi.contracts c join xrmovi.account_companies ac on ac.company_id=c.company_id where ac.account_id=aid;
 select count(distinct m.user_id) into nusers from xrmovi.memberships m join xrmovi.account_companies ac on ac.company_id=m.company_id where ac.account_id=aid;
 if (capacity.company_limit is not null and ncompanies>capacity.company_limit)
 or (capacity.vehicle_limit is not null and nvehicles>capacity.vehicle_limit)
 or (capacity.contract_limit is not null and ncontracts>capacity.contract_limit)
 or (capacity.seat_limit is not null and nusers>capacity.seat_limit) then
  raise exception 'O plano escolhido não comporta os cadastros atuais. Escolha um plano maior antes de pagar.' using errcode='23514';
 end if;
 select email into payer_email from auth.users where id=auth.uid();
 if coalesce(payer_email,'')='' then raise exception 'E-mail do titular indisponível.';end if;
 -- Never open a second intent while an earlier one may have created a real subscription.
 select * into previous from xrmovi.billing_checkout_intents
 where account_id=aid and status in ('created','pending')
 order by created_at desc limit 1;
 if found then
  if previous.plan_code<>chosen_plan or abs(previous.amount_brl-amount)>0.009 then
   raise exception 'Há uma tentativa de pagamento do plano % em andamento. Retome ou verifique essa cobrança antes de mudar de plano.',previous.plan_code using errcode='23514';
  end if;
  return jsonb_build_object(
   'intent_id',previous.id,'amount_brl',previous.amount_brl,'plan',previous.plan_code,
   'payer_email',payer_email,'existing',true,
   'provider_subscription_id',previous.provider_subscription_id,'intent_status',previous.status
  );
 end if;
 if xrmovi.legacy_checkout_issuance_closed() and chosen_plan !~ '^freemium_pro_[0-9]+$' then
  raise exception 'Atualize o XRMOVI para usar as ofertas de contratação atuais.'
   using errcode = '23514';
 end if;
 insert into xrmovi.billing_checkout_intents(account_id,plan_code,requested_by,amount_brl,created_at)
 values(aid,chosen_plan,auth.uid(),amount,clock_timestamp()) returning id into intent_id;
 return jsonb_build_object(
  'intent_id',intent_id,'amount_brl',amount,'plan',chosen_plan,'payer_email',payer_email,
  'existing',false,'provider_subscription_id',null,'intent_status','created'
 );
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_pix_prepare(p_company uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a xrmovi.billing_accounts%rowtype; p xrmovi.plans%rowtype; i xrmovi.pix_payment_intents%rowtype;
DECLARE nvehicles bigint; ncompanies bigint; ncontracts bigint; nseats bigint;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Faça login.' USING ERRCODE='42501'; END IF;
 SELECT ba.* INTO a FROM xrmovi.billing_accounts ba
 JOIN xrmovi.account_companies ac ON ac.account_id=ba.id
 WHERE ac.company_id=p_company AND ba.owner_id=auth.uid() FOR UPDATE OF ba;
 IF NOT FOUND THEN RAISE EXCEPTION 'Somente o titular pode pagar.' USING ERRCODE='42501'; END IF;
 if exists (select 1 from xrmovi.billing_account_access_decision(a.id) decision where decision.access_state = 'blocked') then
   raise exception 'Acesso administrativo bloqueado.' using errcode = '42501';
 end if;
 IF a.status='active' AND a.paid_through>now()
  AND xrmovi.checkout_offer_plan(a.id, a.plan_code) IS NOT DISTINCT FROM a.plan_code
  AND ((a.paid_through at time zone 'America/Sao_Paulo')::date - (now() at time zone 'America/Sao_Paulo')::date)>7 THEN
  RAISE EXCEPTION 'A renovação Pix antecipada fica disponível nos últimos 7 dias da assinatura.' USING ERRCODE='23514';
 END IF;
 IF a.provider_subscription_id IS NOT NULL AND a.provider IS DISTINCT FROM 'mercadopago_pix'
  AND (xrmovi.checkout_offer_plan(a.id, a.plan_code) !~ '^freemium_pro_'
    OR NOT xrmovi.billing_provider_replacement_allowed(a.id)) THEN
  RAISE EXCEPTION 'Há assinatura por cartão ativa. Não é possível emitir Pix.' USING ERRCODE='23514';
 END IF;
 IF EXISTS(SELECT 1 FROM xrmovi.billing_checkout_intents c WHERE c.account_id=a.id AND c.status IN('pending','created')) THEN
  RAISE EXCEPTION 'É necessário encerrar a tentativa de cartão antes de emitir Pix.' USING ERRCODE='23514';
 END IF;
 -- A local expiry cannot confirm that the provider never received the payment.
 SELECT * INTO i FROM xrmovi.pix_payment_intents
 WHERE account_id = a.id AND status IN ('created', 'pending')
 ORDER BY created_at, id LIMIT 1 FOR UPDATE;
 IF FOUND THEN
  -- A deployed older Edge can issue a payment from any unlinked reservation.
  -- Keep this intent available to lookup for provider reconciliation only.
  IF i.provider_payment_id IS NULL AND (i.expires_at IS NULL OR i.expires_at <= now()) THEN
   RAISE EXCEPTION 'Pix anterior em reconciliação. Use Verificar Pix antes de tentar novamente.'
    USING ERRCODE = '23514';
  END IF;
  RETURN jsonb_build_object('id', i.id, 'payment_id', i.provider_payment_id,
    'amount', i.amount_brl, 'plan', i.plan_code, 'expires_at', i.expires_at, 'reused', true);
 END IF;
 SELECT * INTO p FROM xrmovi.plans WHERE code=xrmovi.checkout_offer_plan(a.id, a.plan_code) AND active AND monthly_brl>0;
 IF NOT FOUND THEN RAISE EXCEPTION 'Plano indisponível.'; END IF;
 if xrmovi.legacy_checkout_issuance_closed() and p.code !~ '^freemium_pro_[0-9]+$' and not (
  a.plan_code = p.code and a.provider is not distinct from 'mercadopago_pix' and a.paid_through is not null
  and exists (
   select 1 from xrmovi.pix_payment_intents prior
   where prior.account_id = a.id and prior.plan_code = p.code and prior.amount_brl = p.monthly_brl
     and prior.status = 'paid' and prior.paid_at is not null
     and a.provider_subscription_id = 'pix:' || prior.provider_payment_id
  )
 ) then
  raise exception 'Atualize o XRMOVI para usar as ofertas de contratação atuais.'
   using errcode = '23514';
 end if;
 SELECT count(*) INTO ncompanies FROM xrmovi.account_companies WHERE account_id=a.id;
 SELECT count(*) INTO ncontracts FROM xrmovi.contracts c JOIN xrmovi.account_companies ac ON ac.company_id=c.company_id WHERE ac.account_id=a.id;
 SELECT count(*) INTO nvehicles FROM xrmovi.vehicles v JOIN xrmovi.account_companies ac ON ac.company_id=v.company_id WHERE ac.account_id=a.id;
 SELECT count(DISTINCT m.user_id) INTO nseats FROM xrmovi.memberships m JOIN xrmovi.account_companies ac ON ac.company_id=m.company_id WHERE ac.account_id=a.id;
 IF (p.company_limit IS NOT NULL AND ncompanies>p.company_limit) OR
 (p.contract_limit IS NOT NULL AND ncontracts>p.contract_limit) OR
 (p.vehicle_limit IS NOT NULL AND nvehicles>p.vehicle_limit) OR
 (p.seat_limit IS NOT NULL AND nseats>p.seat_limit) THEN
 RAISE EXCEPTION 'A frota excede os limites do plano.' USING ERRCODE='23514'; END IF;
 INSERT INTO xrmovi.pix_payment_intents(account_id,company_id,plan_code,amount_brl,created_at)
 VALUES(a.id,p_company,p.code,p.monthly_brl,clock_timestamp()) RETURNING * INTO i;
 RETURN jsonb_build_object('id',i.id,'payment_id',null,'amount',i.amount_brl,'plan',i.plan_code,'expires_at',i.expires_at,'reused',false);
END $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_checkout_settle(intent_id uuid, preapproval_id text, invoice_id text, payment_id text, paid_amount numeric, payment_date timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare i xrmovi.billing_checkout_intents%rowtype; a xrmovi.billing_accounts%rowtype; p xrmovi.plans%rowtype;
old_vehicle_count integer;old_contract_count integer;old_company_count integer;old_user_count integer;
next_due timestamptz; next_status text; recorded boolean;
begin
 if (auth.jwt() ->> 'role') is distinct from 'service_role' then
  raise exception 'Acesso exclusivo do serviço de pagamento.' using errcode='42501';end if;
 if coalesce(preapproval_id,'')='' or coalesce(invoice_id,'')='' or coalesce(payment_id,'')=''
    or payment_date is null or payment_date>now()+interval '10 minutes'
 then raise exception 'Pagamento inválido.' using errcode='22023';end if;
 -- Take the billing-account lock before the intent, as checkout preparation does.
 select billing.* into a
 from xrmovi.billing_accounts billing
 join xrmovi.billing_checkout_intents reservation on reservation.account_id = billing.id
 where reservation.id = intent_id
 for update of billing;
 if not found then
  raise exception 'Pagamento não corresponde ao checkout.' using errcode = '23514';
 end if;
 select * into i from xrmovi.billing_checkout_intents
 where id = intent_id and account_id = a.id
 for update;
 if not found or i.provider_subscription_id is distinct from preapproval_id or i.provider <> 'mercadopago' then
  raise exception 'Pagamento não corresponde ao checkout.' using errcode = '23514';
 end if;
 select * into p from xrmovi.plans where code=i.plan_code;
 if paid_amount is distinct from i.amount_brl or paid_amount is distinct from p.monthly_brl then
  raise exception 'Valor de pagamento divergente.' using errcode='23514';end if;
 recorded := xrmovi.card_payment_replay_matches(a.id, i.id, invoice_id, payment_id, paid_amount);
 if recorded is true then return jsonb_build_object('status','duplicate','account_id',a.id); end if;
 if recorded is false then
  raise exception 'A identificação do pagamento diverge do registro financeiro.' using errcode = '23514';
 end if;
 if a.provider_subscription_id is not null and a.provider_subscription_id<>preapproval_id
   and not xrmovi.billing_provider_replacement_allowed(a.id, i.created_at) then
  raise exception 'Assinatura vinculada a outro provedor.' using errcode='23514';end if;
 select count(*) into old_vehicle_count from xrmovi.vehicles v join xrmovi.account_companies ac on ac.company_id=v.company_id where ac.account_id=a.id;
 select count(*) into old_contract_count from xrmovi.contracts c join xrmovi.account_companies ac on ac.company_id=c.company_id where ac.account_id=a.id;
 select count(*) into old_company_count from xrmovi.account_companies ac where ac.account_id=a.id;
 select count(distinct m.user_id) into old_user_count from xrmovi.memberships m join xrmovi.account_companies ac on ac.company_id=m.company_id where ac.account_id=a.id;
 if (p.vehicle_limit is not null and old_vehicle_count>p.vehicle_limit) or
    (p.contract_limit is not null and old_contract_count>p.contract_limit) or
    (p.company_limit is not null and old_company_count>p.company_limit) or
    (p.seat_limit is not null and old_user_count>p.seat_limit)
 then raise exception 'O plano pago não comporta a operação atual; exige ajuste manual.' using errcode='23514';end if;
 insert into xrmovi.billing_ledger(account_id,checkout_id,provider,event_id,provider_payment_id,amount_brl)
 values(a.id,i.id,'mercadopago',invoice_id,payment_id,paid_amount)
 on conflict do nothing;
 if not found then
  -- Either identity can race across different billing accounts. A conflict is a
  -- replay only when every matching entry belongs to this checkout and amount.
  if xrmovi.card_payment_replay_matches(a.id, i.id, invoice_id, payment_id, paid_amount) is distinct from true then
   raise exception 'A identificação do pagamento diverge do registro financeiro.'
    using errcode = '23514';
  end if;
  return jsonb_build_object('status','duplicate','account_id',a.id);
 end if;
 next_due:=greatest(coalesce(a.paid_through,now()),payment_date,now())+interval '1 month';
 next_status := case when a.provider_subscription_id = preapproval_id and a.status = 'canceled'
   then 'canceled' else 'active' end;
 update xrmovi.billing_accounts set plan_code=i.plan_code,status=next_status,paid_through=next_due,
  provider='mercadopago',provider_subscription_id=preapproval_id,updated_at=now() where id=a.id;
 update xrmovi.subscriptions s set plan_code=i.plan_code,status=next_status,paid_through=next_due,
  provider_subscription_id=preapproval_id,updated_at=now()
 where s.company_id in (select company_id from xrmovi.account_companies where account_id=a.id);
 update xrmovi.billing_checkout_intents set status='paid',updated_at=now() where id=i.id;
 update xrmovi.plan_requests pr set status='paid'
 where pr.status='awaiting_checkout' and pr.requested_plan=i.plan_code and pr.company_id in
 (select company_id from xrmovi.account_companies where account_id=a.id);
 return jsonb_build_object('status','paid','account_id',a.id,'plan',i.plan_code,'paid_through',next_due);
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_pix_settle(p_id uuid, p_payment text, p_amount numeric, p_approved timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE i xrmovi.pix_payment_intents%rowtype; a xrmovi.billing_accounts%rowtype; due timestamptz;
BEGIN
 IF (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
 IF p_approved IS NULL OR p_approved>now()+interval '10 minutes' OR p_approved<now()-interval '60 days' THEN RAISE EXCEPTION 'Data inválida.'; END IF;
 i := xrmovi.lock_pix_payment_intent(p_id);
 IF i.id IS NULL OR coalesce(p_payment, '') = '' OR i.provider_payment_id IS DISTINCT FROM p_payment
  OR i.amount_brl IS DISTINCT FROM p_amount THEN
  RAISE EXCEPTION 'Pix não corresponde ao pedido.' USING ERRCODE='23514'; END IF;
 IF i.status='paid' THEN RETURN jsonb_build_object('status','duplicate','paid_at',i.paid_at); END IF;
 IF i.status NOT IN('pending','created') THEN RAISE EXCEPTION 'Pedido não pode ser liquidado.'; END IF;
 SELECT * INTO a FROM xrmovi.billing_accounts WHERE id=i.account_id;
 if i.plan_code is distinct from a.plan_code
   and i.plan_code is distinct from xrmovi.checkout_offer_plan(a.id, a.plan_code) then
  raise exception 'Plano alterado depois da emissão do Pix.' using errcode = '23514';
 end if;
 if i.plan_code ~ '^freemium_pro_' and not exists (
  select 1 from xrmovi.plans p where p.code = i.plan_code and p.monthly_brl = i.amount_brl
 ) then
  raise exception 'Valor do Pix não corresponde à cotação original.' using errcode = '23514';
 end if;
 if a.provider_subscription_id is not null and a.provider_subscription_id is distinct from ('pix:' || p_payment)
   and not xrmovi.billing_provider_replacement_allowed(a.id, i.created_at) then
  raise exception 'Existe outro meio de pagamento vinculado.' using errcode = '23514';
 end if;
 if exists (select 1 from xrmovi.billing_checkout_intents ci where ci.account_id=a.id and ci.status in ('created','pending')) then
  raise exception 'Existe cobrança recorrente concorrente.' using errcode = '23514';
 end if;
 due:=greatest(coalesce(a.paid_through,now()),now())+interval '1 month';
 UPDATE xrmovi.billing_accounts SET plan_code=i.plan_code,status='active',provider='mercadopago_pix',
 provider_subscription_id='pix:'||p_payment, paid_through=due,updated_at=now() WHERE id=a.id;
 UPDATE xrmovi.subscriptions SET plan_code=i.plan_code,status='active',provider_subscription_id='pix:'||p_payment,paid_through=due,updated_at=now()
 WHERE company_id IN(SELECT company_id FROM xrmovi.account_companies WHERE account_id=a.id);
 UPDATE xrmovi.pix_payment_intents SET status='paid',paid_at=p_approved,updated_at=now() WHERE id=i.id;
 RETURN jsonb_build_object('status','paid','paid_through',due);
END $function$;
