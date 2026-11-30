-- Free operating selections are separate from the records' administrative state.
-- Inactive resources and the Pro history stay in their existing tables.
create table if not exists xrmovi.free_capacity_selections (
  account_id uuid primary key,
  company_id uuid not null,
  vehicle_ids uuid[] not null default '{}'::uuid[],
  driver_ids uuid[] not null default '{}'::uuid[],
  selected_by uuid not null,
  selected_at timestamptz not null default now(),
  foreign key (account_id, company_id) references xrmovi.account_companies (account_id, company_id)
    on delete cascade
);

alter table xrmovi.free_capacity_selections enable row level security;
revoke all on table xrmovi.free_capacity_selections from public, anon, authenticated, service_role;

create or replace function public.xrmovi_free_capacity_select(
  p_company uuid, p_vehicle_ids uuid[], p_driver_ids uuid[]
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  billing_id uuid;
  access record;
  selected_vehicles uuid[];
  selected_drivers uuid[];
  selection xrmovi.free_capacity_selections%rowtype;
begin
  if actor is null or auth.jwt() ->> 'is_anonymous' = 'true' then
    raise exception 'Entre na conta para selecionar os registros ativos.' using errcode = '42501';
  end if;

  select a.id into billing_id
  from xrmovi.billing_accounts a
  join xrmovi.account_companies ac on ac.account_id = a.id
  where ac.company_id = p_company and a.owner_id = actor and exists (
    select 1 from xrmovi.memberships m
    where m.company_id = p_company and m.user_id = actor and m.role = 'owner'
  ) for update of a;
  if not found then
    raise exception 'Somente o proprietário da empresa pode alterar esta seleção.' using errcode = '42501';
  end if;

  select * into strict access from xrmovi.billing_account_commercial_access(billing_id);
  if access.access_state = 'blocked' then
    raise exception 'Acesso administrativo bloqueado.' using errcode = '42501';
  end if;
  if access.tier_code is distinct from 'free' then
    raise exception 'Esta seleção está disponível para o plano Free.' using errcode = '23514';
  end if;

  if p_vehicle_ids is null or p_driver_ids is null then
    raise exception 'Informe as listas de veículos e motoristas a manter ativos.' using errcode = '22023';
  end if;
  if cardinality(p_vehicle_ids) > access.active_vehicle_limit
    or cardinality(p_driver_ids) > access.active_driver_limit then
    raise exception 'Selecione até % veículos e % motoristas.', access.active_vehicle_limit, access.active_driver_limit
      using errcode = '23514';
  end if;

  select coalesce(array_agg(v.id order by v.id), '{}'::uuid[]) into selected_vehicles
    from xrmovi.vehicles v where v.company_id = p_company and v.status <> 'Inativo'
      and v.id = any(p_vehicle_ids);
  select coalesce(array_agg(d.id order by d.id), '{}'::uuid[]) into selected_drivers
    from xrmovi.drivers d where d.company_id = p_company and d.active
      and d.id = any(p_driver_ids);
  if cardinality(selected_vehicles) <> cardinality(p_vehicle_ids)
    or cardinality(selected_drivers) <> cardinality(p_driver_ids) then
    raise exception 'Selecione registros ativos únicos desta empresa.' using errcode = '22023';
  end if;

  insert into xrmovi.free_capacity_selections as s
    (account_id, company_id, vehicle_ids, driver_ids, selected_by)
  values (billing_id, p_company, selected_vehicles, selected_drivers, actor)
  on conflict (account_id) do update set company_id = excluded.company_id,
    vehicle_ids = excluded.vehicle_ids, driver_ids = excluded.driver_ids,
    selected_by = excluded.selected_by, selected_at = now()
  where (s.company_id, s.vehicle_ids, s.driver_ids, s.selected_by) is distinct from
    (excluded.company_id, excluded.vehicle_ids, excluded.driver_ids, excluded.selected_by)
  returning * into selection;
  if not found then
    select * into strict selection from xrmovi.free_capacity_selections s where s.account_id = billing_id;
  end if;

  return jsonb_build_object('company_id', selection.company_id, 'vehicle_ids', selection.vehicle_ids,
    'driver_ids', selection.driver_ids, 'selected_at', selection.selected_at);
end;
$function$;

revoke all on function public.xrmovi_free_capacity_select(uuid, uuid[], uuid[])
  from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_free_capacity_select(uuid, uuid[], uuid[]) to authenticated;
