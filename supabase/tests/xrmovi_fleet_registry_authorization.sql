begin;
do $test$
declare
  owner_id uuid := gen_random_uuid();
  employee uuid := gen_random_uuid();
  company uuid;
  primary_vehicle uuid;
  archive_vehicle uuid;
  signup jsonb;
  context_data jsonb;
begin
  insert into auth.users(id,email,email_confirmed_at) values
    (owner_id,'registry-owner@example.invalid',now()),(employee,'registry-employee@example.invalid',now());
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  signup := public.xrmovi_freemium_register('Cadastro Free');
  company := (signup->>'company_id')::uuid;
  primary_vehicle := public.xrmovi_add_vehicle(company,'TESTA01','Veículo sintético');
  archive_vehicle := public.xrmovi_add_vehicle(company,'TESTA02','Veículo preservado');
  perform public.xrmovi_driver_save(company,null,'Motorista de cadastro','','','',null,true,'',null);
  if jsonb_array_length(public.xrmovi_my_vehicles(company)) <> 2 or jsonb_array_length(public.xrmovi_drivers_list(company)) <> 1 then
    raise exception 'Free owner could not record or read basic registry data';
  end if;
  perform public.xrmovi_free_capacity_select(company,array[primary_vehicle],'{}');
  begin
    perform public.xrmovi_save_vehicle(company,archive_vehicle,'TESTA02','Marca','Modelo','Leve',null,null,1,'','');
    raise exception 'Editing of unselected vehicle allowed';
  exception when insufficient_privilege then null; end;

  perform public.xrmovi_start_trial(company);
  insert into xrmovi.memberships(company_id,user_id,role) values(company,employee,'collaborator');
  insert into xrmovi.staff_members(company_id,user_id,full_name) values(company,employee,'Equipe de cadastro');
  perform public.xrmovi_staff_set_access(company,employee,'collaborator','[{"module":"vehicles","operation":"view"}]');
  perform set_config('request.jwt.claim.sub',employee::text,true);
  context_data := public.xrmovi_app_access_context();
  if context_data->'companies'->0->>'role' is distinct from 'collaborator' or
    jsonb_array_length(context_data->'companies'->0->'permissions') <> 1 or jsonb_array_length(public.xrmovi_my_vehicles(company)) <> 2 then
    raise exception 'Employee access context does not match delegated read-only operation';
  end if;
  begin
    perform public.xrmovi_my_vehicles(gen_random_uuid());
    raise exception 'An employee read another company';
  exception when insufficient_privilege then null; end;
  begin
    perform public.xrmovi_drivers_list(company);
    raise exception 'Read-only vehicle access also granted driver access';
  exception when insufficient_privilege then null; end;
  begin
    perform public.xrmovi_add_vehicle(company,'TESTA03','Mutação indevida');
    raise exception 'Read-only vehicle access granted writes';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  perform public.xrmovi_staff_set_status(company,employee,'blocked','Bloqueio sintético');
  perform set_config('request.jwt.claim.sub',employee::text,true);
  begin
    perform public.xrmovi_my_vehicles(company);
    raise exception 'A blocked employee retained read access';
  exception when insufficient_privilege then null; end;
end;
$test$;
rollback;
