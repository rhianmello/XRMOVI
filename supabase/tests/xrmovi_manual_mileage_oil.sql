begin;
do $test$
declare
  owner_id uuid := gen_random_uuid();
  observer_id uuid := gen_random_uuid();
  company uuid;
  selected_vehicle uuid;
  archived_vehicle uuid;
  result jsonb;
begin
  insert into auth.users(id,email,email_confirmed_at) values
    (owner_id,'manual-mileage@example.invalid',now()),(observer_id,'manual-observer@example.invalid',now());
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  company := (public.xrmovi_freemium_register('Quilometragem Free')->>'company_id')::uuid;
  selected_vehicle := public.xrmovi_add_vehicle(company,'TESTM01','Operacional');
  archived_vehicle := public.xrmovi_add_vehicle(company,'TESTM02','Excedente');
  result := public.xrmovi_mileage_submit_admin(company,selected_vehicle,3500,'Registro manual');
  if result->>'status' is distinct from 'accepted' then
    raise exception 'The Free manual reading incorrectly triggered the Premium threshold';
  end if;
  begin
    perform public.xrmovi_mileage_submit_admin(company,selected_vehicle,3000,'Leitura regressiva');
    raise exception 'Free accepted a decreasing reading';
  exception when invalid_parameter_value then null; end;
  result := public.xrmovi_oil_complete(company,selected_vehicle,3500,current_date,'5W30',85,'Troca manual');
  if result->>'next_due_km' is not null
    or (public.xrmovi_oil_history(company,selected_vehicle)->0->>'completed_meter')::numeric is distinct from 3500
    or (public.xrmovi_mileage_readings(company,selected_vehicle)->0->>'applied_meter')::numeric is distinct from 3500 then
    raise exception 'The Free registration did not retain manual history or changed the oil schedule';
  end if;
  perform public.xrmovi_free_capacity_select(company,array[selected_vehicle],'{}');
  begin
    perform public.xrmovi_oil_complete(company,archived_vehicle,100,current_date,'',null,'');
    raise exception 'The archived vehicle accepted an oil change';
  exception when insufficient_privilege then null; end;

  perform public.xrmovi_start_trial(company);
  update xrmovi.vehicle_mileage_rules set oil_interval_km=5000
    where company_id=company and vehicle_id=selected_vehicle;
  result := public.xrmovi_oil_complete(company,selected_vehicle,3500,current_date,'',null,'');
  if (result->>'next_due_km')::numeric is distinct from 8500 then
    raise exception 'The Premium oil schedule was not retained';
  end if;
  update xrmovi.odometer_reports set photo_path='private-reading.jpg'
    where company_id=company and vehicle_id=selected_vehicle;
  insert into xrmovi.memberships(company_id,user_id,role) values(company,observer_id,'collaborator');
  insert into xrmovi.staff_members(company_id,user_id,full_name) values(company,observer_id,'Observador');
  perform public.xrmovi_staff_set_access(company,observer_id,'collaborator','[{"module":"mileage","operation":"view"}]');
  perform set_config('request.jwt.claim.sub',observer_id::text,true);
  result := public.xrmovi_mileage_readings(company,selected_vehicle)->0;
  if result is null or result->>'photo' is not null or result->>'submitter_email' is not null then
    raise exception 'The mileage grant exposed attachments or activity data';
  end if;
  begin
    perform public.xrmovi_oil_history(company,selected_vehicle);
    raise exception 'The mileage grant also granted oil history';
  exception when insufficient_privilege then null; end;
end
$test$;
rollback;
