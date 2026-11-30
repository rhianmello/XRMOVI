-- plan_code is the billing quote. It does not activate a paid subscription.
create or replace function public.xrmovi_freemium_register(company_name text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  account xrmovi.billing_accounts%rowtype;
  company uuid;
  existing_company uuid;
  quoted_plan text;
  recovered boolean;
begin
  if actor is null or auth.jwt() ->> 'is_anonymous' = 'true' or not exists (
    select 1 from auth.users u where u.id = actor and u.email_confirmed_at is not null
  ) then
    raise exception 'Confirme seu e-mail e entre na conta para cadastrar a empresa.'
      using errcode = '42501';
  end if;

  if length(btrim(coalesce(company_name, ''))) not between 2 and 160 then
    raise exception 'Nome de empresa inválido.' using errcode = '22023';
  end if;

  -- Share the lock with legacy provisioning for the same owner.
  perform pg_advisory_xact_lock(hashtext(actor::text));
  select a.* into account from xrmovi.billing_accounts a
  where a.owner_id = actor order by a.created_at, a.id limit 1 for update;

  recovered := found;
  if recovered then
    if account.status <> 'pending' or account.provider_subscription_id is not null
      or account.paid_through is not null or account.trial_end is not null
      or account.trial_started_at is not null or account.trial_used_at is not null
      or exists (select 1 from xrmovi.billing_accounts a where a.owner_id = actor and a.id <> account.id)
      or exists (select 1 from xrmovi.billing_checkout_intents i where i.account_id = account.id)
      or exists (select 1 from xrmovi.pix_payment_intents i where i.account_id = account.id)
      or exists (select 1 from xrmovi.billing_ledger l where l.account_id = account.id)
      or exists (select 1 from xrmovi.client_access a where a.account_id = account.id and a.blocked)
      or exists (select 1 from xrmovi.manual_access_grants g where g.account_id = account.id) then
      raise exception 'Seu cadastro já existe. Abra Minha assinatura para consultar a conta.'
        using errcode = '23514';
    end if;

    select ac.company_id into existing_company from xrmovi.account_companies ac
    where ac.account_id = account.id order by ac.created_at, ac.company_id limit 1;
    if found then
      if account.plan_code = 'freemium_pro_5' and exists (
        select 1 from xrmovi.memberships m
        where m.company_id = existing_company and m.user_id = actor and m.role = 'owner'
      ) then
        return jsonb_build_object('company_id', existing_company, 'account_id', account.id,
          'tier', 'free', 'status', 'free', 'recovered', true);
      end if;

      raise exception 'Seu cadastro já possui uma empresa.' using errcode = '23514';
    end if;
  end if;

  quoted_plan := xrmovi.freemium_pro_quote(5) ->> 'code';
  if recovered then
    update xrmovi.billing_accounts a set plan_code = quoted_plan, updated_at = now() where a.id = account.id;
  else
    insert into xrmovi.billing_accounts (owner_id, plan_code, status)
      values (actor, quoted_plan, 'pending') returning * into account;
  end if;

  insert into xrmovi.companies (name) values (btrim(company_name)) returning id into company;
  insert into xrmovi.subscriptions (company_id, plan_code, status) values (company, quoted_plan, 'pending');
  insert into xrmovi.account_companies (account_id, company_id) values (account.id, company);
  insert into xrmovi.memberships (company_id, user_id, role) values (company, actor, 'owner');

  return jsonb_build_object('company_id', company, 'account_id', account.id,
    'tier', 'free', 'status', 'free', 'recovered', recovered);
end;
$function$;

revoke all on function public.xrmovi_freemium_register(text) from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_freemium_register(text) to authenticated;

-- The existing list shows fixed legacy plans, separate from exact-capacity quotes.
create or replace function public.xrmovi_list_plans()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $function$
  select coalesce(jsonb_agg(jsonb_build_object(
    'code', p.code, 'title', p.title, 'company_limit', p.company_limit,
    'contract_limit', p.contract_limit, 'vehicle_limit', p.vehicle_limit,
    'seat_limit', p.seat_limit, 'monthly_brl', p.monthly_brl
  ) order by p.monthly_brl nulls last), '[]'::jsonb)
  from xrmovi.plans p where p.active and p.code !~ '^(fleet_|freemium_pro_)[0-9]+$';
$function$;

-- Preserve the public signature and historical timestamps. Registration, pricing
-- and account state never authorize a second trial or perform a payment.
create or replace function public.xrmovi_start_trial(cid uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  account xrmovi.billing_accounts%rowtype;
  started timestamptz;
  expiration timestamptz;
  trial_hours constant integer := 168;
  trial_vehicle_limit integer;
begin
  if actor is null or auth.jwt() ->> 'is_anonymous' = 'true' then
    raise exception 'Faça login para experimentar o XRMOVI.' using errcode = '42501';
  end if;

  perform pg_advisory_xact_lock(hashtext(actor::text));
  select a.* into account from xrmovi.billing_accounts a
    join xrmovi.account_companies ac on ac.account_id = a.id
  where ac.company_id = cid and a.owner_id = actor for update of a;
  if not found then
    raise exception 'Somente o titular da conta pode iniciar o teste.' using errcode = '42501';
  end if;

  if account.status <> 'pending' or account.trial_started_at is not null or account.trial_used_at is not null
    or account.trial_end is not null or account.paid_through is not null or account.provider_subscription_id is not null
    or exists (
      select 1 from xrmovi.billing_accounts a where a.owner_id = actor and a.id <> account.id
        and (a.trial_used_at is not null or a.trial_started_at is not null or a.trial_end is not null)
    )
    or exists (select 1 from xrmovi.billing_ledger l where l.account_id = account.id)
    or exists (select 1 from xrmovi.billing_checkout_intents i
      where i.account_id = account.id and i.status in ('created', 'pending', 'paid'))
    or exists (select 1 from xrmovi.pix_payment_intents i
      where i.account_id = account.id and i.status in ('created', 'pending', 'paid'))
    or not exists (select 1 from xrmovi.billing_account_access_decision(account.id) a where a.access_state = 'free')
  then
    raise exception 'O teste não está disponível para esta conta. Consulte Minha assinatura.'
      using errcode = '23514';
  end if;

  started := clock_timestamp();
  expiration := started + make_interval(hours => trial_hours);
  update xrmovi.billing_accounts set status = 'trial', trial_started_at = started,
    trial_used_at = started, trial_end = expiration, updated_at = started where id = account.id;
  update xrmovi.subscriptions s set status = 'trial', trial_end = expiration, updated_at = started
    where exists (select 1 from xrmovi.account_companies ac where ac.account_id = account.id and ac.company_id = s.company_id);

  select a.active_vehicle_limit into strict trial_vehicle_limit
  from xrmovi.billing_account_commercial_access(account.id) a;
  return jsonb_build_object('status', 'trial', 'trial_started_at', started,
    'trial_expires_at', expiration, 'server_now', started, 'vehicle_limit', trial_vehicle_limit,
    'trial_duration_days', trial_hours / 24);
end;
$function$;

revoke all on function public.xrmovi_start_trial(uuid) from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_start_trial(uuid) to authenticated;
