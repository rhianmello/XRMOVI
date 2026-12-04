-- Compare consecutive snapshots inside the release window.
-- Stable field projections survive additive schema changes. Investigate differences
-- using authorized internal records and retain any legitimate intervening writes.
begin transaction isolation level repeatable read read only;
set local timezone = 'UTC';

with source(category, key, payload) as (
  select 'accounts',a.id::text,jsonb_build_array(a.owner_id,a.plan_code,a.status,a.provider,
    a.provider_subscription_id,a.paid_through,a.trial_end)
  from xrmovi.billing_accounts a
  union all
  select 'subscriptions',s.company_id::text,jsonb_build_array(s.plan_code,s.status,s.paid_through,
    s.provider_subscription_id,s.trial_end)
  from xrmovi.subscriptions s
  union all
  select 'company_links',ac.company_id::text,jsonb_build_array(ac.account_id)
  from xrmovi.account_companies ac
  union all
  select 'user_links',m.company_id::text||'/'||m.user_id,jsonb_build_array(m.role)
  from xrmovi.memberships m
  union all
  select 'legacy_prices',p.code,jsonb_build_array(p.monthly_brl,p.vehicle_limit,p.company_limit,p.seat_limit)
  from xrmovi.plans p where p.code !~ '^freemium_pro_[0-9]+$'
  union all
  select 'card_payments',l.id::text,jsonb_build_array(l.account_id,l.checkout_id,l.provider,
    l.provider_payment_id,l.amount_brl,l.confirmed_at)
  from xrmovi.billing_ledger l
  union all
  select 'pix_intents',p.id::text,jsonb_build_array(p.account_id,p.company_id,p.plan_code,
    p.provider_payment_id,p.status,p.amount_brl,p.paid_at)
  from xrmovi.pix_payment_intents p
  union all
  select 'vehicles',v.id::text,jsonb_build_array(v.company_id,v.plate,v.model,v.status,
    v.odometer_value,v.contract_id,v.driver_id)
  from xrmovi.vehicles v
  union all
  select 'drivers',d.id::text,jsonb_build_array(d.company_id,d.name,d.active,d.revision)
  from xrmovi.drivers d
  union all
  select 'fuel_history',f.id::text,jsonb_build_array(f.company_id,f.vehicle_id,f.fueled_on,f.liters,
    f.total_cost,f.odometer,f.revision)
  from xrmovi.fuel_entries f
  union all
  select 'maintenance_history',m.id::text,jsonb_build_array(m.company_id,m.vehicle_id,m.status,
    m.completed_at,m.estimated_cost,m.actual_cost,m.revision)
  from xrmovi.maintenance_tasks m
), categories(category) as (
  values ('accounts'),('subscriptions'),('company_links'),('user_links'),('legacy_prices'),
    ('card_payments'),('pix_intents'),('vehicles'),('drivers'),('fuel_history'),('maintenance_history')
)
select c.category,count(s.key) as row_count,
  encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(s.key,s.payload) order by s.key)
    filter(where s.key is not null),'[]'::jsonb)::text,'UTF8')),'hex') as fingerprint
from categories c
left join source s using(category)
group by c.category
order by c.category;

rollback;
