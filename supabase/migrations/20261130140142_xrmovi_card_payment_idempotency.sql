-- A confirmed provider payment can reach the card settler through more than one event.
begin;

-- Existing duplicate payment IDs stop this migration for reconciliation.
-- Historical ledger entries stay intact, including entries without a payment ID.
create unique index if not exists billing_ledger_mercadopago_payment_key
 on xrmovi.billing_ledger (provider_payment_id)
 where provider = 'mercadopago' and provider_payment_id is not null;

CREATE OR REPLACE FUNCTION public.xrmovi_checkout_settle(intent_id uuid, preapproval_id text, invoice_id text, payment_id text, paid_amount numeric, payment_date timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare i xrmovi.billing_checkout_intents%rowtype; a xrmovi.billing_accounts%rowtype; p xrmovi.plans%rowtype;
old_vehicle_count integer;old_contract_count integer;old_company_count integer;old_user_count integer;
next_due timestamptz;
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
 if a.provider_subscription_id is not null and a.provider_subscription_id<>preapproval_id then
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
  if (
   select bool_and(
    ledger.account_id = a.id
    and ledger.checkout_id = i.id
    and ledger.amount_brl = paid_amount
    and (ledger.provider_payment_id is null or ledger.provider_payment_id = payment_id)
   )
   from xrmovi.billing_ledger ledger
   where ledger.provider = 'mercadopago'
     and (ledger.event_id = invoice_id or ledger.provider_payment_id = payment_id)
  ) is distinct from true then
   raise exception 'A identificação do pagamento diverge do registro financeiro.'
    using errcode = '23514';
  end if;
  return jsonb_build_object('status','duplicate','account_id',a.id);
 end if;
 next_due:=greatest(coalesce(a.paid_through,now()),payment_date,now())+interval '1 month';
 update xrmovi.billing_accounts set plan_code=i.plan_code,status='active',paid_through=next_due,
  provider='mercadopago',provider_subscription_id=preapproval_id,updated_at=now() where id=a.id;
 update xrmovi.subscriptions s set plan_code=i.plan_code,status='active',paid_through=next_due,
  provider_subscription_id=preapproval_id,updated_at=now()
 where s.company_id in (select company_id from xrmovi.account_companies where account_id=a.id);
 update xrmovi.billing_checkout_intents set status='paid',updated_at=now() where id=i.id;
 update xrmovi.plan_requests pr set status='paid'
 where pr.status='awaiting_checkout' and pr.requested_plan=i.plan_code and pr.company_id in
 (select company_id from xrmovi.account_companies where account_id=a.id);
 return jsonb_build_object('status','paid','account_id',a.id,'plan',i.plan_code,'paid_through',next_due);
end $function$;

commit;
