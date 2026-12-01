-- The caller authorizes the operation and holds the account lock. An omitted
-- timestamp checks eligibility before a replacement intent has been created.
create or replace function xrmovi.billing_provider_replacement_allowed(
  p_account uuid,
  p_intent_created timestamptz default null
)
returns boolean
language sql
stable
security invoker
set search_path = ''
as $function$
  select exists (
    select 1 from xrmovi.billing_accounts a
    where a.id = p_account and case
      when a.provider_subscription_id is null then true
      when a.provider = 'mercadopago' and a.status = 'canceled' then exists (
        select 1 from xrmovi.billing_cancellations c
        where c.account_id = a.id
          and c.provider_subscription_id = a.provider_subscription_id
          and c.provider_status = 'canceled'
        having max(c.canceled_at) is not null
          and (p_intent_created is null or p_intent_created > max(c.canceled_at))
      )
      when a.provider = 'mercadopago_pix' then exists (
        select 1 from xrmovi.pix_payment_intents i
        where i.account_id = a.id
          and i.provider_payment_id = substring(a.provider_subscription_id from '^pix:([0-9]+)$')
          and i.status in ('paid', 'refunded', 'charged_back', 'expired', 'failed')
          and (p_intent_created is null or p_intent_created > greatest(i.created_at, i.paid_at))
      )
      else false
    end
  );
$function$;

revoke all on function xrmovi.billing_provider_replacement_allowed(uuid, timestamptz)
  from public, anon, authenticated, service_role;
