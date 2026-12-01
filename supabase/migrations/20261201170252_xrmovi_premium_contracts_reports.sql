-- Legacy profiles retain the commercial features made available by the existing app.
insert into xrmovi.staff_permissions(company_id,user_id,module,operation)
select m.company_id,m.user_id,defaults.module,defaults.operation
from xrmovi.memberships m join xrmovi.staff_members s using(company_id,user_id)
cross join (values ('contracts','view'),('contracts','create'),('financial_reports','view'),
 ('management_dashboard','view'),('vehicle_ranking','view'),('advanced_indicators','view'),('cost_per_km','view'),
 ('advanced_filters','view'),('fuel_quality','view'),('excel_reports','view'),('excel_reports','export'),
 ('pdf_reports','view'),('pdf_reports','export')) defaults(module,operation)
where m.role in ('manager','driver') and (defaults.operation<>'create' or m.role='manager')
on conflict do nothing;

CREATE OR REPLACE FUNCTION public.xrmovi_contract_create(cid uuid, contract_name text, client text, code text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare new_id uuid;
begin
 perform xrmovi.assert_manual_operation(cid,'contracts','create');
 if length(trim(coalesce(contract_name,''))) not between 2 and 160 then raise exception 'Nome de contrato inválido.' using errcode='22023';end if;
 insert into xrmovi.contracts(company_id,name,client_name,contract_code)
 values(cid,trim(contract_name),nullif(trim(client),''),nullif(trim(code),'')) returning id into new_id;
 return new_id;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_contracts_list(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ begin
 perform xrmovi.assert_manual_operation(cid,'contracts','view');
 return (
 select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'client_name',c.client_name,'contract_code',c.contract_code,'active',c.active,'vehicles',(select count(*) from xrmovi.vehicles v where v.company_id=cid and v.contract_id=c.id)) order by c.created_at),'[]'::jsonb)
 from xrmovi.contracts c where c.company_id=cid
); end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_cost_report(cid uuid, from_date date, to_date date, vid uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 result jsonb;
 can_see_fuel boolean; can_see_maintenance boolean; can_see_expenses boolean; can_audit boolean;
begin
 perform xrmovi.assert_manual_operation(cid,'financial_reports','view');
 can_see_fuel := xrmovi.staff_actor_has_permission(cid,auth.uid(),'fuel','view');
 can_see_maintenance := xrmovi.staff_actor_has_permission(cid,auth.uid(),'maintenance','view');
 can_see_expenses := xrmovi.staff_actor_has_permission(cid,auth.uid(),'expenses','view');
 can_audit := xrmovi.staff_actor_has_permission(cid,auth.uid(),'activities','view');
 if from_date is null or to_date is null or from_date>to_date or to_date-from_date>730 then raise exception 'Invalid period';end if;
select jsonb_build_object(
'fuel',coalesce((select jsonb_agg(jsonb_build_object('id',f.id,'vehicle_id',f.vehicle_id,'plate',v.plate,'date',f.fueled_on,'liters',f.liters,
'liters_declined',f.liters_declined,'liters_declined_at',f.liters_declined_at,
'liters_declined_by',case when can_audit then f.liters_declined_by end,
'liters_declined_email',case when can_audit then (select u.email from auth.users u where u.id=f.liters_declined_by) end,
'cost',f.total_cost,'meter',f.odometer,'station',f.station) order by f.fueled_on) from xrmovi.fuel_entries f join xrmovi.vehicles v on v.id=f.vehicle_id and v.company_id=f.company_id where can_see_fuel and f.company_id=cid and (vid is null or f.vehicle_id=vid) and f.fueled_on between from_date and to_date),'[]'::jsonb),
'maintenance',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'vehicle_id',m.vehicle_id,'plate',v.plate,'date',m.completed_at::date,'title',m.title,'actual_cost',m.actual_cost,'estimated_cost',m.estimated_cost,'completed_meter',m.completed_meter) order by m.completed_at) from xrmovi.maintenance_tasks m join xrmovi.vehicles v on v.id=m.vehicle_id and v.company_id=m.company_id where can_see_maintenance and m.company_id=cid and (vid is null or m.vehicle_id=vid) and m.status='done' and m.completed_at::date between from_date and to_date),'[]'::jsonb),
'expenses',coalesce((select jsonb_agg(jsonb_build_object('id',e.id,'vehicle_id',e.vehicle_id,'plate',v.plate,'date',e.paid_on,'expense_date',e.expense_date,'category',e.category,'description',e.description,'amount',e.amount) order by e.paid_on,e.id) from xrmovi.vehicle_expenses e join xrmovi.vehicles v on v.id=e.vehicle_id and v.company_id=e.company_id where can_see_expenses and e.company_id=cid and (vid is null or e.vehicle_id=vid) and e.paid_on between from_date and to_date),'[]'::jsonb)
) into result;
return result;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_financial_intelligence(cid uuid, days_back integer DEFAULT 30)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 payload jsonb;
 can_see_fuel boolean; can_see_maintenance boolean; can_see_contracts boolean;
begin
 if not (xrmovi.staff_actor_has_permission(cid,auth.uid(),'financial_reports','view')
   or xrmovi.staff_actor_has_permission(cid,auth.uid(),'management_dashboard','view')) then
  raise exception 'Você não tem permissão para consultar indicadores gerenciais.' using errcode='42501';
 end if;
 can_see_fuel := xrmovi.staff_actor_has_permission(cid,auth.uid(),'fuel','view');
 can_see_maintenance := xrmovi.staff_actor_has_permission(cid,auth.uid(),'maintenance','view');
 can_see_contracts := xrmovi.staff_actor_has_permission(cid,auth.uid(),'contracts','view');
 if days_back is null or days_back not in (30,90,180,365) then raise exception 'Invalid interval';end if;
select jsonb_build_object(
'vehicles',coalesce((select jsonb_agg(jsonb_build_object('id',v.id,'plate',v.plate,'model',v.model,'contract_id',case when can_see_contracts then v.contract_id end,'category',v.category,'odometer',v.odometer_value,'fuel_cost',coalesce((select sum(f.total_cost) from xrmovi.fuel_entries f where can_see_fuel and f.company_id=cid and f.vehicle_id=v.id and f.fueled_on>=current_date-days_back+1),0),'maintenance_cost',coalesce((select sum(m.actual_cost) from xrmovi.maintenance_tasks m where can_see_maintenance and m.company_id=cid and m.vehicle_id=v.id and m.status='done' and m.completed_at::date>=current_date-days_back+1),0),'fuel_liters',coalesce((select sum(f.liters) from xrmovi.fuel_entries f where can_see_fuel and f.company_id=cid and f.vehicle_id=v.id and f.fueled_on>=current_date-days_back+1),0),
'fuel_missing_liters',(select count(*) from xrmovi.fuel_entries f where can_see_fuel and f.company_id=cid and f.vehicle_id=v.id and f.fueled_on>=current_date-days_back+1 and f.liters is null),'min_meter',(select min(f.odometer) from xrmovi.fuel_entries f where can_see_fuel and f.company_id=cid and f.vehicle_id=v.id and f.fueled_on>=current_date-days_back+1),'max_meter',(select max(f.odometer) from xrmovi.fuel_entries f where can_see_fuel and f.company_id=cid and f.vehicle_id=v.id and f.fueled_on>=current_date-days_back+1)) order by v.plate) from xrmovi.vehicles v where v.company_id=cid),'[]'::jsonb),
'forecast_next_30d',coalesce((select sum(m.estimated_cost) from xrmovi.maintenance_tasks m where can_see_maintenance and m.company_id=cid and m.status='open' and m.due_date between current_date and current_date+30),0),
'without_contract',case when can_see_contracts then (select count(*) from xrmovi.vehicles v where v.company_id=cid and v.contract_id is null) end
) into payload;
return payload;
end $function$;

revoke all on function public.xrmovi_contracts_list(uuid),public.xrmovi_contract_create(uuid,text,text,text),
 public.xrmovi_cost_report(uuid,date,date,uuid),public.xrmovi_financial_intelligence(uuid,integer)
 from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_contracts_list(uuid),public.xrmovi_contract_create(uuid,text,text,text),
 public.xrmovi_cost_report(uuid,date,date,uuid),public.xrmovi_financial_intelligence(uuid,integer) to authenticated;
