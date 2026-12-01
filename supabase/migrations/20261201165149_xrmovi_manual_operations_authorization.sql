create or replace function xrmovi.assert_manual_operation(cid uuid, p_module text, p_operation text)
returns void language plpgsql security invoker set search_path = ''
as $function$
begin
  if not xrmovi.staff_actor_has_permission(cid,auth.uid(),p_module,p_operation) then
    raise exception 'Operação não autorizada para este vínculo.' using errcode = '42501';
  end if;
  if p_operation <> 'view' then
    perform xrmovi.lock_company_account(cid);
    if not xrmovi.staff_actor_has_permission(cid,auth.uid(),p_module,p_operation) then
      raise exception 'O acesso a esta operação foi alterado.' using errcode = '42501';
    end if;
  end if;
end;
$function$;

create or replace function xrmovi.assert_manual_vehicle_writable(cid uuid, vid uuid)
returns void language plpgsql stable security invoker set search_path = ''
as $function$
declare account uuid; commercial record; selection xrmovi.free_capacity_selections%rowtype;
begin
  select ac.account_id into strict account from xrmovi.account_companies ac where ac.company_id = cid;
  select * into strict commercial from xrmovi.billing_account_commercial_access(account);
  if commercial.tier_code <> 'free' then return; end if;
  select * into selection from xrmovi.free_capacity_selections s where s.account_id = account;
  if found then
    if selection.company_id <> cid or (vid is not null and not (vid = any(selection.vehicle_ids))) then
      raise exception 'Este registro está disponível somente para consulta.' using errcode = '42501';
    end if;
    return;
  end if;
  if (select count(*) from xrmovi.account_companies ac where ac.account_id = account) > commercial.company_limit
    or (select count(*) from xrmovi.vehicles v where v.company_id = cid and v.status <> 'Inativo') > commercial.active_vehicle_limit
    or (select count(*) from xrmovi.drivers d where d.company_id = cid and d.active) > commercial.active_driver_limit then
    raise exception 'Selecione os registros que continuarão ativos no plano Free.' using errcode = '23514';
  end if;
end;
$function$;

revoke all on function xrmovi.assert_manual_operation(uuid,text,text),
  xrmovi.assert_manual_vehicle_writable(uuid,uuid) from public, anon, authenticated, service_role;

-- Operational drivers already had read access to the legacy expenses list.
insert into xrmovi.staff_permissions(company_id,user_id,module,operation)
select s.company_id,s.user_id,'expenses','view' from xrmovi.staff_members s join xrmovi.memberships m using(company_id,user_id)
where m.role = 'driver' on conflict do nothing;

CREATE OR REPLACE FUNCTION public.xrmovi_expense_save(cid uuid, p_id uuid, p_vehicle uuid, p_category text, p_description text, p_date date, p_due date, p_amount numeric, p_paid date, p_notes text, expected_revision integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare target xrmovi.vehicle_expenses;eid uuid;
begin
 perform xrmovi.assert_manual_operation(cid,'expenses',case when p_id is null then 'create' else 'edit' end);
 perform xrmovi.assert_manual_vehicle_writable(cid,p_vehicle);
 if not exists(select 1 from xrmovi.vehicles where id=p_vehicle and company_id=cid) then raise exception 'Veículo não encontrado na empresa.' using errcode='22023';end if;
 if p_category is null or p_category not in ('ipva','multa','seguro','licenciamento','pedagio','outros') or length(trim(coalesce(p_description,''))) not between 3 and 180 or p_date is null or p_amount is null or p_amount<=0 or p_amount::text in ('NaN','Infinity','-Infinity') or round(p_amount,2)<>p_amount or p_paid>current_date or length(coalesce(p_notes,''))>1000 then raise exception 'Dados da despesa inválidos. Use valor positivo com até duas casas decimais e pagamento até hoje.' using errcode='22023';end if;
 if p_id is null then insert into xrmovi.vehicle_expenses(company_id,vehicle_id,category,description,expense_date,due_date,amount,paid_on,notes) values(cid,p_vehicle,p_category,trim(p_description),p_date,p_due,p_amount,p_paid,nullif(trim(p_notes),'')) returning id into eid;
 else
  if exists(select 1 from xrmovi.traffic_fines where company_id=cid and expense_id=p_id) then
   raise exception 'Esta despesa está vinculada a uma multa. Edite pelo módulo Multas e Infrações para evitar divergências financeiras.' using errcode='22023';
  end if;
  select * into target from xrmovi.vehicle_expenses where company_id=cid and id=p_id for update;
  if not found then raise exception 'Despesa não encontrada.' using errcode='22023';end if;
  perform xrmovi.assert_manual_vehicle_writable(cid,target.vehicle_id);
  if expected_revision is null or expected_revision<>target.revision then raise exception 'Despesa alterada por outro usuário. Atualize os dados.' using errcode='40001';end if;
  update xrmovi.vehicle_expenses set vehicle_id=p_vehicle,category=p_category,description=trim(p_description),expense_date=p_date,due_date=p_due,amount=p_amount,paid_on=p_paid,notes=nullif(trim(p_notes),'') where company_id=cid and id=p_id returning id into eid;
 end if;return eid;
end $function$;

revoke all on function public.xrmovi_expense_save(uuid,uuid,uuid,text,text,date,date,numeric,date,text,integer) from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_expense_save(uuid,uuid,uuid,text,text,date,date,numeric,date,text,integer) to authenticated;

CREATE OR REPLACE FUNCTION public.xrmovi_expenses_list(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform xrmovi.assert_manual_operation(cid,'expenses','view');
 return coalesce((select jsonb_agg(to_jsonb(e)||jsonb_build_object('plate',v.plate) order by e.expense_date desc,e.created_at desc) from xrmovi.vehicle_expenses e join xrmovi.vehicles v on v.id=e.vehicle_id and v.company_id=e.company_id where e.company_id=cid),'[]'::jsonb);
end $function$;

revoke all on function public.xrmovi_expenses_list(uuid) from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_expenses_list(uuid) to authenticated;

CREATE OR REPLACE FUNCTION public.xrmovi_fuel_details(cid uuid, fid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare f xrmovi.fuel_entries;
begin
 perform xrmovi.assert_manual_operation(cid,'fuel','view');
 if exists (select from xrmovi.memberships m where m.company_id=cid and m.user_id=auth.uid() and m.role='driver') then
  raise exception 'Este perfil legado não possui acesso aos detalhes do abastecimento.' using errcode='42501';
 end if;
 select * into f from xrmovi.fuel_entries
  where company_id=cid and id=fid;
 if not found then raise exception 'Abastecimento não encontrado.' using errcode='22023';end if;
 return jsonb_build_object(
  'id',f.id,'vehicle_id',f.vehicle_id,'date',f.fueled_on,
  'liters',f.liters,'liters_declined',f.liters_declined,'liters_declined_at',f.liters_declined_at,'liters_declined_by',f.liters_declined_by,'cost',f.total_cost,'meter',f.odometer,
  'station',f.station,'notes',f.notes,'revision',f.revision
 );
end;
$function$;

revoke all on function public.xrmovi_fuel_details(uuid,uuid) from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_fuel_details(uuid,uuid) to authenticated;

CREATE OR REPLACE FUNCTION public.xrmovi_fuel_save_v2(cid uuid, vid uuid, f_date date, qty numeric, cost numeric, meter numeric, station_name text, detail text, p_decline boolean)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare rid uuid;
begin
 perform xrmovi.assert_manual_operation(cid,'fuel','create');
 perform xrmovi.assert_manual_vehicle_writable(cid,vid);
 if not exists(select 1 from xrmovi.vehicles where id=vid and company_id=cid) then
  raise exception 'Veículo inválido para esta empresa.' using errcode='22023';end if;
 if f_date is null or cost is null or cost<0 or cost::text in ('NaN','Infinity','-Infinity')
 or (meter is not null and (meter<0 or meter::text in ('NaN','Infinity','-Infinity')))
 or length(coalesce(station_name,''))>120 or length(coalesce(detail,''))>1000
 or ((qty is null) is distinct from coalesce(p_decline,false))
 or (qty is not null and (qty<=0 or qty::text in ('NaN','Infinity','-Infinity')))
 then raise exception 'Informe litros positivos ou confirme expressamente que optou por não informá-los.' using errcode='22023';end if;
 insert into xrmovi.fuel_entries(company_id,vehicle_id,fueled_on,liters,total_cost,odometer,station,notes,
  liters_declined,liters_declined_at,liters_declined_by)
 values(cid,vid,f_date,qty,cost,meter,nullif(trim(coalesce(station_name,'')),''),
  nullif(trim(coalesce(detail,'')),''),
  qty is null,case when qty is null then now() else null end,
  case when qty is null then auth.uid() else null end)
 returning id into rid;
 if qty is null then
  insert into xrmovi.fuel_liter_omissions(company_id,fuel_id,actor_id) values(cid,rid,auth.uid());
 end if;
 return rid;
end $function$;

revoke all on function public.xrmovi_fuel_save_v2(uuid,uuid,date,numeric,numeric,numeric,text,text,boolean) from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_fuel_save_v2(uuid,uuid,date,numeric,numeric,numeric,text,text,boolean) to authenticated;

CREATE OR REPLACE FUNCTION public.xrmovi_fuel_update_v2(cid uuid, fid uuid, p_vehicle uuid, p_date date, p_liters numeric, p_cost numeric, p_meter numeric, p_station text, p_notes text, p_expected_revision integer, p_reason text, p_decline boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare previous xrmovi.fuel_entries;
        updated xrmovi.fuel_entries;
        changed boolean;
begin
 perform xrmovi.assert_manual_operation(cid,'fuel','edit');
 perform xrmovi.assert_manual_vehicle_writable(cid,p_vehicle);
 select * into previous from xrmovi.fuel_entries where id=fid and company_id=cid for update;
 if not found then raise exception 'Abastecimento não encontrado.' using errcode='22023';end if;
 perform xrmovi.assert_manual_vehicle_writable(cid,previous.vehicle_id);
 if previous.vehicle_id is distinct from p_vehicle and exists (select from xrmovi.record_attachments a
   where a.company_id=cid and a.entity_kind='fuel' and a.record_id=fid)
   and not xrmovi.staff_actor_has_permission(cid,auth.uid(),'attachments','edit') then
   raise exception 'O abastecimento possui anexos que você não pode mover.' using errcode='42501';
 end if;
 if previous.revision is distinct from p_expected_revision then
  raise exception 'Este abastecimento foi modificado por outro usuário. Atualize a página.'
  using errcode='40001';end if;
 if p_vehicle is null or not exists(select 1 from xrmovi.vehicles where id=p_vehicle and company_id=cid) then
  raise exception 'Veículo inválido para esta empresa.' using errcode='22023';end if;
 if p_date is null or p_cost is null or p_cost<0 or p_cost::text in ('NaN','Infinity','-Infinity')
 or (p_meter is not null and (p_meter<0 or p_meter::text in ('NaN','Infinity','-Infinity')))
 or length(coalesce(p_station,''))>120 or length(coalesce(p_notes,''))>1000
 or ((p_liters is null) is distinct from coalesce(p_decline,false))
 or (p_liters is not null and (p_liters<=0 or p_liters::text in ('NaN','Infinity','-Infinity'))) then
  raise exception 'Informe litros positivos ou confirme expressamente que optou por não informá-los.'
  using errcode='22023';end if;
 if length(trim(coalesce(p_reason,''))) not between 3 and 500 then
  raise exception 'Informe o motivo da edição (3 a 500 caracteres).' using errcode='22023';end if;
 changed:=previous.vehicle_id is distinct from p_vehicle
  or previous.fueled_on is distinct from p_date
  or previous.liters is distinct from p_liters
  or previous.liters_declined is distinct from p_decline
  or previous.total_cost is distinct from p_cost
  or previous.odometer is distinct from p_meter
  or coalesce(previous.station,'') is distinct from trim(coalesce(p_station,''))
  or coalesce(previous.notes,'') is distinct from trim(coalesce(p_notes,''));
 if not changed then raise exception 'Nenhuma alteração nos dados.' using errcode='22023';end if;
 update xrmovi.fuel_entries set
  vehicle_id=p_vehicle,fueled_on=p_date,liters=p_liters,total_cost=p_cost,odometer=p_meter,
  station=nullif(trim(coalesce(p_station,'')),''),
  notes=nullif(trim(coalesce(p_notes,'')),''),
  liters_declined=coalesce(p_decline,false),
  liters_declined_at=case when p_liters is not null then null
    when previous.liters_declined then previous.liters_declined_at else now() end,
  liters_declined_by=case when p_liters is not null then null
    when previous.liters_declined then previous.liters_declined_by else auth.uid() end,
  revision=previous.revision+1
 where id=fid and company_id=cid returning * into updated;
 update xrmovi.record_attachments set vehicle_id=p_vehicle
 where company_id=cid and entity_kind='fuel' and record_id=fid
   and vehicle_id is distinct from p_vehicle;
 insert into xrmovi.fuel_entry_changes(company_id,fuel_id,actor_id,reason,before_data,after_data)
 values(cid,fid,auth.uid(),trim(p_reason),to_jsonb(previous),to_jsonb(updated));
 if p_liters is null and previous.liters_declined=false then
  insert into xrmovi.fuel_liter_omissions(company_id,fuel_id,actor_id)
  values(cid,fid,auth.uid());
 end if;
 return jsonb_build_object('id',updated.id,'revision',updated.revision);
end $function$;

revoke all on function public.xrmovi_fuel_update_v2(uuid,uuid,uuid,date,numeric,numeric,numeric,text,text,integer,text,boolean) from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_fuel_update_v2(uuid,uuid,uuid,date,numeric,numeric,numeric,text,text,integer,text,boolean) to authenticated;

CREATE OR REPLACE FUNCTION public.xrmovi_maintenance_list(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ begin perform xrmovi.assert_manual_operation(cid,'maintenance','view'); return (
select coalesce(jsonb_agg(jsonb_build_object('id',t.id,'vehicle_id',t.vehicle_id,'title',t.title,'due_date',t.due_date,'due_meter',t.due_meter,'status',t.status,'notes',t.notes,'plate',v.plate,'current_meter',v.odometer_value,'estimated_cost',t.estimated_cost,'actual_cost',t.actual_cost,'completed_meter',t.completed_meter,'revision',t.revision,'created_at',t.created_at,'completed_at',t.completed_at) order by t.due_date nulls last),'[]'::jsonb)
from xrmovi.maintenance_tasks t join xrmovi.vehicles v on v.id=t.vehicle_id and v.company_id=t.company_id
where t.company_id=cid
); end $function$;

revoke all on function public.xrmovi_maintenance_list(uuid) from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_maintenance_list(uuid) to authenticated;

CREATE OR REPLACE FUNCTION public.xrmovi_maintenance_record(cid uuid, tid uuid, expected_revision integer, forecast numeric, spent numeric, final_meter numeric, finish boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare task xrmovi.maintenance_tasks;
begin
 perform xrmovi.assert_manual_operation(cid,'maintenance','edit');
  select * into task from xrmovi.maintenance_tasks where company_id=cid and id=tid for update;
  if not found then raise exception 'Maintenance not found' using errcode='22023';end if;
  perform xrmovi.assert_manual_vehicle_writable(cid,task.vehicle_id);
  if expected_revision is null or task.revision<>expected_revision then raise exception 'Registro alterado por outro usuário. Atualize os detalhes antes de salvar.' using errcode='40001';end if;
  if coalesce(finish,false) and (task.status<>'open' or spent is null or final_meter is null) then
    raise exception 'Informe custo realizado e KM/horímetro para concluir um serviço pendente.' using errcode='22023';
  end if;
  if exists(select 1 from (values(forecast),(spent),(final_meter)) v(n) where n<0 or n::text in ('NaN','Infinity','-Infinity')) then
    raise exception 'Informe valores não negativos e finitos.' using errcode='22023';
  end if;
  perform set_config('xrmovi.maintenance_change_reason',case when coalesce(finish,false) then 'Conclusão do serviço' else 'Atualização de custos e leitura' end,true);
  update xrmovi.maintenance_tasks set estimated_cost=forecast,actual_cost=spent,completed_meter=final_meter,
    status=case when coalesce(finish,false) then 'done' else status end,
    completed_at=case when coalesce(finish,false) then now() else completed_at end
    where company_id=cid and id=tid returning * into task;
  perform set_config('xrmovi.maintenance_change_reason','',true);
  return to_jsonb(task);
end $function$;

revoke all on function public.xrmovi_maintenance_record(uuid,uuid,integer,numeric,numeric,numeric,boolean) from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_maintenance_record(uuid,uuid,integer,numeric,numeric,numeric,boolean) to authenticated;

CREATE OR REPLACE FUNCTION public.xrmovi_maintenance_save(cid uuid, vid uuid, task_title text, deadline date, deadline_meter numeric, detail text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare taskid uuid;
begin
 perform xrmovi.assert_manual_operation(cid,'maintenance','create');
 perform xrmovi.assert_manual_vehicle_writable(cid,vid);
if not exists(select 1 from xrmovi.vehicles where id=vid and company_id=cid) then raise exception 'Vehicle not found';end if;
if length(trim(coalesce(task_title,''))) not between 3 and 150 or (deadline is null and deadline_meter is null) or (deadline_meter is not null and deadline_meter<0) then raise exception 'Invalid maintenance';end if;
insert into xrmovi.maintenance_tasks(company_id,vehicle_id,title,due_date,due_meter,notes) values(cid,vid,trim(task_title),deadline,deadline_meter,left(coalesce(detail,''),1000)) returning id into taskid;
return taskid;
end $function$;

revoke all on function public.xrmovi_maintenance_save(uuid,uuid,text,date,numeric,text) from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_maintenance_save(uuid,uuid,text,date,numeric,text) to authenticated;

CREATE OR REPLACE FUNCTION public.xrmovi_maintenance_set_cost(cid uuid, tid uuid, forecast numeric, spent numeric, final_meter numeric)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform xrmovi.assert_manual_operation(cid,'maintenance','edit');
perform xrmovi.assert_manual_vehicle_writable(cid,(select t.vehicle_id from xrmovi.maintenance_tasks t where t.id=tid and t.company_id=cid));
 if forecast is not null and forecast<0 or spent is not null and spent<0 or final_meter is not null and final_meter<0 then raise exception 'Invalid value';end if;
update xrmovi.maintenance_tasks set estimated_cost=forecast,actual_cost=spent,completed_meter=final_meter where company_id=cid and id=tid;
if not found then raise exception 'Maintenance not found';end if;
end $function$;

revoke all on function public.xrmovi_maintenance_set_cost(uuid,uuid,numeric,numeric,numeric) from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_maintenance_set_cost(uuid,uuid,numeric,numeric,numeric) to authenticated;

CREATE OR REPLACE FUNCTION public.xrmovi_maintenance_update(cid uuid, tid uuid, expected_revision integer, task_title text, deadline date, deadline_meter numeric, detail text, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare task xrmovi.maintenance_tasks;
begin
 perform xrmovi.assert_manual_operation(cid,'maintenance','edit');
  select * into task from xrmovi.maintenance_tasks where company_id=cid and id=tid for update;
  if not found then raise exception 'Maintenance not found' using errcode='22023';end if;
  perform xrmovi.assert_manual_vehicle_writable(cid,task.vehicle_id);
  if expected_revision is null or task.revision<>expected_revision then raise exception 'Registro alterado por outro usuário. Atualize os detalhes antes de salvar.' using errcode='40001';end if;
  if task.status<>'open' then raise exception 'Serviços concluídos não podem ser reprogramados.' using errcode='22023';end if;
  if length(trim(coalesce(task_title,''))) not between 3 and 150 or (deadline is null and deadline_meter is null)
    or (deadline_meter is not null and (deadline_meter<0 or deadline_meter::text in ('NaN','Infinity','-Infinity')))
    or length(coalesce(detail,''))>1000 or length(trim(coalesce(p_reason,''))) not between 3 and 500 then
    raise exception 'Informe serviço, vencimento e motivo da alteração válidos.' using errcode='22023';
  end if;
  perform set_config('xrmovi.maintenance_change_reason',trim(p_reason),true);
  update xrmovi.maintenance_tasks set title=trim(task_title),due_date=deadline,due_meter=deadline_meter,notes=nullif(trim(detail),'')
    where company_id=cid and id=tid returning * into task;
  perform set_config('xrmovi.maintenance_change_reason','',true);
  return to_jsonb(task);
end $function$;

revoke all on function public.xrmovi_maintenance_update(uuid,uuid,integer,text,date,numeric,text,text) from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_maintenance_update(uuid,uuid,integer,text,date,numeric,text,text) to authenticated;
