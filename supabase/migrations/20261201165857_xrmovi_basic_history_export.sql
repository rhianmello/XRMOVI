create or replace function public.xrmovi_basic_history(
  cid uuid, p_from date default null, p_to date default null,
  p_kind text default null, p_vehicle uuid default null,
  p_before date default null, p_before_kind text default null, p_before_id uuid default null,
  p_limit integer default 100, p_export boolean default false
)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  grants text[];
  items jsonb;
begin
  if not xrmovi.staff_actor_has_permission(
    cid,actor,case when p_export then 'simple_export' else 'history' end,
    case when p_export then 'export' else 'view' end
  ) then
    raise exception 'Você não tem permissão para consultar ou exportar este histórico.' using errcode = '42501';
  end if;
  if (p_from is not null and p_to is not null and p_from > p_to)
    or (p_kind is not null and p_kind not in ('fuel','maintenance','expenses','mileage','oil','fines'))
    or num_nonnulls(p_before,p_before_kind,p_before_id) not in (0,3)
    or (p_before_kind is not null and p_before_kind not in ('fuel','maintenance','expenses','mileage','oil','fines'))
    or p_limit is null or p_limit not between 1 and 200 then
    raise exception 'Verifique as datas, os filtros e a página do histórico.' using errcode = '22023';
  end if;

  select coalesce(array_agg(module),'{}') into grants
  from xrmovi.staff_permission_catalog
  where operation = 'view' and module in ('fuel','maintenance','expenses','mileage','oil','fines')
    and (p_kind is null or module = p_kind)
    and xrmovi.staff_actor_has_permission(cid,actor,module,'view');

  with activity(kind,event_date,id,vehicle_id,description,amount,meter,units,status,notes) as (
    select 'fuel',f.fueled_on,f.id,f.vehicle_id,coalesce(f.station,'Abastecimento'),
      f.total_cost,f.odometer,f.liters,null::text,f.notes
    from xrmovi.fuel_entries f where f.company_id=cid and 'fuel'=any(grants)
    union all
    select 'maintenance',coalesce((m.completed_at at time zone 'America/Sao_Paulo')::date,
      (m.created_at at time zone 'America/Sao_Paulo')::date,m.due_date),m.id,m.vehicle_id,m.title,
      coalesce(m.actual_cost,m.estimated_cost),m.completed_meter,null,m.status,m.notes
    from xrmovi.maintenance_tasks m where m.company_id=cid and 'maintenance'=any(grants)
    union all
    select 'expenses',e.expense_date,e.id,e.vehicle_id,e.description,e.amount,null,null,
      case when e.paid_on is null then 'pending' else 'paid' end,e.notes
    from xrmovi.vehicle_expenses e where e.company_id=cid and 'expenses'=any(grants)
    union all
    select 'mileage',(o.submitted_at at time zone 'America/Sao_Paulo')::date,o.id,o.vehicle_id,
      'Quilometragem',null,o.meter,null,o.status,null
    from xrmovi.odometer_reports o where o.company_id=cid and 'mileage'=any(grants)
    union all
    select 'oil',o.completed_on,o.id,o.vehicle_id,coalesce(nullif(o.oil_type,''),'Troca de óleo'),
      o.cost,o.completed_meter,null,'done',o.notes
    from xrmovi.oil_change_history o where o.company_id=cid and 'oil'=any(grants)
    union all
    select 'fines',f.infraction_date,f.id,f.vehicle_id,f.description,f.amount,null,null,f.status,f.notes
    from xrmovi.traffic_fines f where f.company_id=cid and 'fines'=any(grants)
  ),
  page as (
    select a.*,v.plate from activity a
    left join xrmovi.vehicles v on v.company_id=cid and v.id=a.vehicle_id
    where (p_from is null or a.event_date >= p_from) and (p_to is null or a.event_date <= p_to)
      and (p_vehicle is null or a.vehicle_id=p_vehicle)
      and (p_before is null or (a.event_date,a.kind,a.id) < (p_before,p_before_kind,p_before_id))
    order by a.event_date desc,a.kind desc,a.id desc limit p_limit + 1
  ),
  numbered as (
    select page.*, row_number() over (order by event_date desc,kind desc,id desc) as row_no
    from page
  )
  select jsonb_build_object(
    'records',coalesce(jsonb_agg(to_jsonb(numbered)-'row_no' order by row_no)
      filter (where row_no <= p_limit),'[]'::jsonb),
    'next_cursor',case when count(*) > p_limit then
      (jsonb_agg(jsonb_build_object('date',event_date,'kind',kind,'id',id))
        filter (where row_no=p_limit)) -> 0 end
  )
  into items from numbered;
  return items;
end;
$function$;

revoke all on function public.xrmovi_basic_history(uuid,date,date,text,uuid,date,text,uuid,integer,boolean)
  from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_basic_history(uuid,date,date,text,uuid,date,text,uuid,integer,boolean)
  to authenticated;
