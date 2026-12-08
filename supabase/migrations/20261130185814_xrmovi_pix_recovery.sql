-- Resolve uncertainty using the authenticated provider's payment identity and status.
begin;

create or replace function xrmovi.lock_pix_payment_intent(p_id uuid)
returns xrmovi.pix_payment_intents
language plpgsql
security invoker
set search_path = ''
as $lock_pix$
declare
  billing_id uuid;
  intent xrmovi.pix_payment_intents%rowtype;
begin
  select p.account_id into billing_id
  from xrmovi.billing_accounts a
  join xrmovi.pix_payment_intents p on p.account_id = a.id
  where p.id = p_id
  for update of a;

  if not found then
    return null;
  end if;

  select p.* into intent from xrmovi.pix_payment_intents p
  where p.id = p_id and p.account_id = billing_id
  for update;
  return intent;
end;
$lock_pix$;

revoke all on function xrmovi.lock_pix_payment_intent(uuid) from public, anon, authenticated, service_role;

create or replace function public.xrmovi_pix_record_unpaid(
  p_id uuid, p_payment text, p_amount numeric, p_status text, p_status_detail text
)
returns text
language plpgsql
security definer
set search_path = ''
as $pix_unpaid$
declare
  intent xrmovi.pix_payment_intents%rowtype;
  provider_status text := lower(btrim(p_status));
  terminal_status text;
begin
  if (auth.jwt() ->> 'role') is distinct from 'service_role' then
    raise exception 'Acesso negado.' using errcode = '42501';
  end if;
  if p_payment is null or p_payment !~ '^[0-9]+$'
    or provider_status is null or provider_status not in ('rejected', 'cancelled') then
    raise exception 'Estado ou identificação do Pix inválido.' using errcode = '22023';
  end if;

  intent := xrmovi.lock_pix_payment_intent(p_id);
  if intent.id is null or intent.amount_brl is distinct from p_amount
    or (intent.provider_payment_id is not null and intent.provider_payment_id <> p_payment) then
    raise exception 'Pix não corresponde ao pedido.' using errcode = '23514';
  end if;

  if intent.status not in ('created', 'pending') then
    if intent.provider_payment_id is distinct from p_payment then
      raise exception 'Pix concluído sem esta referência.' using errcode = '23514';
    end if;
    return intent.status;
  end if;

  terminal_status := case
    when provider_status = 'cancelled' and lower(btrim(p_status_detail)) = 'expired' then 'expired'
    else 'failed'
  end;
  update xrmovi.pix_payment_intents
  set provider_payment_id = p_payment, status = terminal_status, updated_at = now()
  where id = intent.id;
  return terminal_status;
end;
$pix_unpaid$;

revoke all on function public.xrmovi_pix_record_unpaid(uuid, text, numeric, text, text) from public, anon, authenticated;
grant execute on function public.xrmovi_pix_record_unpaid(uuid, text, numeric, text, text) to service_role;

create or replace function public.xrmovi_pix_recover_reference(p_id uuid, p_payment text, p_amount numeric)
returns boolean
language plpgsql
security definer
set search_path = ''
as $pix_recover$
declare
  intent xrmovi.pix_payment_intents%rowtype;
begin
  if (auth.jwt() ->> 'role') is distinct from 'service_role' then
    raise exception 'Acesso negado.' using errcode = '42501';
  end if;
  if p_payment is null or p_payment !~ '^[0-9]+$' then
    raise exception 'Identificação do Pix inválida.' using errcode = '22023';
  end if;

  intent := xrmovi.lock_pix_payment_intent(p_id);
  if intent.id is null or intent.amount_brl is distinct from p_amount then
    raise exception 'Pix não corresponde ao pedido.' using errcode = '23514';
  end if;
  if intent.provider_payment_id = p_payment then
    return true;
  end if;
  if intent.provider_payment_id is not null or intent.status not in ('created', 'pending') then
    raise exception 'O pedido Pix não permite associar esta referência.' using errcode = '23514';
  end if;

  update xrmovi.pix_payment_intents
  set provider_payment_id = p_payment, status = 'pending', updated_at = now()
  where id = intent.id;
  return true;
end;
$pix_recover$;

revoke all on function public.xrmovi_pix_recover_reference(uuid, text, numeric) from public, anon, authenticated;
grant execute on function public.xrmovi_pix_recover_reference(uuid, text, numeric) to service_role;

create or replace function public.xrmovi_pix_intent_for_provider_reference(p_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $pix_reference$
declare
  result jsonb;
begin
  if (auth.jwt() ->> 'role') is distinct from 'service_role' then
    raise exception 'Acesso negado.' using errcode = '42501';
  end if;

  select jsonb_build_object('id', p.id, 'amount', p.amount_brl, 'payment_id', p.provider_payment_id)
  into result from xrmovi.pix_payment_intents p where p.id = p_id;
  return result;
end;
$pix_reference$;

revoke all on function public.xrmovi_pix_intent_for_provider_reference(uuid) from public, anon, authenticated;
grant execute on function public.xrmovi_pix_intent_for_provider_reference(uuid) to service_role;

CREATE OR REPLACE FUNCTION public.xrmovi_pix_lookup(p_company uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE i xrmovi.pix_payment_intents%rowtype; aid uuid;
BEGIN
 SELECT a.id INTO aid FROM xrmovi.billing_accounts a JOIN xrmovi.account_companies ac ON ac.account_id=a.id
 WHERE ac.company_id=p_company AND a.owner_id=auth.uid();
 IF aid IS NULL THEN RAISE EXCEPTION 'Não autorizado.' USING ERRCODE='42501'; END IF;
 SELECT p.* INTO i
 FROM xrmovi.pix_payment_intents p
 WHERE p.account_id = aid
 ORDER BY (p.status IN ('created', 'pending')) DESC,
   CASE WHEN p.status IN ('created', 'pending') THEN p.created_at END,
   p.created_at DESC, p.id
 LIMIT 1;
 IF NOT FOUND THEN RETURN NULL; END IF;
 RETURN jsonb_build_object('id',i.id,'status',i.status,'payment_id',i.provider_payment_id,
 'plan',i.plan_code,'amount',i.amount_brl,'expires_at',i.expires_at,'created_at',i.created_at);
END $function$;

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
 SELECT * INTO p FROM xrmovi.plans WHERE code=a.plan_code AND active AND monthly_brl>0;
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

CREATE OR REPLACE FUNCTION public.xrmovi_pix_revoke(p_id uuid, p_payment text, p_status text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE i xrmovi.pix_payment_intents%rowtype;
BEGIN
 IF (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501';END IF;
 IF p_status IS NULL OR p_status NOT IN ('refunded','charged_back') THEN RAISE EXCEPTION 'Status inválido.'; END IF;
 i := xrmovi.lock_pix_payment_intent(p_id);
 IF i.id IS NULL OR coalesce(p_payment, '') = '' OR i.provider_payment_id IS DISTINCT FROM p_payment THEN
  RAISE EXCEPTION 'Pagamento divergente.';
 END IF;
 IF i.status=p_status THEN RETURN true; END IF;
 IF i.status NOT IN ('created', 'pending', 'paid') THEN RETURN false; END IF;
 UPDATE xrmovi.pix_payment_intents SET status=p_status,updated_at=now() WHERE id=i.id;
 -- A verified reversal can close an open Pix without changing an older entitlement.
 IF i.status <> 'paid' THEN RETURN true; END IF;
 UPDATE xrmovi.billing_accounts SET status='past_due',paid_through=least(coalesce(paid_through,now()),now()),updated_at=now()
 WHERE id=i.account_id AND provider='mercadopago_pix' AND provider_subscription_id='pix:'||p_payment;
 UPDATE xrmovi.subscriptions s SET status='past_due',paid_through=least(coalesce(paid_through,now()),now()),updated_at=now()
 WHERE s.company_id IN(SELECT company_id FROM xrmovi.account_companies WHERE account_id=i.account_id)
 AND s.provider_subscription_id='pix:'||p_payment;
 RETURN true;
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
 IF a.plan_code<>i.plan_code THEN RAISE EXCEPTION 'Plano alterado depois da emissão do Pix.'; END IF;
 IF a.provider_subscription_id IS NOT NULL AND a.provider IS DISTINCT FROM 'mercadopago_pix' THEN RAISE EXCEPTION 'Assinatura de cartão vinculada.'; END IF;
 IF EXISTS(SELECT 1 FROM xrmovi.billing_checkout_intents ci WHERE ci.account_id=a.id AND ci.status IN('created','pending','paid')) THEN
  RAISE EXCEPTION 'Existe cobrança recorrente concorrente.'; END IF;
 due:=greatest(coalesce(a.paid_through,now()),now())+interval '1 month';
 UPDATE xrmovi.billing_accounts SET status='active',provider='mercadopago_pix',
 provider_subscription_id='pix:'||p_payment, paid_through=due,updated_at=now() WHERE id=a.id;
 UPDATE xrmovi.subscriptions SET status='active',provider_subscription_id='pix:'||p_payment,paid_through=due,updated_at=now()
 WHERE company_id IN(SELECT company_id FROM xrmovi.account_companies WHERE account_id=a.id);
 UPDATE xrmovi.pix_payment_intents SET status='paid',paid_at=p_approved,updated_at=now() WHERE id=i.id;
 RETURN jsonb_build_object('status','paid','paid_through',due);
END $function$;

commit;
