create or replace function public.xrmovi_subscription_history(cid uuid, p_offset integer default 0)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare
  account xrmovi.billing_accounts%rowtype;
  events jsonb;
begin
  if p_offset is null or p_offset < 0 then
    raise exception 'Página inválida.' using errcode = '22023';
  end if;

  select a.* into account
  from xrmovi.billing_accounts a
  join xrmovi.account_companies ac on ac.account_id = a.id
  join xrmovi.memberships m on m.company_id = ac.company_id and m.user_id = a.owner_id
  where ac.company_id = cid and a.owner_id = auth.uid() and m.role = 'owner'
    and xrmovi.staff_credentials_ready(m.user_id);
  if not found then
    raise exception 'Somente o titular da assinatura pode consultar seu histórico.' using errcode = '42501';
  end if;

  with history as (
    select l.confirmed_at as occurred_at, 'card_confirmed'::text as kind, l.amount_brl, l.id::text as ordering_key
    from xrmovi.billing_ledger l where l.account_id = account.id and l.provider = 'mercadopago'
    union all
    select p.paid_at, 'pix_confirmed', p.amount_brl, p.id::text
    from xrmovi.pix_payment_intents p
    where p.account_id = account.id and p.paid_at is not null and p.status in ('paid','refunded','charged_back')
      and not exists (
        select from xrmovi.billing_ledger l
        where l.account_id = p.account_id and l.provider_payment_id = p.provider_payment_id
      )
    union all
    select p.updated_at, 'pix_' || p.status, p.amount_brl, p.id::text
    from xrmovi.pix_payment_intents p
    where p.account_id = account.id and p.paid_at is not null and p.status in ('refunded','charged_back')
    union all
    select c.canceled_at, 'recurring_canceled', null, c.provider_subscription_id
    from xrmovi.billing_cancellations c where c.account_id = account.id
    union all
    select account.trial_started_at, 'trial_started', null, '' where account.trial_started_at is not null
    union all
    select account.trial_end, 'trial_ended', null, ''
    where account.trial_started_at is not null and account.trial_end <= now()
  ), windowed as (
    select occurred_at, kind, amount_brl, ordering_key
    from history order by occurred_at desc, kind, ordering_key
    limit 21 offset p_offset
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'occurred_at',occurred_at,'kind',kind,'amount_brl',amount_brl
  ) order by occurred_at desc,kind,ordering_key),'[]'::jsonb)
  into events from windowed;

  return jsonb_build_object('events',events - 20,'has_more',jsonb_array_length(events) > 20);
end;
$function$;

revoke all on function public.xrmovi_subscription_history(uuid,integer) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_subscription_history(uuid,integer) to authenticated;
