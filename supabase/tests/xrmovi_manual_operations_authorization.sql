begin;
do $test$
declare
  owner_id uuid := gen_random_uuid();
  employee uuid := gen_random_uuid();
  company uuid;
  primary_vehicle uuid;
  archive_vehicle uuid;
  fuel uuid;
  maintenance uuid;
  signup jsonb;
begin
  insert into auth.users(id,email,email_confirmed_at) values
    (owner_id,'manual-owner@example.invalid',now()),(employee,'manual-employee@example.invalid',now());
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  signup := public.xrmovi_freemium_register('Operações Free');
  company := (signup->>'company_id')::uuid;
  primary_vehicle := public.xrmovi_add_vehicle(company,'TESTB01','Veículo ativo');
  archive_vehicle := public.xrmovi_add_vehicle(company,'TESTB02','Veículo arquivado');
  fuel := public.xrmovi_fuel_save_v2(company,primary_vehicle,current_date,10,50,100,'Posto','Registro manual',false);
  maintenance := public.xrmovi_maintenance_save(company,primary_vehicle,'Revisão planejada',current_date,null,'');
  perform public.xrmovi_maintenance_record(company,maintenance,0,120,110,100,true);
  perform public.xrmovi_expense_save(company,null,primary_vehicle,'outros','Despesa manual',current_date,null,10,null,'',null);
  if (public.xrmovi_fuel_details(company,fuel)->>'cost')::numeric is distinct from 50
    or jsonb_array_length(public.xrmovi_maintenance_list(company)) <> 1
    or jsonb_array_length(public.xrmovi_expenses_list(company)) <> 1
    or xrmovi.staff_actor_has_permission(company,owner_id,'financial_reports','view') then
    raise exception 'Basic manual records were inaccessible or exposed professional permissions';
  end if;
  perform public.xrmovi_free_capacity_select(company,array[primary_vehicle],'{}');
  begin
    perform public.xrmovi_fuel_update_v2(company,fuel,archive_vehicle,current_date,10,60,100,'Posto','',0,'Alteração inválida',false);
    raise exception 'Manual record was moved to an archived vehicle';
  exception when insufficient_privilege then null; end;

  perform public.xrmovi_start_trial(company);
  insert into xrmovi.memberships(company_id,user_id,role) values(company,employee,'collaborator');
  insert into xrmovi.staff_members(company_id,user_id,full_name) values(company,employee,'Registro de combustível');
  perform public.xrmovi_staff_set_access(company,employee,'collaborator','[{"module":"fuel","operation":"create"}]');
  perform set_config('request.jwt.claim.sub',employee::text,true);
  perform public.xrmovi_fuel_save_v2(company,primary_vehicle,current_date,5,25,null,null,'',false);
  begin
    perform public.xrmovi_fuel_details(company,fuel);
    raise exception 'A create-only permission also granted read access';
  exception when insufficient_privilege then null; end;
  begin
    perform public.xrmovi_fuel_update_v2(company,fuel,primary_vehicle,current_date,10,60,100,'Posto','',0,'Alteração indevida',false);
    raise exception 'A create-only permission also granted edits';
  exception when insufficient_privilege then null; end;
end;
$test$;
rollback;
