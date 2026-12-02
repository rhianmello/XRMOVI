create or replace function public.xrmovi_authorize_export(cid uuid,p_format text)
returns boolean language plpgsql stable security definer set search_path = ''
as $function$
declare actor uuid := auth.uid(); scope text;
begin
  scope := case p_format when 'basic_csv' then 'simple_export'
    when 'financial_csv' then 'financial_reports' when 'xlsx' then 'excel_reports'
    when 'pdf' then 'pdf_reports' when 'pdf_with_photos' then 'pdf_photos' end;
  if scope is null then
    raise exception 'Formato de exportação inválido.' using errcode='22023';
  end if;
  if not xrmovi.staff_actor_has_permission(cid,actor,scope,'export')
    or (p_format='pdf_with_photos' and (
      not xrmovi.staff_actor_has_permission(cid,actor,'pdf_reports','export')
      or not xrmovi.staff_actor_has_permission(cid,actor,'attachments','view'))) then
    raise exception 'Exportação indisponível para este vínculo.' using errcode='42501';
  end if;
  return true;
end;
$function$;

create or replace function public.xrmovi_fuel_list(cid uuid,p_from date,p_to date,p_vehicle uuid default null)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare can_audit boolean;
begin
  perform xrmovi.assert_manual_operation(cid,'fuel','view');
  if p_from is null or p_to is null or p_from>p_to or p_to-p_from>730 then
    raise exception 'Informe um intervalo de datas válido.' using errcode='22023';
  end if;
  can_audit := xrmovi.staff_actor_has_permission(cid,auth.uid(),'activities','view');
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
      'id',f.id,'vehicle_id',f.vehicle_id,'plate',v.plate,'date',f.fueled_on,'liters',f.liters,
      'liters_declined',f.liters_declined,'liters_declined_at',f.liters_declined_at,
      'liters_declined_by',case when can_audit then f.liters_declined_by end,
      'liters_declined_email',u.email,'cost',f.total_cost,'meter',f.odometer,'station',f.station
    ) order by f.fueled_on,f.created_at,f.id),'[]'::jsonb)
    from xrmovi.fuel_entries f
    join xrmovi.vehicles v on (v.company_id,v.id)=(f.company_id,f.vehicle_id)
    left join auth.users u on can_audit and u.id=f.liters_declined_by
    where f.company_id=cid and f.fueled_on between p_from and p_to and (p_vehicle is null or f.vehicle_id=p_vehicle)
  );
end;
$function$;

insert into xrmovi.staff_permissions(company_id,user_id,module,operation)
select s.company_id,s.user_id,defaults.module,defaults.operation
from xrmovi.staff_members s join xrmovi.memberships m using(company_id,user_id)
cross join (values ('financial_reports','export'),('pdf_photos','export')) defaults(module,operation)
where m.role in ('manager','driver') on conflict do nothing;

CREATE OR REPLACE FUNCTION public.xrmovi_fuel_history(cid uuid, fid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform xrmovi.assert_manual_operation(cid,'fuel','view');
 perform xrmovi.assert_manual_operation(cid,'activities','view');
 if not exists(select 1 from xrmovi.fuel_entries f where f.company_id=cid and f.id=fid) then
  raise exception 'Abastecimento não encontrado.' using errcode='22023';end if;
 return coalesce((
  select jsonb_agg(jsonb_build_object(
   'date',s.changed_at,'reason',s.reason,'actor',s.actor_id,
   'before',jsonb_build_object(
    'vehicle_id',s.before_data->>'vehicle_id',
    'date',s.before_data->>'fueled_on','liters',s.before_data->'liters',
    'liters_declined',coalesce(s.before_data->'liters_declined','false'::jsonb),
    'cost',s.before_data->'total_cost','meter',s.before_data->'odometer',
    'station',s.before_data->>'station','notes',s.before_data->>'notes'),
   'after',jsonb_build_object(
    'vehicle_id',s.after_data->>'vehicle_id',
    'date',s.after_data->>'fueled_on','liters',s.after_data->'liters',
    'liters_declined',coalesce(s.after_data->'liters_declined','false'::jsonb),
    'cost',s.after_data->'total_cost','meter',s.after_data->'odometer',
    'station',s.after_data->>'station','notes',s.after_data->>'notes')
  ) order by s.changed_at desc,s.id desc)
  from (select * from xrmovi.fuel_entry_changes c
        where c.company_id=cid and c.fuel_id=fid
        order by changed_at desc,id desc limit 50) s
 ),'[]'::jsonb);
end;
$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_maintenance_history(cid uuid, tid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform xrmovi.assert_manual_operation(cid,'maintenance','view');
 perform xrmovi.assert_manual_operation(cid,'activities','view');
  if not exists(select 1 from xrmovi.maintenance_tasks where company_id=cid and id=tid) then raise exception 'Maintenance not found' using errcode='22023';end if;
  return coalesce((select jsonb_agg(to_jsonb(h) order by h.changed_at desc,h.id desc) from
    (select id,actor_id,changed_at,reason,before_data,after_data from xrmovi.maintenance_changes where company_id=cid and task_id=tid order by changed_at desc,id desc limit 50)h),'[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_vehicle_status_history(cid uuid, vid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform xrmovi.assert_manual_operation(cid,'vehicles','view');
 perform xrmovi.assert_manual_operation(cid,'activities','view');
 if not exists(select 1 from xrmovi.vehicles where company_id=cid and id=vid) then
  raise exception 'Veículo não encontrado nesta empresa.' using errcode='22023';
 end if;
 return coalesce((
  select jsonb_agg(jsonb_build_object('old_status',t.old_status,'new_status',t.new_status,'reason',t.reason,'changed_at',t.changed_at))
  from (select old_status,new_status,reason,changed_at from xrmovi.vehicle_status_history
  where company_id=cid and vehicle_id=vid order by changed_at desc limit 10) t
 ),'[]'::jsonb);
end $function$;

revoke all on function public.xrmovi_authorize_export(uuid,text),public.xrmovi_fuel_history(uuid,uuid),
 public.xrmovi_fuel_list(uuid,date,date,uuid),
 public.xrmovi_maintenance_history(uuid,uuid),public.xrmovi_vehicle_status_history(uuid,uuid)
 from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_authorize_export(uuid,text),public.xrmovi_fuel_history(uuid,uuid),
 public.xrmovi_fuel_list(uuid,date,date,uuid),
 public.xrmovi_maintenance_history(uuid,uuid),public.xrmovi_vehicle_status_history(uuid,uuid) to authenticated;
