begin;
do $test$
declare
  owner_id uuid := gen_random_uuid();
  staff_id uuid := gen_random_uuid();
  company uuid;
  vehicle uuid;
  fuel uuid;
  maintenance uuid;
begin
  insert into auth.users(id,email,email_confirmed_at) values
    (owner_id,'audit-owner@example.invalid',now()),(staff_id,'audit-staff@example.invalid',now());
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  company := (public.xrmovi_freemium_register('Exportação')->>'company_id')::uuid;
  vehicle := public.xrmovi_add_vehicle(company,'TESTAU1','Operacional');
  fuel := public.xrmovi_fuel_save_v2(company,vehicle,current_date,10,50,100,'Posto','',false);
  maintenance := public.xrmovi_maintenance_save(company,vehicle,'Revisão',current_date,null,'');
  perform public.xrmovi_vehicle_status_update(company,vehicle,'Manutenção');
  if (public.xrmovi_fuel_list(company,current_date,current_date)->0->>'cost')::numeric is distinct from 50
    or not public.xrmovi_authorize_export(company,'basic_csv') then
    raise exception 'Free lost basic fuel read or basic export';
  end if;
  begin
    perform public.xrmovi_fuel_history(company,fuel);
    raise exception 'Free could read detailed source history';
  exception when insufficient_privilege then null; end;
  begin
    perform public.xrmovi_authorize_export(company,'pdf');
    raise exception 'Free could authorize a professional PDF';
  exception when insufficient_privilege then null; end;

  perform public.xrmovi_start_trial(company);
  if not public.xrmovi_authorize_export(company,'pdf_with_photos')
    or not public.xrmovi_authorize_export(company,'financial_csv')
    or jsonb_array_length(public.xrmovi_vehicle_status_history(company,vehicle)) <> 1
    or jsonb_array_length(public.xrmovi_maintenance_history(company,maintenance)) <> 0 then
    raise exception 'Pro history or report export failed';
  end if;
  insert into xrmovi.memberships(company_id,user_id,role) values(company,staff_id,'collaborator');
  insert into xrmovi.staff_members(company_id,user_id,full_name) values(company,staff_id,'Exportação de relatórios');
  perform public.xrmovi_staff_set_access(company,staff_id,'collaborator',
    '[{"module":"pdf_reports","operation":"export"},{"module":"pdf_photos","operation":"export"}]');
  perform set_config('request.jwt.claim.sub',staff_id::text,true);
  if not public.xrmovi_authorize_export(company,'pdf') then
    raise exception 'An eligible report operator could not export the approved format';
  end if;
  begin
    perform public.xrmovi_authorize_export(company,'pdf_with_photos');
    raise exception 'A report grant exposed photos without attachment access';
  exception when insufficient_privilege then null; end;
end
$test$;
rollback;
