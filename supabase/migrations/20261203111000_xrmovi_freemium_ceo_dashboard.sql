create table if not exists xrmovi.product_activity_daily (
  company_id uuid not null references xrmovi.companies(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  activity_day date not null,
  primary key (company_id,user_id,activity_day)
);
create index if not exists product_activity_daily_day_idx on xrmovi.product_activity_daily(activity_day);
alter table xrmovi.product_activity_daily enable row level security;
revoke all on xrmovi.product_activity_daily from public,anon,authenticated,service_role;

create table if not exists xrmovi.free_upgrade_demand_daily (
  company_id uuid not null references xrmovi.companies(id) on delete cascade,
  feature text not null check (feature in ('financial','alerts','documents','staff','qr','vehicles','drivers')),
  activity_day date not null,
  primary key (company_id,feature,activity_day)
);
create index if not exists free_upgrade_demand_daily_day_idx on xrmovi.free_upgrade_demand_daily(activity_day);
alter table xrmovi.free_upgrade_demand_daily enable row level security;
revoke all on xrmovi.free_upgrade_demand_daily from public,anon,authenticated,service_role;

create table if not exists xrmovi.free_account_acquisition (
  account_id uuid primary key references xrmovi.billing_accounts(id) on delete cascade,
  registered_at timestamptz not null default now()
);
alter table xrmovi.free_account_acquisition enable row level security;
revoke all on xrmovi.free_account_acquisition from public,anon,authenticated,service_role;

do $migration$
begin
  if to_regprocedure('xrmovi.xrmovi_freemium_register(text)') is null then
    alter function public.xrmovi_freemium_register(text) set schema xrmovi;
  end if;
end;
$migration$;

revoke all on function xrmovi.xrmovi_freemium_register(text) from public,anon,authenticated,service_role;
create or replace function public.xrmovi_freemium_register(company_name text)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  registered jsonb;
begin
  registered := xrmovi.xrmovi_freemium_register(company_name);
  insert into xrmovi.free_account_acquisition(account_id)
    values ((registered->>'account_id')::uuid) on conflict do nothing;
  return registered;
end;
$function$;
revoke all on function public.xrmovi_freemium_register(text) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_freemium_register(text) to authenticated;

create or replace function public.xrmovi_record_product_activity(cid uuid,p_feature text default null)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  local_day date := (now() at time zone 'America/Sao_Paulo')::date;
begin
  if actor is null or exists(select from xrmovi.platform_admins where user_id=actor)
    or not xrmovi.staff_actor_has_permission(cid,actor,'overview','view') then
    return false;
  end if;
  if p_feature is null then
    insert into xrmovi.product_activity_daily values (cid,actor,local_day) on conflict do nothing;
    return found;
  end if;
  if p_feature not in ('financial','alerts','documents','staff','qr','vehicles','drivers')
    or not exists (
      select from xrmovi.memberships m
      join xrmovi.account_companies ac on ac.company_id=m.company_id
      cross join lateral xrmovi.billing_account_commercial_access(ac.account_id) state
      where m.company_id=cid and m.user_id=actor and m.role='owner' and state.tier_code='free'
    ) then
    return false;
  end if;
  insert into xrmovi.free_upgrade_demand_daily values (cid,p_feature,local_day) on conflict do nothing;
  return found;
end;
$function$;

create or replace function public.xrmovi_admin_freemium_overview(
  p_days integer default 30,p_tier text default null,p_state text default null,
  p_classification text default null,p_company uuid default null,p_recent integer default null
) returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare
  local_day date := (now() at time zone 'America/Sao_Paulo')::date;
  since_day date;
  since_at timestamptz;
begin
  if not exists (select from xrmovi.platform_admins where user_id=auth.uid()) then
    raise exception 'Acesso restrito ao administrador.' using errcode='42501';
  end if;
  if p_days is null or p_days not in (7,30,90)
    or (p_recent is not null and p_recent not in (1,7,30))
    or (p_tier is not null and p_tier not in ('free','pro'))
    or (p_state is not null and p_state not in ('free','trial','paid','exempt','blocked','canceled','delinquent'))
    or (p_classification is not null and p_classification not in ('external','internal','homologation','unclassified')) then
    raise exception 'Filtro inválido.' using errcode='22023';
  end if;
  since_day := local_day - (p_days-1);
  since_at := since_day::timestamp at time zone 'America/Sao_Paulo';

  return (
    with accounts as materialized (
      select a.id,a.owner_id,a.created_at,a.trial_started_at,a.trial_end,a.status,a.provider,a.paid_through,
        s.tier_code,s.access_state,s.classification,p.monthly_brl,
        case when s.access_state='blocked' then 'blocked'
          when a.status='canceled' then 'canceled'
          when s.access_state='free' and (a.status='past_due' or (a.status='active' and a.paid_through<=now()))
            then 'delinquent'
          else s.access_state end as commercial_status
      from xrmovi.billing_accounts a
      cross join lateral xrmovi.billing_account_commercial_access(a.id) s
      join xrmovi.plans p on p.code=a.plan_code
    ), eligible as materialized (
      select a.* from accounts a
      where (p_tier is null or a.tier_code=p_tier)
        and (p_state is null or a.commercial_status=p_state)
        and (p_classification is null or a.classification=p_classification)
        and (p_company is null or exists (
          select from xrmovi.account_companies ac where ac.account_id=a.id and ac.company_id=p_company
        ))
        and (p_recent is null or exists (
          select from xrmovi.account_companies ac
          join xrmovi.product_activity_daily d on d.company_id=ac.company_id
          where ac.account_id=a.id and (p_company is null or ac.company_id=p_company)
            and d.activity_day between local_day-(p_recent-1) and local_day
        ))
    ), companies as materialized (
      select ac.company_id,a.access_state from eligible a
      join xrmovi.account_companies ac on ac.account_id=a.id
      where p_company is null or p_company=ac.company_id
    ), activity as (
      select count(distinct d.user_id) filter (where d.activity_day=local_day) as daily,
        count(distinct d.user_id) filter (where d.activity_day>=local_day-6) as weekly,
        count(distinct d.user_id) as monthly
      from companies c join xrmovi.product_activity_daily d using (company_id)
      where d.activity_day between local_day-29 and local_day
    ), people as (
      select count(distinct u.id) as registrations from auth.users u
      where u.created_at>=since_at
        and not exists(select from xrmovi.platform_admins admin where admin.user_id=u.id)
        and (
          exists(select from eligible a where a.owner_id=u.id)
          or (p_tier is null and p_state is null and p_classification is null and p_company is null and p_recent is null
              and u.raw_user_meta_data->>'signup_product'='xrmovi'
              and not (coalesce(u.raw_app_meta_data,'{}'::jsonb) ? 'xrmovi_staff_managed_company_id')
              and not exists(select from accounts a where a.owner_id=u.id))
        )
    ), revenue as (
      select count(*) filter (where classification='external' and access_state='paid') as customers,
        coalesce(sum(monthly_brl) filter (
          where classification='external' and access_state='paid' and status='active' and provider='mercadopago'
        ),0) as recurring
      from eligible
    ), period_receipts as (
      select l.account_id,l.amount_brl from xrmovi.billing_ledger l
      join eligible a on a.id=l.account_id and a.classification='external'
      where l.provider='mercadopago' and l.confirmed_at>=since_at
      union all
      select p.account_id,p.amount_brl from xrmovi.pix_payment_intents p
      join eligible a on a.id=p.account_id and a.classification='external'
      where p.status='paid' and p.paid_at>=since_at
        and not exists(select from xrmovi.billing_ledger l
          where l.account_id=p.account_id and l.provider_payment_id=p.provider_payment_id)
    ), paid_in_period as (
      select account_id,sum(amount_brl) as amount_brl from period_receipts group by account_id
    ), cohort as (
      select count(*) as registered,count(p.account_id) as converted from eligible a
      join xrmovi.free_account_acquisition acquired on acquired.account_id=a.id
      left join paid_in_period p on p.account_id=a.id
      where acquired.registered_at>=since_at and a.classification='external'
    ), funnel_accounts as materialized (
      select a.id,acquired.registered_at from eligible a
      join xrmovi.free_account_acquisition acquired on acquired.account_id=a.id
      where acquired.registered_at between since_at and now()
        and (p_classification is not null or a.classification in ('external','unclassified'))
    ), funnel_attempts as (
      select a.id,
        i.status in ('created','pending') as awaiting,
        exists(select from xrmovi.billing_ledger l where l.checkout_id=i.id and l.account_id=a.id
          and l.provider='mercadopago' and l.confirmed_at between i.created_at and now()) as confirmed
      from funnel_accounts a join xrmovi.billing_checkout_intents i on i.account_id=a.id
      where i.provider='mercadopago' and i.created_at between a.registered_at and now()
      union all
      select a.id,p.status in ('created','pending'),
        p.status='paid' and p.paid_at is not null and p.paid_at between p.created_at and now()
      from funnel_accounts a join xrmovi.pix_payment_intents p on p.account_id=a.id
      where p.created_at between a.registered_at and now()
    ), funnel_progress as (
      select id,bool_or(awaiting) as awaiting,bool_or(confirmed) as confirmed
      from funnel_attempts group by id
    ), funnel as (
      select jsonb_build_object(
        'free_created',count(*),
        'no_checkout',count(*) filter (where p.id is null),
        'checkout_started',count(p.id),
        'awaiting_payment',count(*) filter (where p.awaiting and not p.confirmed),
        'closed_without_payment',count(*) filter (where p.id is not null and not p.confirmed and not p.awaiting),
        'confirmed_payment',count(*) filter (where p.confirmed)
      ) as overview
      from funnel_accounts a left join funnel_progress p using (id)
    ), cancellations as (
      select count(distinct c.account_id) as canceled,
        count(distinct c.account_id) filter (where paid.account_id is not null) as canceled_payers
      from xrmovi.billing_cancellations c
      join eligible a on a.id=c.account_id and a.classification='external'
      left join paid_in_period paid on paid.account_id=c.account_id
      where c.canceled_at>=since_at
    ), demand as (
      select d.feature,count(distinct d.company_id) as companies
      from companies c join xrmovi.free_upgrade_demand_daily d using (company_id)
      where d.activity_day between since_day and local_day group by d.feature
    )
    select jsonb_build_object(
      'registered_people',(select registrations from people),
      'accounts',count(*),'free',count(*) filter (where tier_code='free'),
      'pro',count(*) filter (where tier_code='pro'),'trials',count(*) filter (where access_state='trial'),
      'ended_trials',count(*) filter (where trial_started_at is not null and trial_end between since_at and now()),
      'customers',(select customers from revenue),'canceled',count(*) filter (where commercial_status='canceled'),
      'delinquent',count(*) filter (where commercial_status='delinquent'),
      'blocked',count(*) filter (where commercial_status='blocked'),
      'active_companies',(select count(*) from companies where access_state<>'blocked'),
      'active_daily',(select daily from activity),'active_weekly',(select weekly from activity),'active_monthly',(select monthly from activity),
      'mrr',(select recurring from revenue),
      'average_revenue',(select round(avg(amount_brl),2) from paid_in_period),
      'conversion_rate',(select round(100.0*converted/nullif(registered,0),2) from cohort),
      'funnel',(select overview from funnel),
      'cancellations_in_period',(select canceled from cancellations),
      'cancellation_rate',(select round(100.0*canceled_payers/nullif((select count(*) from paid_in_period),0),2) from cancellations),
      'linked_employees',(select count(distinct s.user_id) from companies c join xrmovi.staff_members s using(company_id)
        where s.status in ('active','blocked')),
      'demand',coalesce((select jsonb_agg(to_jsonb(d) order by d.companies desc,d.feature) from demand d),'[]'::jsonb)
    ) from eligible
  );
end;
$function$;

revoke all on function public.xrmovi_record_product_activity(uuid,text),
  public.xrmovi_admin_freemium_overview(integer,text,text,text,uuid,integer) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_record_product_activity(uuid,text),
  public.xrmovi_admin_freemium_overview(integer,text,text,text,uuid,integer) to authenticated;
