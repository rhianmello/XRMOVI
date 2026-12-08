-- A quote describes a possible purchase. A confirmed intent alone may change
-- the charged plan on billing_accounts and its company subscription mirrors.
create table if not exists xrmovi.freemium_checkout_offers (
  account_id uuid primary key references xrmovi.billing_accounts(id) on delete cascade,
  plan_code text not null references xrmovi.plans(code),
  selected_by uuid not null,
  selected_at timestamptz not null default now()
);

alter table xrmovi.freemium_checkout_offers enable row level security;
revoke all on table xrmovi.freemium_checkout_offers from public, anon, authenticated, service_role;

create or replace function xrmovi.checkout_offer_plan(p_account uuid, p_fallback text)
returns text
language sql
stable
security invoker
set search_path = ''
as $function$
  select coalesce((select o.plan_code from xrmovi.freemium_checkout_offers o where o.account_id = p_account), p_fallback);
$function$;

revoke all on function xrmovi.checkout_offer_plan(uuid, text) from public, anon, authenticated, service_role;

create or replace function public.xrmovi_freemium_checkout_offer(cid uuid, p_count integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  account xrmovi.billing_accounts%rowtype;
  quote jsonb;
  quote_code text;
  kept_vehicles bigint;
begin
  if actor is null or auth.jwt() ->> 'is_anonymous' = 'true' then
    raise exception 'Faça login para escolher um plano.' using errcode = '42501';
  end if;

  select a.* into account from xrmovi.billing_accounts a
    join xrmovi.account_companies ac on ac.account_id = a.id
  where ac.company_id = cid and a.owner_id = actor for update of a;
  if not found then
    raise exception 'Somente o titular pode escolher o plano.' using errcode = '42501';
  end if;
  if exists (select 1 from xrmovi.billing_account_access_decision(account.id) a where a.access_state = 'blocked') then
    raise exception 'Acesso administrativo bloqueado.' using errcode = '42501';
  end if;

  quote := xrmovi.freemium_pro_quote(p_count);
  quote_code := quote ->> 'code';
  if exists (select 1 from xrmovi.billing_checkout_intents i where i.account_id = account.id
      and i.status in ('created', 'pending') and (i.plan_code is distinct from quote_code
        or i.amount_brl is distinct from (quote ->> 'monthly_brl')::numeric))
    or exists (select 1 from xrmovi.pix_payment_intents i where i.account_id = account.id
      and i.status in ('created', 'pending') and (i.plan_code is distinct from quote_code
        or i.amount_brl is distinct from (quote ->> 'monthly_brl')::numeric)) then
    raise exception 'Resolva a cobrança em andamento antes de selecionar outro valor.' using errcode = '23514';
  end if;

  select count(*) into kept_vehicles from xrmovi.vehicles v
    join xrmovi.account_companies ac on ac.company_id = v.company_id where ac.account_id = account.id;
  if kept_vehicles > (quote ->> 'vehicle_limit')::integer then
    raise exception 'A capacidade escolhida é menor que a frota cadastrada.' using errcode = '23514';
  end if;

  insert into xrmovi.freemium_checkout_offers as o (account_id, plan_code, selected_by)
  values (account.id, quote_code, actor)
  on conflict (account_id) do update set plan_code = excluded.plan_code,
    selected_by = excluded.selected_by, selected_at = now()
  where (o.plan_code, o.selected_by) is distinct from (excluded.plan_code, excluded.selected_by);

  return quote || jsonb_build_object('account_id', account.id, 'billing_plan', account.plan_code,
    'billing_status', account.status, 'paid_through', account.paid_through);
end;
$function$;

revoke all on function public.xrmovi_freemium_checkout_offer(uuid, integer)
  from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_freemium_checkout_offer(uuid, integer) to authenticated;

-- Keep the existing RPC signatures and execute grants during the transition.
CREATE OR REPLACE FUNCTION public.xrmovi_set_checkout_capacity(cid uuid, p_count integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a xrmovi.billing_accounts%rowtype; q jsonb; existing_vehicles bigint; pending_plan text;
begin
 if auth.uid() is null then
  raise exception 'Faça login para alterar sua assinatura.' using errcode='42501';
 end if;
 select ba.* into a from xrmovi.billing_accounts ba
 join xrmovi.account_companies ac on ac.account_id=ba.id
 where ac.company_id=cid and ba.owner_id=auth.uid()
 for update of ba;
 if not found then
  raise exception 'Somente o titular pode alterar a capacidade.' using errcode='42501';
 end if;
 if a.plan_code ~ '^freemium_pro_' or exists (
  select 1 from xrmovi.freemium_checkout_offers o where o.account_id = a.id
 ) then
  raise exception 'Atualize o XRMOVI para fazer uma nova cotação.' using errcode = '23514';
 end if;
 if a.status not in ('pending','trial') or a.provider_subscription_id is not null
  or a.paid_through is not null
  or exists(select 1 from xrmovi.billing_ledger l where l.account_id=a.id)
  or exists(select 1 from xrmovi.pix_payment_intents pi where pi.account_id=a.id and pi.status='paid')
 then raise exception 'Para alterar assinatura paga, solicite uma atualização comercial.' using errcode='23514'; end if;
 q:=public.xrmovi_vehicle_quote(p_count);
 select count(*) into existing_vehicles from xrmovi.vehicles v
 join xrmovi.account_companies ac on ac.company_id=v.company_id
 where ac.account_id=a.id;
 if existing_vehicles>(q->>'vehicle_limit')::integer then
  raise exception 'Quantidade contratada insuficiente para os veículos já cadastrados.' using errcode='23514'; end if;
 select i.plan_code into pending_plan from xrmovi.billing_checkout_intents i
 where i.account_id=a.id and i.status in ('created','pending')
 order by i.created_at desc limit 1;
 if pending_plan is not null and pending_plan is distinct from q->>'code' then
  raise exception 'Já existe uma tentativa de cartão iniciada. Retome a cobrança original antes de alterar o valor.' using errcode='23514'; end if;
 if exists(select 1 from xrmovi.pix_payment_intents pi
  where pi.account_id=a.id and pi.status in ('created','pending') and pi.expires_at>now()
  and pi.plan_code is distinct from q->>'code') then
  raise exception 'Já existe um Pix pendente de outro valor. Conclua ou aguarde a expiração antes de alterar.' using errcode='23514';
 end if;
 update xrmovi.billing_accounts set plan_code=q->>'code',updated_at=now()
 where id=a.id;
 update xrmovi.subscriptions set plan_code=q->>'code',updated_at=now()
 where company_id in(select company_id from xrmovi.account_companies where account_id=a.id);
 return q || jsonb_build_object('status',a.status,'account_id',a.id,'changed',a.plan_code is distinct from q->>'code');
end
$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_onboarding_update(cid uuid, company_name text, contract_name text, chosen_plan text, contract_client text DEFAULT ''::text, contract_code text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_account_id uuid; contract_id uuid;
begin
 if auth.uid() is null then raise exception 'Autenticação necessária.' using errcode='42501';end if;
 if length(trim(coalesce(company_name,''))) not between 2 and 160
 or (contract_name is not null and length(trim(contract_name)) not between 2 and 160)
 or length(coalesce(contract_client,''))>160 or length(coalesce(contract_code,''))>60 then
 raise exception 'Verifique os dados de cadastro.' using errcode='22023';end if;
 if not exists(select 1 from xrmovi.plans where code=chosen_plan and active and monthly_brl is not null)
 then raise exception 'Plano indisponível.' using errcode='22023';end if;
 select a.id into v_account_id from xrmovi.billing_accounts a
 join xrmovi.account_companies ac on ac.account_id=a.id where ac.company_id=cid
 and a.owner_id=auth.uid() and a.status='pending'
 and a.provider_subscription_id is null
 for update of a;
 if v_account_id is null then raise exception 'Cadastro já contratado, indisponível para alterações iniciais.' using errcode='42501';end if;
 if (select a.plan_code from xrmovi.billing_accounts a where a.id = v_account_id) ~ '^freemium_pro_' or exists (
  select 1 from xrmovi.freemium_checkout_offers o where o.account_id = v_account_id
 ) then
  raise exception 'Atualize o XRMOVI para fazer uma nova cotação.' using errcode = '23514';
 end if;
 if exists(select 1 from xrmovi.billing_checkout_intents i where i.account_id=v_account_id and i.status='paid')
 then raise exception 'Existe pagamento confirmado; atualize a assinatura em vez de refazer o cadastro.' using errcode='23514';end if;
 if exists(select 1 from xrmovi.billing_checkout_intents i where i.account_id=v_account_id and i.status in ('created','pending') and i.plan_code is distinct from chosen_plan)
 then raise exception 'Há um pagamento iniciado em outro plano. Retome esse pagamento antes de alterar a assinatura.' using errcode='23514';end if;
 if exists(select 1 from xrmovi.billing_accounts a where a.id=v_account_id
  and a.plan_code ~ '^fleet_' and chosen_plan !~ '^fleet_([5-9]|[1-9][0-9]|100)$')
 then raise exception 'Planos anteriores não são oferecidos para novas contratações.' using errcode='23514'; end if;
 update xrmovi.companies set name=trim(company_name) where id=cid;
 update xrmovi.billing_accounts set plan_code=chosen_plan,updated_at=now() where id=v_account_id;
 update xrmovi.subscriptions set plan_code=chosen_plan,updated_at=now() where company_id=cid;
 select id into contract_id from xrmovi.contracts where company_id=cid order by created_at limit 1 for update;
 if contract_name is not null then
  if contract_id is null then
   insert into xrmovi.contracts(company_id,name,client_name,contract_code)
   values(cid,trim(contract_name),nullif(trim(contract_client),''),nullif(trim($6),''))
   returning id into contract_id;
  else
   update xrmovi.contracts set name=trim(contract_name),client_name=nullif(trim(contract_client),''),contract_code=nullif(trim($6),'') where id=contract_id;
  end if;
 end if;
 return jsonb_build_object('company_id',cid,'contract_id',contract_id,'account_id',v_account_id,'selected_plan',chosen_plan,'status','pending');
end $function$;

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
 if current_provider is not null then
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
 insert into xrmovi.billing_checkout_intents(account_id,plan_code,requested_by,amount_brl)
 values(aid,chosen_plan,auth.uid(),amount) returning id into intent_id;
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
  AND ((a.paid_through at time zone 'America/Sao_Paulo')::date - (now() at time zone 'America/Sao_Paulo')::date)>7 THEN
  RAISE EXCEPTION 'A renovação Pix antecipada fica disponível nos últimos 7 dias da assinatura.' USING ERRCODE='23514';
 END IF;
 IF a.provider_subscription_id IS NOT NULL AND a.provider IS DISTINCT FROM 'mercadopago_pix' THEN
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
 SELECT count(*) INTO ncompanies FROM xrmovi.account_companies WHERE account_id=a.id;
 SELECT count(*) INTO ncontracts FROM xrmovi.contracts c JOIN xrmovi.account_companies ac ON ac.company_id=c.company_id WHERE ac.account_id=a.id;
 SELECT count(*) INTO nvehicles FROM xrmovi.vehicles v JOIN xrmovi.account_companies ac ON ac.company_id=v.company_id WHERE ac.account_id=a.id;
 SELECT count(DISTINCT m.user_id) INTO nseats FROM xrmovi.memberships m JOIN xrmovi.account_companies ac ON ac.company_id=m.company_id WHERE ac.account_id=a.id;
 IF (p.company_limit IS NOT NULL AND ncompanies>p.company_limit) OR
 (p.contract_limit IS NOT NULL AND ncontracts>p.contract_limit) OR
 (p.vehicle_limit IS NOT NULL AND nvehicles>p.vehicle_limit) OR
 (p.seat_limit IS NOT NULL AND nseats>p.seat_limit) THEN
 RAISE EXCEPTION 'A frota excede os limites do plano.' USING ERRCODE='23514'; END IF;
 INSERT INTO xrmovi.pix_payment_intents(account_id,company_id,plan_code,amount_brl)
 VALUES(a.id,p_company,p.code,p.monthly_brl) RETURNING * INTO i;
 RETURN jsonb_build_object('id',i.id,'payment_id',null,'amount',i.amount_brl,'plan',i.plan_code,'expires_at',i.expires_at,'reused',false);
END $function$;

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
 IF a.provider_subscription_id IS NOT NULL AND a.provider IS DISTINCT FROM 'mercadopago_pix' THEN RAISE EXCEPTION 'Assinatura de cartão vinculada.'; END IF;
 IF EXISTS(SELECT 1 FROM xrmovi.billing_checkout_intents ci WHERE ci.account_id=a.id AND ci.status IN('created','pending','paid')) THEN
  RAISE EXCEPTION 'Existe cobrança recorrente concorrente.'; END IF;
 due:=greatest(coalesce(a.paid_through,now()),now())+interval '1 month';
 UPDATE xrmovi.billing_accounts SET plan_code=i.plan_code,status='active',provider='mercadopago_pix',
 provider_subscription_id='pix:'||p_payment, paid_through=due,updated_at=now() WHERE id=a.id;
 UPDATE xrmovi.subscriptions SET plan_code=i.plan_code,status='active',provider_subscription_id='pix:'||p_payment,paid_through=due,updated_at=now()
 WHERE company_id IN(SELECT company_id FROM xrmovi.account_companies WHERE account_id=a.id);
 UPDATE xrmovi.pix_payment_intents SET status='paid',paid_at=p_approved,updated_at=now() WHERE id=i.id;
 RETURN jsonb_build_object('status','paid','paid_through',due);
END $function$;
