create or replace function xrmovi.company_qr_enabled(cid uuid)
returns boolean language sql stable security invoker set search_path = ''
as $function$
  select exists (
    select from xrmovi.account_companies ac
    cross join lateral xrmovi.billing_account_commercial_access(ac.account_id) commercial
    where ac.company_id=cid and xrmovi.tier_entitles(commercial.tier_code,'qr')
      and xrmovi.tier_entitles(commercial.tier_code,'driver_submissions')
  );
$function$;
revoke all on function xrmovi.company_qr_enabled(uuid) from public,anon,authenticated,service_role;

insert into xrmovi.staff_permissions(company_id,user_id,module,operation)
select m.company_id,m.user_id,defaults.module,defaults.operation
from xrmovi.memberships m join xrmovi.staff_members s using(company_id,user_id)
cross join (values ('qr','view'),('qr','edit'),('approvals','view'),('approvals','approve'),
 ('driver_submissions','view'),('alerts','view'),('alerts','edit'),
 ('automations','view'),('automations','edit'),('bulk_operations','edit')) defaults(module,operation)
where m.role='manager' or (m.role='driver' and defaults.operation='view'
  and defaults.module in ('alerts','automations'))
on conflict do nothing;

CREATE OR REPLACE FUNCTION public.xrmovi_driver_service_pending(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
 perform xrmovi.assert_manual_operation(cid,'approvals','view');
 select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'vehicle_id',s.vehicle_id,'plate',v.plate,'kind',s.kind,'driver',s.driver_name,'date',s.event_date,'meter',s.meter,'liters',s.liters,'cost',s.total_cost,'station',s.station,'oil_type',s.oil_type,'notes',s.notes,'photo_path',case when xrmovi.staff_actor_has_permission(cid,auth.uid(),'attachments','view') then s.photo_path end,'created_at',s.created_at) order by s.created_at desc),'[]'::jsonb) into result
 from xrmovi.driver_service_submissions s join xrmovi.vehicles v on v.id=s.vehicle_id and v.company_id=s.company_id where s.company_id=cid and s.status='pending';
 return result;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_driver_service_review(cid uuid, submission_id uuid, decision text, reason text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s xrmovi.driver_service_submissions%rowtype;
begin
 perform xrmovi.assert_manual_operation(cid,'approvals','approve');
 if decision is null or decision not in ('approve','reject') or length(trim(coalesce(reason,'')))<4 then raise exception 'Informe a decisão e uma justificativa com pelo menos 4 caracteres';end if;
 select * into s from xrmovi.driver_service_submissions where id=submission_id and company_id=cid and status='pending' for update;
 if not found then raise exception 'Registro pendente não encontrado';end if;
 if decision='approve' then
  if s.kind='fuel' then
   perform public.xrmovi_fuel_save_v2(cid,s.vehicle_id,s.event_date,s.liters,s.total_cost,s.meter,s.station,concat('Motorista: ',s.driver_name,'. ',coalesce(s.notes,'')),false);
  else
   perform public.xrmovi_oil_complete(cid,s.vehicle_id,s.meter,s.event_date,s.oil_type,s.total_cost,concat('Motorista: ',s.driver_name,'. ',coalesce(s.notes,'')));
  end if;
 end if;
 update xrmovi.driver_service_submissions set status=case when decision='approve' then 'approved' else 'rejected' end,reviewed_at=now(),reviewed_by=auth.uid(),review_reason=left(trim(reason),500) where id=s.id;
 return true;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_mileage_audit(cid uuid, p_limit integer DEFAULT 200)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare payload jsonb;
begin
 perform xrmovi.assert_manual_operation(cid,'activities','view');
 perform xrmovi.assert_manual_operation(cid,'mileage','view');
 if p_limit is null or p_limit<1 or p_limit>500 then
  raise exception 'Limite de consulta inválido.' using errcode='22023';end if;
 select coalesce(jsonb_agg(jsonb_build_object(
   'id',t.id,'vehicle_id',t.vehicle_id,'plate',v.plate,
   'meter',t.meter,'applied_meter',t.applied_meter,
   'baseline_meter',t.baseline_meter,'review_from_meter',t.review_from_meter,
   'driver_name',t.driver_name,'source',t.source,'status',t.status,
   'submitted_at',t.submitted_at,'reviewed_at',t.reviewed_at,
   'submitter_email',su.email,'reviewer_email',ru.email,
   'reason',t.alert_reason,'review_note',t.review_note,
   'photo',case when xrmovi.staff_actor_has_permission(cid,auth.uid(),'attachments','view') then t.photo_path end
 ) order by t.submitted_at desc,t.id desc),'[]'::jsonb) into payload
 from (select * from xrmovi.odometer_reports where company_id=cid
   order by submitted_at desc,id desc limit p_limit) t
 join xrmovi.vehicles v on v.id=t.vehicle_id and v.company_id=t.company_id
 left join auth.users su on su.id=t.submitted_by
 left join auth.users ru on ru.id=t.reviewed_by;
 return payload;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_mileage_bulk_review(cid uuid, report_ids uuid[], p_decision text, p_reason text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 count_selected integer;
 valid_count integer;
 item record;
 current_meter numeric;
 done integer:=0;
begin
 perform xrmovi.assert_manual_operation(cid,'bulk_operations','edit');
 perform xrmovi.assert_manual_operation(cid,'approvals','approve');
 if p_decision not in ('accept','reject') then
   raise exception 'Ação de conferência inválida' using errcode='22023';
 end if;
 count_selected:=coalesce(cardinality(report_ids),0);
 if count_selected<1 or count_selected>100 or
    (select count(distinct x) from unnest(report_ids) as x)<>count_selected then
   raise exception 'Selecione de 1 a 100 leituras distintas' using errcode='22023';
 end if;
 if char_length(trim(coalesce(p_reason,'')))<4 then
   raise exception 'Informe o motivo da aprovação ou rejeição' using errcode='22023';
 end if;
 select count(*) into valid_count
 from xrmovi.odometer_reports r
 where r.id=any(report_ids) and r.company_id=cid and r.status='pending';
 if valid_count<>count_selected then
   raise exception 'Algumas leituras já foram conferidas. Atualize a lista antes de continuar' using errcode='40001';
 end if;
 -- A leitura em lote não pode reduzir o KM confirmado. Uma correção de
 -- hodômetro para um valor menor exige justificativa individual.
 for item in
   select id,vehicle_id,meter from xrmovi.odometer_reports
   where id=any(report_ids) and company_id=cid and status='pending'
   order by vehicle_id,meter,submitted_at,id
 loop
   if p_decision='accept' then
     select odometer_value into current_meter
     from xrmovi.vehicles where id=item.vehicle_id and company_id=cid for update;
     if item.meter < current_meter then
       raise exception 'Não é seguro aprovar em lote: existe leitura abaixo do KM confirmado. Rejeite a leitura ou corrija individualmente.'
         using errcode='22023';
     end if;
   end if;
   perform public.xrmovi_mileage_review(cid,item.id,p_decision,null,
      left(trim(p_reason),500));
   done:=done+1;
 end loop;
 return jsonb_build_object('reviewed',done,'status',case when p_decision='accept' then 'accepted' else 'rejected' end);
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_mileage_dashboard(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 payload jsonb;
 actor uuid := auth.uid();
 can_alert boolean; can_automate boolean; can_review boolean; can_view_photo boolean;
 can_view_driver boolean; can_use_qr boolean;
begin
 if not (xrmovi.staff_actor_has_permission(cid,actor,'mileage','view')
   or xrmovi.staff_actor_has_permission(cid,actor,'oil','view')) then
  raise exception 'Quilometragem e óleo indisponíveis para este vínculo.' using errcode='42501';
 end if;
 can_alert := xrmovi.staff_actor_has_permission(cid,actor,'alerts','view');
 can_automate := xrmovi.staff_actor_has_permission(cid,actor,'automations','view');
 can_review := xrmovi.staff_actor_has_permission(cid,actor,'approvals','view');
 can_view_photo := xrmovi.staff_actor_has_permission(cid,actor,'attachments','view');
 can_view_driver := xrmovi.staff_actor_has_permission(cid,actor,'drivers','view');
 can_use_qr := xrmovi.staff_actor_has_permission(cid,actor,'qr','view') and xrmovi.company_qr_enabled(cid);
 select jsonb_build_object(
  'weekday',case when can_automate then coalesce((select reminder_weekday from xrmovi.mileage_settings s where s.company_id=cid),1) end,
  'vehicles',coalesce((
   select jsonb_agg(jsonb_build_object(
    'id',v.id,'plate',v.plate,'model',v.model,'category',v.category,'meter',v.odometer_value,
    'driver',case when can_view_driver then d.name end,'interval_km',case when can_alert then r.oil_interval_km end,'next_due_km',case when can_alert then r.oil_next_due_km end,
    'last_change_km',case when can_alert then r.oil_last_change_km end,'oil_type',case when can_alert then r.oil_type end,
    'warn_before_km',case when can_alert then coalesce(r.warn_before_km,500) end,
    'weekly_max_km',case when can_automate then coalesce(r.weekly_max_km,2500) end,
    'last_meter_at',coalesce(r.last_meter_at,(select max(submitted_at) from xrmovi.odometer_reports z where z.company_id=cid and z.vehicle_id=v.id and z.status='accepted')),
    'last_report_at',(select max(submitted_at) from xrmovi.odometer_reports z where z.company_id=cid and z.vehicle_id=v.id and z.status='accepted'),
    'qr_token',case when can_use_qr and v.status<>'Inativo' then r.qr_token end,
    'oil_status',case when not can_alert or r.oil_next_due_km is null then 'unconfigured'
       when coalesce(v.odometer_value,0)>=r.oil_next_due_km then 'overdue'
       when coalesce(v.odometer_value,0)>=r.oil_next_due_km-coalesce(r.warn_before_km,500) then 'soon'
       else 'ok' end
   ) order by v.plate)
   from xrmovi.vehicles v
   left join xrmovi.vehicle_mileage_rules r on r.vehicle_id=v.id and r.company_id=cid
   left join xrmovi.drivers d on d.id=v.driver_id and d.company_id=cid
   where v.company_id=cid
  ),'[]'::jsonb),
  'pending',coalesce((
   select jsonb_agg(jsonb_build_object('id',p.id,'vehicle_id',p.vehicle_id,'plate',v.plate,
      'meter',p.meter,'current_meter',v.odometer_value,'driver_name',p.driver_name,
      'reason',p.alert_reason,'submitted_at',p.submitted_at,'photo',case when can_view_photo then p.photo_path end)
      order by p.submitted_at desc)
   from xrmovi.odometer_reports p join xrmovi.vehicles v on v.id=p.vehicle_id and v.company_id=p.company_id
   where can_review and p.company_id=cid and p.status='pending'
  ),'[]'::jsonb)
 ) into payload;
 return payload;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_mileage_qr_rotate(cid uuid, vid uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare token uuid;
begin
 perform xrmovi.assert_manual_operation(cid,'qr','edit');
 if not xrmovi.company_qr_enabled(cid) then
  raise exception 'QR Code indisponível no plano.' using errcode='42501';
 end if;
 if not exists (select from xrmovi.vehicles v where v.company_id=cid and v.id=vid and v.status<>'Inativo') then
  raise exception 'Selecione um veículo ativo.' using errcode='22023';
 end if;
 insert into xrmovi.vehicle_mileage_rules(company_id,vehicle_id)
 values(cid,vid) on conflict(vehicle_id) do update set qr_token=gen_random_uuid(),updated_at=now()
 where xrmovi.vehicle_mileage_rules.company_id=cid returning qr_token into token;
 return token;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_mileage_review(cid uuid, p_report uuid, p_decision text, p_corrected numeric, p_reason text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 rep xrmovi.odometer_reports%rowtype;
 current_meter numeric; accepted_meter numeric;
begin
 perform xrmovi.assert_manual_operation(cid,'approvals','approve');
 if p_decision not in ('accept','reject') then
  raise exception 'Decisão inválida' using errcode='22023';end if;
 if length(trim(coalesce(p_reason,'')))<4 then
  raise exception 'Informe um motivo com pelo menos 4 caracteres.' using errcode='22023';end if;
 select * into rep from xrmovi.odometer_reports
 where id=p_report and company_id=cid and status='pending' for update;
 if not found then raise exception 'Leitura pendente não encontrada. Atualize os dados.' using errcode='40001';end if;
 select v.odometer_value into current_meter from xrmovi.vehicles v
 where v.id=rep.vehicle_id and v.company_id=cid for update;
 if not found then raise exception 'Veículo não encontrado.' using errcode='22023';end if;
 accepted_meter:=coalesce(p_corrected,rep.meter);
 if p_decision='accept' then
  if accepted_meter is null or accepted_meter::text in ('NaN','Infinity','-Infinity')
   or accepted_meter<0 or accepted_meter>10000000 then
   raise exception 'Informe um KM TOTAL válido para confirmar.' using errcode='22023';end if;
  if accepted_meter<current_meter then
   raise exception 'BLOQUEADO: % km é menor que o KM confirmado (% km). Informe o KM TOTAL correto, não o acréscimo. Se percorreu mais % km, some esse valor ao KM atual antes de aprovar.',
     accepted_meter,current_meter,rep.meter using errcode='22023';
  end if;
 end if;
 update xrmovi.odometer_reports set
  status=case when p_decision='accept' then 'accepted' else 'rejected' end,
  reviewed_at=now(),reviewed_by=auth.uid(),review_note=left(trim(p_reason),500),
  review_from_meter=current_meter,
  applied_meter=case when p_decision='accept' then accepted_meter else null end
 where id=p_report and company_id=cid;
 if p_decision='accept' then
  update xrmovi.vehicles set odometer_value=accepted_meter
  where id=rep.vehicle_id and company_id=cid;
  update xrmovi.vehicle_mileage_rules set last_meter_at=now(),updated_at=now()
  where vehicle_id=rep.vehicle_id and company_id=cid;
 end if;
 return true;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_mileage_rule_save(cid uuid, vid uuid, p_interval numeric, p_next_due numeric, p_last_change numeric, p_oil_type text, p_warning numeric, p_weekly_max numeric)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform xrmovi.assert_manual_operation(cid,'alerts','edit');
 perform xrmovi.assert_manual_operation(cid,'automations','edit');
 if not exists(select 1 from xrmovi.vehicles where id=vid and company_id=cid) then raise exception 'Veículo não encontrado';end if;
 if p_interval is not null and (p_interval<100 or p_interval>1000000) then raise exception 'Intervalo deve estar entre 100 e 1.000.000 km';end if;
 if p_next_due is not null and (p_next_due<0 or p_next_due>10000000) then raise exception 'Próxima troca inválida';end if;
 if coalesce(p_warning,500)<0 or coalesce(p_weekly_max,2500)<100 then raise exception 'Parâmetros de alerta inválidos';end if;
 insert into xrmovi.vehicle_mileage_rules(company_id,vehicle_id,oil_interval_km,oil_next_due_km,oil_last_change_km,oil_type,warn_before_km,weekly_max_km)
 values(cid,vid,p_interval,p_next_due,p_last_change,left(coalesce(p_oil_type,''),120),coalesce(p_warning,500),coalesce(p_weekly_max,2500))
 on conflict(vehicle_id) do update set
 oil_interval_km=excluded.oil_interval_km,oil_next_due_km=excluded.oil_next_due_km,
 oil_last_change_km=excluded.oil_last_change_km,oil_type=excluded.oil_type,
 warn_before_km=excluded.warn_before_km,weekly_max_km=excluded.weekly_max_km,updated_at=now();
 return true;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_mileage_settings_save(cid uuid, weekday integer)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform xrmovi.assert_manual_operation(cid,'automations','edit');
 if weekday is null or weekday<0 or weekday>6 then raise exception 'Dia da semana inválido';end if;
 insert into xrmovi.mileage_settings(company_id,reminder_weekday) values(cid,weekday)
 on conflict(company_id) do update set reminder_weekday=excluded.reminder_weekday,updated_at=now();
 return true;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_qr_service_submit(token uuid, p_kind text, p_driver text, p_date date, p_meter numeric, p_liters numeric, p_cost numeric, p_station text, p_oil_type text, p_notes text, p_photo text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v record; new_id uuid; recent integer; qr_company uuid;
begin
 select r.company_id into qr_company from xrmovi.vehicle_mileage_rules r where r.qr_token=token;
 if not found then raise exception 'QR Code indisponível.' using errcode='42501'; end if;
 perform xrmovi.lock_company_account(qr_company);
 select r.company_id,r.vehicle_id into v from xrmovi.vehicle_mileage_rules r
 where r.qr_token=token and r.company_id=qr_company and xrmovi.company_qr_enabled(r.company_id);
 if not found then raise exception 'QR Code indisponível.' using errcode='42501'; end if;
 if p_kind is null or p_kind not in ('fuel','oil') or length(trim(coalesce(p_driver,''))) not between 2 and 100 or p_date is null or p_date>current_date or p_date<current_date-365 or p_meter is null or p_meter<0 or p_meter>10000000 then raise exception 'Dados inválidos'; end if;
 if p_kind='fuel' and (p_liters is null or p_liters<=0 or p_liters>10000 or p_cost is null or p_cost<0 or p_cost>1000000 or length(trim(coalesce(p_station,'')))<2) then raise exception 'Confira litros, valor e posto';end if;
 if p_kind='oil' and length(trim(coalesce(p_oil_type,'')))<2 then raise exception 'Informe o tipo de óleo';end if;
 -- Match the exact newly uploaded QR proof to the token's vehicle.
 if p_photo is null or p_photo !~ ('^qr-services/' || v.vehicle_id::text ||
   '/[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}[.](jpg|png|webp)$')
   or not exists (
      select 1 from storage.objects o where o.bucket_id='xrmovi-odometer-proof'
        and o.name=p_photo
        and (o.metadata->>'size')::bigint between 100 and 5242880
   ) then raise exception 'Comprovante inválido' using errcode='22023'; end if;
 -- Row lock makes quota atomic under concurrent requests, even across tokens.
 perform 1 from xrmovi.vehicles ve where ve.id=v.vehicle_id and ve.company_id=v.company_id and ve.status<>'Inativo' for update;
 if not found then raise exception 'Veículo inválido' using errcode='22023'; end if;
 select count(*) into recent from xrmovi.driver_service_submissions s
    where s.vehicle_id=v.vehicle_id and s.company_id=v.company_id and s.created_at>now()-interval '1 hour';
 if recent>=12 then
   raise exception 'Limite de comprovantes por veículo atingido. Tente mais tarde.' using errcode='22023';
 end if;
 insert into xrmovi.driver_service_submissions(company_id,vehicle_id,kind,driver_name,event_date,meter,liters,total_cost,station,oil_type,notes,photo_path)
 values(v.company_id,v.vehicle_id,p_kind,trim(p_driver),p_date,p_meter,p_liters,p_cost,left(trim(p_station),150),left(trim(p_oil_type),150),left(trim(p_notes),1000),p_photo) returning id into new_id;
 return new_id;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_qr_submit(token uuid, p_meter numeric, p_driver text, p_photo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v xrmovi.vehicles%rowtype; rule xrmovi.vehicle_mileage_rules%rowtype;
 previous timestamptz; days numeric; limit_km numeric;
 reason text; status_ text; recent integer; qr_company uuid;
begin
 if token is null or p_meter is null or p_meter::text in ('NaN','Infinity','-Infinity')
 or p_meter<0 or p_meter>10000000
 or length(trim(coalesce(p_driver,'')))<2 or length(trim(coalesce(p_driver,'')))>100
 or p_photo is null or length(p_photo)>350 or p_photo !~ '^[-a-z0-9/]+[.](jpg|jpeg|png|webp)$' then
  raise exception 'Dados inválidos para o envio' using errcode='22023';end if;
 select r.company_id into qr_company from xrmovi.vehicle_mileage_rules r where r.qr_token=token;
 if not found then raise exception 'QR Code indisponível.' using errcode='42501';end if;
 perform xrmovi.lock_company_account(qr_company);
 select * into rule from xrmovi.vehicle_mileage_rules where qr_token=token and company_id=qr_company;
 if not found or not xrmovi.company_qr_enabled(qr_company) then
  raise exception 'QR Code indisponível.' using errcode='42501';
 end if;
 -- Reject filenames from other vehicles or nonexistent files.
 if p_photo !~ ('^qr/' || rule.vehicle_id::text ||
   '/[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}[.](jpg|png|webp)$')
   or not exists(
      select 1 from storage.objects o where o.bucket_id='xrmovi-odometer-proof'
        and o.name=p_photo
        and (o.metadata->>'size')::bigint between 100 and 5242880
   ) then raise exception 'Foto inválida ou inexistente' using errcode='22023';end if;
 -- Lock vehicle before counting, avoiding concurrent 6/hour bypass.
 select * into v from xrmovi.vehicles where id=rule.vehicle_id and company_id=rule.company_id and status<>'Inativo' for update;
 if not found then raise exception 'Veículo inválido' using errcode='22023'; end if;
 select count(*) into recent from xrmovi.odometer_reports
 where vehicle_id=rule.vehicle_id and company_id=rule.company_id and source='qr' and submitted_at>now()-interval '1 hour';
 if recent>=6 then raise exception 'Limite de envios atingido. Tente novamente mais tarde.';end if;
 previous:=coalesce(rule.last_meter_at,v.created_at);
 days:=greatest(1,extract(epoch from(now()-previous))/86400);
 limit_km:=rule.weekly_max_km*greatest(1,days/7);
 reason:=case when p_meter<coalesce(v.odometer_value,0) then 'Leitura inferior à quilometragem confirmada'
  when p_meter-coalesce(v.odometer_value,0)>limit_km then 'Quilometragem acima do limite semanal configurado'
  else null end;
 status_:='pending';
 reason:=coalesce(reason,'Aguardando aprovação do gestor e conferência da foto');
 insert into xrmovi.odometer_reports(
   company_id,vehicle_id,meter,source,driver_name,photo_path,status,alert_reason,
   applied_meter,baseline_meter,submitted_by
 ) values(
   rule.company_id,rule.vehicle_id,p_meter,'qr',left(trim(p_driver),100),p_photo,status_,reason,
   case when reason is null then p_meter else null end,v.odometer_value,null
 );
 -- Leituras do motorista permanecem pendentes até decisão autenticada do gestor.
 return jsonb_build_object('status',status_,'reason',reason);
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_qr_vehicle_info(token uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v jsonb;
begin
 select jsonb_build_object('id',v.id,'plate',v.plate,'model',v.model,'category',v.category) into v
 from xrmovi.vehicle_mileage_rules r join xrmovi.vehicles v on v.id=r.vehicle_id and v.company_id=r.company_id
 where r.qr_token=token and v.status<>'Inativo' and xrmovi.company_qr_enabled(r.company_id);
 return v;
end $function$;

revoke all on function public.xrmovi_driver_service_pending(uuid) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_driver_service_pending(uuid) to authenticated;
revoke all on function public.xrmovi_driver_service_review(uuid,uuid,text,text) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_driver_service_review(uuid,uuid,text,text) to authenticated;
revoke all on function public.xrmovi_mileage_audit(uuid,integer) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_mileage_audit(uuid,integer) to authenticated;
revoke all on function public.xrmovi_mileage_bulk_review(uuid,uuid[],text,text) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_mileage_bulk_review(uuid,uuid[],text,text) to authenticated;
revoke all on function public.xrmovi_mileage_dashboard(uuid) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_mileage_dashboard(uuid) to authenticated;
revoke all on function public.xrmovi_mileage_qr_rotate(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_mileage_qr_rotate(uuid,uuid) to authenticated;
revoke all on function public.xrmovi_mileage_review(uuid,uuid,text,numeric,text) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_mileage_review(uuid,uuid,text,numeric,text) to authenticated;
revoke all on function public.xrmovi_mileage_rule_save(uuid,uuid,numeric,numeric,numeric,text,numeric,numeric) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_mileage_rule_save(uuid,uuid,numeric,numeric,numeric,text,numeric,numeric) to authenticated;
revoke all on function public.xrmovi_mileage_settings_save(uuid,integer) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_mileage_settings_save(uuid,integer) to authenticated;
revoke all on function public.xrmovi_qr_service_submit(uuid,text,text,date,numeric,numeric,numeric,text,text,text,text) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_qr_service_submit(uuid,text,text,date,numeric,numeric,numeric,text,text,text,text) to service_role;
revoke all on function public.xrmovi_qr_submit(uuid,numeric,text,text) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_qr_submit(uuid,numeric,text,text) to service_role;
revoke all on function public.xrmovi_qr_vehicle_info(uuid) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_qr_vehicle_info(uuid) to service_role;
