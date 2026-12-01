-- A manual oil entry can exist without a scheduled reminder interval.
alter table xrmovi.oil_change_history alter column interval_km drop not null;

insert into xrmovi.staff_permissions(company_id,user_id,module,operation)
select s.company_id,s.user_id,'oil','view' from xrmovi.staff_members s join xrmovi.memberships m using(company_id,user_id)
where m.role = 'driver' on conflict do nothing;

CREATE OR REPLACE FUNCTION public.xrmovi_mileage_readings(cid uuid, vid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare payload jsonb; can_audit boolean; can_see_proof boolean;
begin
 perform xrmovi.assert_manual_operation(cid,'mileage','view');
 if exists (select from xrmovi.memberships m where m.company_id=cid and m.user_id=auth.uid() and m.role='driver') then
  raise exception 'Acesso não autorizado' using errcode='42501';
 end if;
 can_audit := xrmovi.staff_actor_has_permission(cid,auth.uid(),'activities','view');
 can_see_proof := xrmovi.staff_actor_has_permission(cid,auth.uid(),'attachments','view');
 select coalesce(jsonb_agg(jsonb_build_object(
  'id',t.id,'vehicle_id',t.vehicle_id,'meter',t.meter,'applied_meter',t.applied_meter,
  'baseline_meter',t.baseline_meter,'review_from_meter',t.review_from_meter,
  'driver_name',t.driver_name,'source',t.source,'status',t.status,
  'submitted_at',t.submitted_at,'reviewed_at',t.reviewed_at,
  'submitter_email',case when can_audit then su.email end,'reviewer_email',case when can_audit then ru.email end,
  'reason',t.alert_reason,'review_note',t.review_note,'photo',case when can_see_proof then t.photo_path end
 ) order by t.submitted_at desc,t.id desc),'[]'::jsonb)
 into payload from (select * from xrmovi.odometer_reports
  where company_id=cid and vehicle_id=vid order by submitted_at desc,id desc limit 150) t
 left join auth.users su on su.id=t.submitted_by
 left join auth.users ru on ru.id=t.reviewed_by;
 return payload;
end $function$;

revoke all on function public.xrmovi_mileage_readings(uuid,uuid) from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_mileage_readings(uuid,uuid) to authenticated;

CREATE OR REPLACE FUNCTION public.xrmovi_mileage_submit_admin(cid uuid, vid uuid, p_meter numeric, p_note text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v xrmovi.vehicles%rowtype; rule xrmovi.vehicle_mileage_rules%rowtype;
 is_free boolean; previous timestamptz; days numeric; limit_km numeric; reason text; status_ text;
begin
 perform xrmovi.assert_manual_operation(cid,'mileage','create');
 perform xrmovi.assert_manual_vehicle_writable(cid,vid);
 if p_meter is null or p_meter::text in ('NaN','Infinity','-Infinity')
  or p_meter<0 or p_meter>10000000 then
  raise exception 'KM total inválido' using errcode='22023';end if;
 select * into v from xrmovi.vehicles where id=vid and company_id=cid for update;
 if not found then raise exception 'Veículo não encontrado' using errcode='22023';end if;
 is_free := not xrmovi.company_is_paid(cid);
 if is_free and p_meter < coalesce(v.odometer_value,0) then
  raise exception 'A leitura manual não pode ser inferior ao KM atual.' using errcode='22023';
 end if;
 select * into rule from xrmovi.vehicle_mileage_rules where company_id=cid and vehicle_id=vid;
 previous:=coalesce(rule.last_meter_at,v.created_at);
 days:=greatest(1,extract(epoch from(now()-previous))/86400);
 limit_km:=coalesce(rule.weekly_max_km,2500)*greatest(1,days/7);
 reason:=case when p_meter<coalesce(v.odometer_value,0) then 'Leitura abaixo do KM confirmado'
  when not is_free and p_meter-coalesce(v.odometer_value,0)>limit_km then 'Variação acima do limite semanal configurado'
  else null end;
 status_:=case when reason is null then 'accepted' else 'pending' end;
 insert into xrmovi.odometer_reports(
   company_id,vehicle_id,meter,source,status,alert_reason,review_note,
   applied_meter,baseline_meter,submitted_by
 ) values(
   cid,vid,p_meter,'admin',status_,reason,left(coalesce(p_note,''),500),
   case when reason is null then p_meter else null end,v.odometer_value,auth.uid()
 );
 if reason is null then
  update xrmovi.vehicles set odometer_value=p_meter where id=vid and company_id=cid;
  insert into xrmovi.vehicle_mileage_rules(company_id,vehicle_id,last_meter_at)
   values(cid,vid,now())
   on conflict(vehicle_id) do update set last_meter_at=excluded.last_meter_at,updated_at=now();
 end if;
 return jsonb_build_object('status',status_,'reason',reason,
  'previous_meter',v.odometer_value,'submitted_meter',p_meter);
end $function$;

revoke all on function public.xrmovi_mileage_submit_admin(uuid,uuid,numeric,text) from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_mileage_submit_admin(uuid,uuid,numeric,text) to authenticated;

CREATE OR REPLACE FUNCTION public.xrmovi_oil_complete(cid uuid, vid uuid, p_meter numeric, p_date date, p_oil_type text, p_cost numeric, p_notes text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r xrmovi.vehicle_mileage_rules; v xrmovi.vehicles; is_free boolean;
begin
 perform xrmovi.assert_manual_operation(cid,'oil','create');
 perform xrmovi.assert_manual_vehicle_writable(cid,vid);
 select * into v from xrmovi.vehicles where id=vid and company_id=cid for update;
 if not found then raise exception 'Veículo não encontrado';end if;
 select * into r from xrmovi.vehicle_mileage_rules where company_id=cid and vehicle_id=vid for update;
 is_free := not xrmovi.company_is_paid(cid);
 if not is_free and r.oil_interval_km is null then raise exception 'Configure o intervalo de troca de óleo antes de concluir';end if;
 if p_meter is null or p_meter<0 or p_meter>10000000 or p_meter>coalesce(v.odometer_value,0)+10000 then raise exception 'KM da troca inconsistente';end if;
 if p_date is null or p_date>current_date then raise exception 'Data da troca inválida';end if;
 if p_cost is not null and p_cost<0 then raise exception 'Custo inválido';end if;
 insert into xrmovi.oil_change_history(company_id,vehicle_id,completed_meter,completed_on,interval_km,oil_type,cost,notes,actor_id)
 values(cid,vid,p_meter,p_date,r.oil_interval_km,left(coalesce(p_oil_type,r.oil_type,''),120),p_cost,left(coalesce(p_notes,''),1000),auth.uid());
 if not is_free then
 update xrmovi.vehicle_mileage_rules set oil_last_change_km=p_meter,oil_next_due_km=p_meter+r.oil_interval_km,
 oil_type=left(coalesce(nullif(trim(p_oil_type),''),oil_type,''),120),updated_at=now() where vehicle_id=vid and company_id=cid;
 end if;
 return jsonb_build_object('next_due_km',case when not is_free then p_meter+r.oil_interval_km end);
end $function$;

revoke all on function public.xrmovi_oil_complete(uuid,uuid,numeric,date,text,numeric,text) from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_oil_complete(uuid,uuid,numeric,date,text,numeric,text) to authenticated;

CREATE OR REPLACE FUNCTION public.xrmovi_oil_history(cid uuid, vid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare out jsonb;
begin
 perform xrmovi.assert_manual_operation(cid,'oil','view');
 select coalesce(jsonb_agg(jsonb_build_object('completed_on',h.completed_on,
  'completed_meter',h.completed_meter,'interval_km',h.interval_km,'oil_type',h.oil_type,
  'cost',h.cost,'notes',h.notes,'created_at',h.created_at) order by h.completed_on desc,h.created_at desc),'[]'::jsonb)
 into out from xrmovi.oil_change_history h where h.company_id=cid and h.vehicle_id=vid;
 return out;
end $function$;

revoke all on function public.xrmovi_oil_history(uuid,uuid) from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_oil_history(uuid,uuid) to authenticated;
