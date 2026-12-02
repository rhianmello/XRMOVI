insert into xrmovi.entitlement_features(code)
values ('stock_management'),('operations_checklist'),('fleet_inspections'),('operations_registry')
on conflict do nothing;

insert into xrmovi.entitlement_tier_features(tier_code,feature_code)
select 'pro',code from xrmovi.entitlement_features
where code in ('stock_management','operations_checklist','fleet_inspections','operations_registry')
on conflict do nothing;

insert into xrmovi.staff_permission_catalog(module,operation,feature_code)
select module,operation,module
from unnest(array['stock_management','operations_checklist','fleet_inspections','operations_registry']) module
cross join unnest(array['view','create','edit']) operation
on conflict (module,operation) do nothing;

insert into xrmovi.staff_permission_catalog(module,operation,feature_code)
values ('checklist_responses','create','operations_checklist')
on conflict (module,operation) do nothing;

insert into xrmovi.staff_permissions(company_id,user_id,module,operation)
select m.company_id,m.user_id,p.module,p.operation
from xrmovi.memberships m join xrmovi.staff_members s using(company_id,user_id)
cross join xrmovi.staff_permission_catalog p
where m.role in ('manager','driver') and p.module in
 ('work_orders','stock_management','operations_checklist','fleet_inspections','operations_registry','checklist_responses')
and (p.operation='view' or (p.operation in ('create','edit') and m.role='manager')
  or (p.module='checklist_responses' and p.operation='create'))
on conflict do nothing;

create or replace function xrmovi.operations_permission(p_module text)
returns text language plpgsql immutable security invoker set search_path = ''
as $function$
begin
  return case p_module
    when 'almoxarifado' then 'stock_management' when 'movimentacoes' then 'stock_management'
    when 'checklists' then 'operations_checklist' when 'inspecoes' then 'fleet_inspections'
    when 'patrimonio' then 'operations_registry' when 'locais' then 'operations_registry'
    when 'chamados' then 'operations_registry' when 'pcm' then 'operations_registry'
  end;
end;
$function$;

revoke all on function xrmovi.operations_permission(text) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.xrmovi_checklist_answer_add(cid uuid, p_item uuid, p_order uuid, p_result text, p_notes text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$declare rid uuid;BEGIN perform xrmovi.assert_manual_operation(cid,'checklist_responses','create');
if not exists(select 1 from xrmovi.checklist_items where id=p_item and company_id=cid) then raise exception 'Item inválido';end if;
if p_order is not null then
 perform xrmovi.assert_manual_operation(cid,'work_orders','view');
end if;
if p_order is not null and not exists(select 1 from xrmovi.work_orders where id=p_order and company_id=cid) then raise exception 'OS inválida';end if;
if p_result is null or p_result not in ('conforme','nao_conforme','nao_aplicavel') then raise exception 'Resultado inválido';end if;
insert into xrmovi.checklist_answers(company_id,item_id,order_id,result,notes,actor) values(cid,p_item,p_order,p_result,left(p_notes,1000),(select auth.uid())) returning id into rid;return rid;end$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_checklist_item_add(cid uuid, p_checklist uuid, p_label text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$declare rid uuid;BEGIN perform xrmovi.assert_manual_operation(cid,'operations_checklist','edit');
if not exists(select 1 from xrmovi.operations_records where id=p_checklist and company_id=cid and module='checklists') then raise exception 'Checklist inválido';end if;
if length(trim(coalesce(p_label,''))) not between 3 and 250 then raise exception 'Item inválido';end if;
insert into xrmovi.checklist_items(company_id,checklist_id,label,sort_order) values(cid,p_checklist,trim(p_label),(select count(*) from xrmovi.checklist_items where checklist_id=p_checklist)) returning id into rid;return rid;end$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_checklist_items(cid uuid, p_checklist uuid)
 RETURNS SETOF xrmovi.checklist_items
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ begin perform xrmovi.assert_manual_operation(cid,'operations_checklist','view'); return query select i.* from xrmovi.checklist_items i join xrmovi.operations_records r on r.id=i.checklist_id where i.company_id=cid and i.checklist_id=p_checklist and r.company_id=cid and r.module='checklists' order by i.sort_order,i.created_at; end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_operations_list(cid uuid, p_module text)
 RETURNS SETOF xrmovi.operations_records
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ begin perform xrmovi.assert_manual_operation(cid,xrmovi.operations_permission(p_module),'view'); return query
select (case when xrmovi.staff_actor_has_permission(cid,auth.uid(),'work_orders','view') then r
    else jsonb_populate_record(null::xrmovi.operations_records,to_jsonb(r)||jsonb_build_object('linked_order_id',null)) end).* from xrmovi.operations_records r where r.company_id=cid and r.module=p_module
order by r.created_at desc limit 1000; end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_operations_save(cid uuid, p_id uuid, p_module text, p_title text, p_description text, p_status text, p_code text, p_location text, p_assigned text, p_due date, p_qty numeric, p_min numeric, p_unit text, p_cost numeric, p_order uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare rid uuid; previous_order uuid;
begin
 perform xrmovi.assert_manual_operation(cid,xrmovi.operations_permission(p_module),case when p_id is null then 'create' else 'edit' end);
if p_module not in ('patrimonio','locais','almoxarifado','checklists','chamados','pcm','inspecoes','movimentacoes') then raise exception 'Módulo inválido';end if;
if length(trim(coalesce(p_title,''))) not between 3 and 180 then raise exception 'Título inválido';end if;
if coalesce(p_qty,0)<0 or coalesce(p_min,0)<0 or coalesce(p_cost,0)<0 then raise exception 'Valores negativos não permitidos';end if;
if p_id is not null and p_order is null
  and not xrmovi.staff_actor_has_permission(cid,auth.uid(),'work_orders','view') then
 select r.linked_order_id into previous_order from xrmovi.operations_records r
 where r.company_id=cid and r.id=p_id and r.module=p_module for update;
end if;
if p_order is not null then
 perform xrmovi.assert_manual_operation(cid,'work_orders','view');
end if;
if p_order is not null and not exists(select 1 from xrmovi.work_orders o where o.id=p_order and o.company_id=cid) then raise exception 'OS não pertence à empresa';end if;
if p_id is null then
insert into xrmovi.operations_records(company_id,module,title,description,status,code,location,assigned_to,due_date,quantity,min_quantity,unit,cost,linked_order_id,created_by)
values(cid,p_module,trim(p_title),left(coalesce(p_description,''),4000),left(coalesce(p_status,'aberto'),40),left(p_code,80),left(p_location,200),left(p_assigned,120),p_due,coalesce(p_qty,0),coalesce(p_min,0),left(p_unit,30),coalesce(p_cost,0),p_order,(select auth.uid())) returning id into rid;
else
update xrmovi.operations_records set title=trim(p_title),description=left(coalesce(p_description,''),4000),status=left(coalesce(p_status,'aberto'),40),code=left(p_code,80),location=left(p_location,200),assigned_to=left(p_assigned,120),due_date=p_due,quantity=coalesce(p_qty,0),min_quantity=coalesce(p_min,0),unit=left(p_unit,30),cost=coalesce(p_cost,0),linked_order_id=coalesce(p_order,previous_order),updated_at=now()
where id=p_id and company_id=cid and module=p_module returning id into rid;
if rid is null then raise exception 'Registro não encontrado';end if;
end if;
return rid;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_os_list(cid uuid)
 RETURNS SETOF xrmovi.work_orders
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ begin perform xrmovi.assert_manual_operation(cid,'work_orders','view'); return query
select (case when xrmovi.staff_actor_has_permission(cid,auth.uid(),'vehicles','view') then o
    else jsonb_populate_record(null::xrmovi.work_orders,to_jsonb(o)||jsonb_build_object('vehicle_id',null)) end).* from xrmovi.work_orders o
where o.company_id=cid
order by o.created_at desc limit 1000; end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_os_save(cid uuid, p_id uuid, p_title text, p_description text, p_category text, p_priority text, p_status text, p_vehicle uuid, p_location text, p_assigned text, p_due date, p_estimate numeric, p_actual numeric)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare outid uuid; nextnum bigint; previous_vehicle uuid;
begin
 perform xrmovi.assert_manual_operation(cid,'work_orders',case when p_id is null then 'create' else 'edit' end);
 if length(trim(coalesce(p_title,'')))<3 or length(p_title)>180 then raise exception 'Título deve ter entre 3 e 180 caracteres'; end if;
 if p_category not in ('frota','predial','patrimonio','ti','outros') or p_priority not in ('baixa','media','alta','urgente') or p_status not in ('aberta','planejada','em_execucao','aguardando','concluida','cancelada') then raise exception 'Categoria, prioridade ou situação inválida'; end if;
 if coalesce(p_estimate,0)<0 or coalesce(p_actual,0)<0 then raise exception 'Custo negativo não permitido'; end if;
 if p_id is not null and p_vehicle is null
   and not xrmovi.staff_actor_has_permission(cid,auth.uid(),'vehicles','view') then
  select o.vehicle_id into previous_vehicle from xrmovi.work_orders o where o.company_id=cid and o.id=p_id for update;
 end if;
 if p_vehicle is not null then
  perform xrmovi.assert_manual_operation(cid,'vehicles','view');
 end if;
 if p_vehicle is not null and not exists (select 1 from xrmovi.vehicles v where v.id=p_vehicle and v.company_id=cid) then raise exception 'Veículo não pertence à empresa'; end if;
 if p_id is null then
  perform pg_advisory_xact_lock(hashtext(cid::text));
  select count(*)+1 into nextnum from xrmovi.work_orders where company_id=cid;
  insert into xrmovi.work_orders(company_id,vehicle_id,code,title,description,category,priority,status,location,assigned_to,due_date,estimated_cost,actual_cost,created_by,completed_at)
  values(cid,p_vehicle,'OS-'||lpad(nextnum::text,5,'0'),trim(p_title),left(coalesce(p_description,''),4000),p_category,p_priority,p_status,left(p_location,200),left(p_assigned,120),p_due,coalesce(p_estimate,0),coalesce(p_actual,0),(select auth.uid()),case when p_status='concluida' then now() else null end)
  returning id into outid;
 else
  update xrmovi.work_orders set vehicle_id=coalesce(p_vehicle,previous_vehicle),title=trim(p_title),description=left(coalesce(p_description,''),4000),category=p_category,priority=p_priority,status=p_status,location=left(p_location,200),assigned_to=left(p_assigned,120),due_date=p_due,estimated_cost=coalesce(p_estimate,0),actual_cost=coalesce(p_actual,0),updated_at=now(),completed_at=case when p_status='concluida' then coalesce(completed_at,now()) else null end
  where id=p_id and company_id=cid returning id into outid;
  if outid is null then raise exception 'OS não encontrada nesta empresa'; end if;
 end if;
 return outid;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_stock_history(cid uuid, p_material uuid)
 RETURNS SETOF xrmovi.stock_movements
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ begin perform xrmovi.assert_manual_operation(cid,'stock_management','view'); return query select (case when xrmovi.staff_actor_has_permission(cid,auth.uid(),'work_orders','view') then x
    else jsonb_populate_record(null::xrmovi.stock_movements,to_jsonb(x)||jsonb_build_object('order_id',null)) end).* from xrmovi.stock_movements x where x.company_id=cid and x.material_id=p_material order by x.created_at desc limit 250; end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_stock_move(cid uuid, p_material uuid, p_order uuid, p_kind text, p_quantity numeric, p_notes text)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$declare balance numeric;BEGIN perform xrmovi.assert_manual_operation(cid,'stock_management','edit');
if p_kind is null or p_kind not in ('entrada','saida') or p_quantity is null
 or p_quantity::text in ('NaN','Infinity','-Infinity') or p_quantity<=0 then raise exception 'Movimentação inválida';end if;
if p_order is not null then
 perform xrmovi.assert_manual_operation(cid,'work_orders','view');
end if;
if p_order is not null and not exists(select 1 from xrmovi.work_orders where company_id=cid and id=p_order) then raise exception 'OS inválida';end if;
select quantity into balance from xrmovi.operations_records where id=p_material and company_id=cid and module='almoxarifado' for update;
if not found then raise exception 'Material inválido';end if;
if p_kind='saida' and balance<p_quantity then raise exception 'Saldo insuficiente';end if;
update xrmovi.operations_records set quantity=balance+(case when p_kind='entrada' then p_quantity else -p_quantity end),updated_at=now() where id=p_material and company_id=cid returning quantity into balance;
insert into xrmovi.stock_movements(company_id,material_id,order_id,kind,quantity,notes,actor) values(cid,p_material,p_order,p_kind,p_quantity,left(p_notes,1000),(select auth.uid()));return balance;end$function$;

revoke all on function public.xrmovi_checklist_answer_add(uuid,uuid,uuid,text,text) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_checklist_answer_add(uuid,uuid,uuid,text,text) to authenticated;
revoke all on function public.xrmovi_checklist_item_add(uuid,uuid,text) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_checklist_item_add(uuid,uuid,text) to authenticated;
revoke all on function public.xrmovi_checklist_items(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_checklist_items(uuid,uuid) to authenticated;
revoke all on function public.xrmovi_operations_list(uuid,text) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_operations_list(uuid,text) to authenticated;
revoke all on function public.xrmovi_operations_save(uuid,uuid,text,text,text,text,text,text,text,date,numeric,numeric,text,numeric,uuid) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_operations_save(uuid,uuid,text,text,text,text,text,text,text,date,numeric,numeric,text,numeric,uuid) to authenticated;
revoke all on function public.xrmovi_os_list(uuid) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_os_list(uuid) to authenticated;
revoke all on function public.xrmovi_os_save(uuid,uuid,text,text,text,text,text,uuid,text,text,date,numeric,numeric) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_os_save(uuid,uuid,text,text,text,text,text,uuid,text,text,date,numeric,numeric) to authenticated;
revoke all on function public.xrmovi_stock_history(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_stock_history(uuid,uuid) to authenticated;
revoke all on function public.xrmovi_stock_move(uuid,uuid,uuid,text,numeric,text) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_stock_move(uuid,uuid,uuid,text,numeric,text) to authenticated;
