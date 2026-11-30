-- Prevent a new recurring reservation while an unresolved Pix could still settle.
CREATE OR REPLACE FUNCTION public.xrmovi_checkout_prepare(cid uuid, chosen_plan text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 aid uuid; current_provider text; current_plan text; amount numeric; intent_id uuid; payer_email text;
 capacity xrmovi.plans%rowtype; previous xrmovi.billing_checkout_intents%rowtype;
 ncompanies bigint; nvehicles bigint; ncontracts bigint; nusers bigint;
begin
 if auth.uid() is null then raise exception 'Autenticação necessária.' using errcode='42501';end if;
 select a.id,a.provider_subscription_id,a.plan_code into aid,current_provider,current_plan
 from xrmovi.billing_accounts a join xrmovi.account_companies ac on ac.account_id=a.id
 where ac.company_id=cid and a.owner_id=auth.uid() for update of a;
 if aid is null then raise exception 'Somente o titular pode contratar.' using errcode='42501';end if;
 if current_plan ~ '^fleet_' and chosen_plan is distinct from current_plan then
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
