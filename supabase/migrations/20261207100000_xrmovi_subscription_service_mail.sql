create table if not exists xrmovi.subscription_mail_start (
  singleton boolean primary key default true check (singleton),
  activated_at timestamptz not null default now()
);
insert into xrmovi.subscription_mail_start default values on conflict do nothing;

create table if not exists xrmovi.subscription_mail (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null references xrmovi.billing_accounts(id) on delete cascade,
  event_key text not null unique,
  kind text not null check (kind in ('trial_started','trial_ended','payment','returned_free')),
  occurred_at timestamptz not null,
  available_at timestamptz not null default now(),
  attempts integer not null default 0,
  lease uuid,
  recipient_hash bytea,
  sent_at timestamptz
);
create index if not exists subscription_mail_ready_idx on xrmovi.subscription_mail(available_at,occurred_at) where sent_at is null;
alter table xrmovi.subscription_mail_start enable row level security;
alter table xrmovi.subscription_mail enable row level security;
revoke all on xrmovi.subscription_mail_start,xrmovi.subscription_mail from public,anon,authenticated,service_role;

create or replace function public.xrmovi_subscription_mail_claim(p_limit integer default 3)
returns table(id uuid,lease uuid,kind text,email text)
language plpgsql security definer set search_path = ''
as $function$
declare
  earliest timestamptz;
begin
  if auth.jwt()->>'role' is distinct from 'service_role' then
    raise exception 'Acesso restrito.' using errcode='42501';
  end if;
  select greatest(activated_at,now()-interval '23 hours') into strict earliest from xrmovi.subscription_mail_start;

  -- The worker observes committed facts. The payment RPCs and their transactions are unchanged.
  insert into xrmovi.subscription_mail(account_id,event_key,kind,occurred_at)
  select candidates.account_id,candidates.event_key,candidates.kind,candidates.occurred_at
  from (
    select a.id as account_id,'trial-start:'||a.id as event_key,'trial_started'::text as kind,a.trial_started_at as occurred_at
    from xrmovi.billing_accounts a
    where a.trial_started_at between earliest and now()
      and a.trial_end>now() and a.status='trial'
    union all
    select a.id,'trial-end:'||a.id,'trial_ended',a.trial_end
    from xrmovi.billing_accounts a
    cross join lateral xrmovi.billing_account_access_decision(a.id) d
    where a.trial_started_at is not null and a.trial_end between earliest and now()
      and d.access_state='free' and a.paid_through is null
    union all
    select l.account_id,'card-payment:'||coalesce('provider:'||l.provider_payment_id,'ledger:'||l.id),'payment',l.confirmed_at
    from xrmovi.billing_ledger l
    where l.provider='mercadopago' and l.confirmed_at between earliest and now()
    union all
    select p.account_id,'pix-payment:'||p.id,'payment',p.paid_at
    from xrmovi.pix_payment_intents p
    where p.status='paid' and p.paid_at between earliest and now()
      and not exists(select from xrmovi.billing_ledger l where l.account_id=p.account_id
        and l.provider='mercadopago' and l.provider_payment_id=p.provider_payment_id)
    union all
    select a.id,'paid-end:'||a.id||':'||extract(epoch from a.paid_through),'returned_free',a.paid_through
    from xrmovi.billing_accounts a
    cross join lateral xrmovi.billing_account_access_decision(a.id) d
    where a.paid_through between earliest and now() and d.access_state='free'
      and (exists(select from xrmovi.billing_ledger l where l.account_id=a.id and l.provider='mercadopago')
        or exists(select from xrmovi.pix_payment_intents p where p.account_id=a.id and p.paid_at is not null))
  ) candidates
  on conflict(event_key) do nothing;

  return query
    with recipients as (
      select m.id,u.email,sha256(convert_to(u.email,'UTF8')) as address_hash
      from xrmovi.subscription_mail m
      join xrmovi.billing_accounts a on a.id=m.account_id
      join auth.users u on u.id=a.owner_id
      cross join lateral xrmovi.billing_account_access_decision(a.id) decision
      where m.sent_at is null and m.attempts<5 and m.available_at<=now()
        and m.occurred_at>=earliest
        and u.email_confirmed_at is not null and coalesce(u.email,'')<>''
        and (m.recipient_hash is null or m.recipient_hash=sha256(convert_to(u.email,'UTF8')))
        and (m.kind='payment' or (m.kind='trial_started' and decision.access_state='trial')
          or (m.kind in ('trial_ended','returned_free') and decision.access_state='free'))
      order by m.occurred_at,m.id
      limit least(greatest(coalesce(p_limit,3),1),3)
      for update of m skip locked
    )
    update xrmovi.subscription_mail m
    set attempts=m.attempts+1,lease=gen_random_uuid(),recipient_hash=r.address_hash,
      available_at=now()+interval '10 minutes'
    from recipients r where m.id=r.id
    returning m.id,m.lease,m.kind,r.email;
end;
$function$;

create or replace function public.xrmovi_subscription_mail_finish(p_id uuid,p_lease uuid,p_sent boolean)
returns boolean language plpgsql security definer set search_path = ''
as $function$
begin
  if auth.jwt()->>'role' is distinct from 'service_role' then
    raise exception 'Acesso restrito.' using errcode='42501';
  end if;
  update xrmovi.subscription_mail m
  set sent_at=case when p_sent then now() else m.sent_at end,lease=null
  where m.id=p_id and m.lease=p_lease and m.sent_at is null
    and m.available_at>now() and p_sent is not null;
  return found;
end;
$function$;

revoke all on function public.xrmovi_subscription_mail_claim(integer),
  public.xrmovi_subscription_mail_finish(uuid,uuid,boolean) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_subscription_mail_claim(integer),
  public.xrmovi_subscription_mail_finish(uuid,uuid,boolean) to service_role;
