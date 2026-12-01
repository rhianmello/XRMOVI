create or replace function public.xrmovi_access_status(cid uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  membership_role text;
  staff_status text;
  owner_view boolean;
  admin_user boolean;
  account xrmovi.billing_accounts%rowtype;
  commercial record;
  effective_state text;
  selection xrmovi.free_capacity_selections%rowtype;
  company_ids uuid[];
  active_companies bigint;
  stored_vehicles bigint;
  active_vehicles bigint;
  stored_drivers bigint;
  active_drivers bigint;
  member_count bigint;
  operational boolean;
  limits jsonb;
  used jsonb;
begin
  if actor is null or auth.jwt()->>'is_anonymous' = 'true' or not xrmovi.staff_credentials_ready(actor) then
    raise exception 'A sessão precisa estar autorizada para acessar esta conta.' using errcode = '42501';
  end if;
  select m.role,s.status into membership_role,staff_status from xrmovi.memberships m
  left join xrmovi.staff_members s using(company_id,user_id)
  where m.company_id=cid and m.user_id=actor;
  if not found then
    raise exception 'Conta não autorizada.' using errcode = '42501';
  end if;
  select a.* into account from xrmovi.billing_accounts a
    join xrmovi.account_companies ac on ac.account_id=a.id where ac.company_id=cid;
  if not found then
    raise exception 'Conta não autorizada.' using errcode = '42501';
  end if;
  select * into strict commercial from xrmovi.billing_account_commercial_access(account.id);
  owner_view := membership_role='owner' and account.owner_id=actor;
  admin_user := exists(select from xrmovi.platform_admins pa where pa.user_id=actor);
  effective_state := case
    when commercial.access_state='blocked' or staff_status='blocked' then 'blocked'
    when not owner_view and (staff_status is distinct from 'active'
      or not xrmovi.tier_entitles(commercial.tier_code,'employees')) then 'suspended'
    else commercial.access_state end;
  operational := effective_state not in ('blocked','suspended');

  if owner_view and operational then
    select array_agg(ac.company_id) into company_ids from xrmovi.account_companies ac where ac.account_id=account.id;
    if commercial.tier_code='free' then
      select * into selection from xrmovi.free_capacity_selections s where s.account_id=account.id;
    end if;
    active_companies := case when selection.company_id is not null then 1 else cardinality(company_ids) end;
    select count(*),count(*) filter (where v.status <> 'Inativo'
      and (selection.company_id is null or (v.company_id=selection.company_id and v.id=any(selection.vehicle_ids))))
      into stored_vehicles,active_vehicles from xrmovi.vehicles v where v.company_id=any(company_ids);
    select count(*),count(*) filter (where d.active
      and (selection.company_id is null or (d.company_id=selection.company_id and d.id=any(selection.driver_ids))))
      into stored_drivers,active_drivers from xrmovi.drivers d where d.company_id=any(company_ids);
    select count(distinct m.user_id) into member_count from xrmovi.memberships m
      where m.company_id=any(company_ids) and m.user_id<>actor and m.role<>'owner';
    limits := jsonb_build_object('companies',commercial.company_limit,'vehicles',commercial.active_vehicle_limit,
      'drivers',commercial.active_driver_limit,
      'employees',case when commercial.seat_limit is null then commercial.employee_limit
        else least(commercial.employee_limit,commercial.seat_limit-commercial.owner_limit) end,
      'seats',commercial.seat_limit);
    used := jsonb_build_object('companies',active_companies,
      'vehicles',case when commercial.tier_code='free' then active_vehicles else stored_vehicles end,
      'drivers',active_drivers,'employees',case when commercial.tier_code='free' then 0 else member_count end,
      'stored_companies',cardinality(company_ids),'stored_vehicles',stored_vehicles,'stored_drivers',stored_drivers,
      'linked_employees',member_count);
  end if;

  return jsonb_build_object(
    'allowed',operational,'admin',admin_user,'access_state',effective_state,
    'tier',case when operational then commercial.tier_code end,
    'status',case when not operational then effective_state when owner_view then account.status else effective_state end,
    'plan',case when owner_view then account.plan_code end,
    'paid_through',case when owner_view then account.paid_through end,
    'trial_end',case when owner_view then account.trial_end end,
    'trial_used',case when owner_view then num_nonnulls(account.trial_used_at,account.trial_started_at,account.trial_end)>0 end,
    'access_ends_at',case when owner_view and operational then commercial.access_ends_at end,
    'server_now',now(),'billing_required',false,'can_manage_billing',owner_view,
    'limits',limits,'usage',used,
    'selection_required',owner_view and effective_state='free' and selection.company_id is null
      and (active_companies>commercial.company_limit or active_vehicles>commercial.active_vehicle_limit
        or active_drivers>commercial.active_driver_limit),
    'free_selection',case when selection.company_id is not null then
      jsonb_build_object('company_id',selection.company_id,'vehicle_ids',selection.vehicle_ids,'driver_ids',selection.driver_ids) end,
    'message',case effective_state when 'blocked' then 'Acesso empresarial bloqueado.'
      when 'suspended' then 'O vínculo com a empresa está suspenso.'
      when 'free' then 'Acesso gratuito liberado.' else 'Acesso liberado.' end
  );
end;
$function$;

revoke all on function public.xrmovi_access_status(uuid) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_access_status(uuid) to authenticated;
