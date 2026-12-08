-- Leave the compatibility window open until the new frontend is deployed.
begin;

alter table public.xrmovi_billing_launch_control
  add column if not exists freemium_checkout_only boolean not null default false;

-- Install a disabled control row only when the singleton does not already exist.
insert into public.xrmovi_billing_launch_control (id)
values (1) on conflict (id) do nothing;

create or replace function xrmovi.legacy_checkout_issuance_closed()
returns boolean
language sql
volatile
security invoker
set search_path = ''
as $function$
  select coalesce((
    select c.freemium_checkout_only from public.xrmovi_billing_launch_control c where c.id = 1
    for share
  ), true);
$function$;

revoke all on function xrmovi.legacy_checkout_issuance_closed() from public, anon, authenticated, service_role;

create or replace function xrmovi.open_checkout_price_matches(p_account uuid, p_plan text, p_amount numeric)
returns boolean
language sql
stable
security invoker
set search_path = ''
as $function$
  select exists (
    select 1 from xrmovi.billing_checkout_intents i
    where i.account_id = p_account and i.status in ('created', 'pending')
      and i.plan_code = p_plan and i.amount_brl = p_amount
  ) or exists (
    select 1 from xrmovi.pix_payment_intents i
    where i.account_id = p_account and i.status in ('created', 'pending')
      and i.plan_code = p_plan and i.amount_brl = p_amount
  );
$function$;

revoke all on function xrmovi.open_checkout_price_matches(uuid, text, numeric) from public, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.xrmovi_onboarding_complete(company_name text, contract_name text, chosen_plan text, contract_client text DEFAULT ''::text, contract_code text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 uid uuid:=auth.uid();
 c uuid; aid uuid; plan xrmovi.plans%rowtype; contract_id uuid;
 existing_account xrmovi.billing_accounts%rowtype;
begin
 if uid is null then raise exception 'Você precisa entrar na sua conta.' using errcode='42501';end if;
 if xrmovi.legacy_checkout_issuance_closed() then
  raise exception 'Atualize o XRMOVI para usar as ofertas de contratação atuais.'
   using errcode = '23514';
 end if;
 if chosen_plan !~ '^fleet_([5-9]|[1-9][0-9]|100)$' then
  raise exception 'Novo cadastro requer o valor atualizado por veículo.' using errcode='22023';
 end if;
 if length(trim(coalesce(company_name,''))) not between 2 and 160
 or (contract_name is not null and length(trim(contract_name)) not between 2 and 160)
 or length(coalesce(contract_client,''))>160 or length(coalesce(contract_code,''))>60
 then raise exception 'Verifique os dados da empresa e do contrato.' using errcode='22023';end if;
 select * into plan from xrmovi.plans p where p.code=chosen_plan and p.active and p.monthly_brl is not null and p.company_limit>=1 and p.contract_limit>=1;
 if not found then raise exception 'Plano comercial indisponível.' using errcode='22023';end if;
 perform pg_advisory_xact_lock(hashtext(uid::text));
 select * into existing_account from xrmovi.billing_accounts a where a.owner_id=uid for update;
 if found then
  if existing_account.status <> 'pending' or existing_account.provider_subscription_id is not null
     or existing_account.paid_through is not null or existing_account.trial_end is not null
     or exists(select 1 from xrmovi.account_companies ac where ac.account_id=existing_account.id)
     or exists(select 1 from xrmovi.billing_checkout_intents i where i.account_id=existing_account.id) then
   raise exception 'Sua conta já possui cadastro. Entre em Minha assinatura para conferir o pagamento.' using errcode='23514';
  end if;
  aid:=existing_account.id;
 else
  insert into xrmovi.billing_accounts(owner_id,plan_code,status,trial_end)
  values(uid,chosen_plan,'pending',null) returning id into aid;
 end if;
 -- An empty pending account may preexist the signup. Preserve its identifier
 -- while using the freshly quoted fleet capacity instead of its legacy default.
 if existing_account.id is not null then
  update xrmovi.billing_accounts set plan_code=chosen_plan, updated_at=now() where id=aid;
 end if;
 insert into xrmovi.companies(name) values(trim(company_name)) returning id into c;
 insert into xrmovi.subscriptions(company_id,plan_code,status,trial_end)
 values(c,chosen_plan,'pending',null);
 insert into xrmovi.account_companies(account_id,company_id) values(aid,c);
 insert into xrmovi.memberships(company_id,user_id,role) values(c,uid,'owner');
 if existing_account.id is not null then
  return jsonb_build_object('company_id',c,'contract_id',null,'account_id',aid,
   'selected_plan',chosen_plan,'status','pending','recovered',true);
 end if;
 if contract_name is not null then
  insert into xrmovi.contracts(company_id,name,client_name,contract_code)
  values(c,trim(contract_name),nullif(trim(contract_client),''),nullif(trim(contract_code),''))
  returning id into contract_id;
 end if;
 return jsonb_build_object('company_id',c,'contract_id',contract_id,'account_id',aid,'selected_plan',chosen_plan,'status','pending');
end $function$;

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
 if xrmovi.legacy_checkout_issuance_closed() then
  if a.plan_code is distinct from q ->> 'code'
    or not xrmovi.open_checkout_price_matches(a.id, a.plan_code, (q ->> 'monthly_brl')::numeric) then
   raise exception 'Atualize o XRMOVI para usar as ofertas de contratação atuais.'
   using errcode = '23514';
  end if;
  return q || jsonb_build_object('status', a.status, 'account_id', a.id, 'changed', false);
 end if;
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
 if xrmovi.legacy_checkout_issuance_closed() and not exists (
  select 1 from xrmovi.billing_accounts a join xrmovi.plans p on p.code = a.plan_code
  where a.id = v_account_id and p.code = chosen_plan
    and xrmovi.open_checkout_price_matches(a.id, p.code, p.monthly_brl)
 ) then
  raise exception 'Atualize o XRMOVI para usar as ofertas de contratação atuais.'
   using errcode = '23514';
 end if;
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
 if xrmovi.legacy_checkout_issuance_closed() and chosen_plan !~ '^freemium_pro_[0-9]+$' then
  raise exception 'Atualize o XRMOVI para usar as ofertas de contratação atuais.'
   using errcode = '23514';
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
 INSERT INTO xrmovi.pix_payment_intents(account_id,company_id,plan_code,amount_brl)
 VALUES(a.id,p_company,p.code,p.monthly_brl) RETURNING * INTO i;
 RETURN jsonb_build_object('id',i.id,'payment_id',null,'amount',i.amount_brl,'plan',i.plan_code,'expires_at',i.expires_at,'reused',false);
END $function$;

commit;
