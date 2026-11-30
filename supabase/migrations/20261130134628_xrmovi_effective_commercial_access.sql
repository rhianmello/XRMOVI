-- Derive the effective product state without updating payment intents, provider
-- state, selected billing SKU, trial timestamps, or manual access grants.
create or replace function xrmovi.billing_account_access_decision(p_account uuid)
returns table (access_state text, access_ends_at timestamptz)
language sql
stable
security invoker
set search_path = ''
as $function$
  with evidence as (
    select a.paid_through, a.trial_end,
      exists (
        select 1 from xrmovi.client_access ca where ca.account_id = a.id and ca.blocked
      ) as blocked,
      a.status in ('active', 'canceled') and a.paid_through > now() and (
        (a.provider = 'mercadopago' and a.provider_subscription_id is not null and exists (
          select 1 from xrmovi.billing_ledger l where l.account_id = a.id and l.provider = 'mercadopago'
        )) or
        (a.provider = 'mercadopago_pix' and a.provider_subscription_id like 'pix:%' and exists (
          select 1 from xrmovi.pix_payment_intents i
          where i.account_id = a.id and i.status = 'paid'
            and 'pix:' || i.provider_payment_id = a.provider_subscription_id
        ))
      ) as verified_paid,
      a.status = 'trial' and a.trial_started_at is not null and a.trial_end > now() as valid_trial,
      (
        select max(g.valid_until) from xrmovi.manual_access_grants g
        where g.account_id = a.id and g.revoked_at is null and g.valid_until > now()
      ) as waiver_end
    from xrmovi.billing_accounts a where a.id = p_account
  )
  select
    case
      when e.blocked then 'blocked'
      when e.verified_paid then 'paid'
      when e.valid_trial then 'trial'
      when e.waiver_end is not null then 'exempt'
      else 'free'
    end,
    case
      when e.blocked then null::timestamptz
      when e.verified_paid then e.paid_through
      when e.valid_trial then e.trial_end
      else e.waiver_end
    end
  from evidence e;
$function$;

revoke all on function xrmovi.billing_account_access_decision(uuid)
  from public, anon, authenticated, service_role;

create or replace function xrmovi.billing_account_commercial_access(p_account uuid)
returns table (
  account_id uuid, tier_code text, access_state text, billing_status text, billing_plan_code text,
  classification text, access_ends_at timestamptz, company_limit integer, active_vehicle_limit integer,
  active_driver_limit integer, employee_limit integer, owner_limit integer, seat_limit integer,
  contract_limit integer
)
language sql
stable
security invoker
set search_path = ''
as $function$
  select a.id, tier.code, decision.access_state, a.status, a.plan_code,
    coalesce(label.classification, 'unclassified'), decision.access_ends_at,
    case when tier.code = 'pro' then least(tier.company_limit, plan.company_limit) else tier.company_limit end,
    case
      when decision.access_state = 'trial' then least(tier.active_vehicle_limit, 5)
      when tier.code = 'pro' then least(tier.active_vehicle_limit, plan.vehicle_limit)
      else tier.active_vehicle_limit
    end,
    tier.active_driver_limit, tier.employee_limit, tier.owner_limit,
    case when tier.code = 'pro' then plan.seat_limit when tier.code = 'free' then tier.owner_limit end,
    case when tier.code = 'pro' then plan.contract_limit when tier.code = 'free' then 0 end
  from xrmovi.billing_accounts a
  cross join lateral xrmovi.billing_account_access_decision(a.id) decision
  left join xrmovi.account_commercial_labels label on label.account_id = a.id
  left join xrmovi.plans plan on plan.code = a.plan_code
  left join xrmovi.entitlement_tiers tier on tier.code = case decision.access_state
    when 'blocked' then null
    when 'free' then 'free'
    else 'pro'
  end
  where a.id = p_account;
$function$;

revoke all on function xrmovi.billing_account_commercial_access(uuid)
  from public, anon, authenticated, service_role;

-- Existing QR, Storage and RPC callers keep the legacy paid-only predicate.
create or replace function xrmovi.company_is_paid(cid uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1 from xrmovi.account_companies ac
    cross join lateral xrmovi.billing_account_access_decision(ac.account_id) decision
    where ac.company_id = cid and decision.access_state in ('paid', 'trial', 'exempt')
  );
$function$;
