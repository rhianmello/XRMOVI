begin;
do $test$
declare
  owner_id uuid := gen_random_uuid();
  staff_id uuid := gen_random_uuid();
  other_owner uuid := gen_random_uuid();
  company uuid;
  other_company uuid;
  vehicle uuid;
  other_vehicle uuid;
  page jsonb;
  next_page jsonb;
  cursor_info jsonb;
begin
  insert into auth.users(id,email,email_confirmed_at) values (owner_id,'history-owner@example.invalid',now()),
    (staff_id,'history-reader@example.invalid',now()),(other_owner,'history-other-owner@example.invalid',now());
  perform set_config('request.jwt.claim.sub',other_owner::text,true);
  other_company := (public.xrmovi_freemium_register('Outra empresa')->>'company_id')::uuid;
  other_vehicle := public.xrmovi_add_vehicle(other_company,'TESTH02','Outra empresa');
  perform public.xrmovi_fuel_save_v2(other_company,other_vehicle,current_date,12,70,50,'Outra empresa','Dado privado',false);

  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  company := (public.xrmovi_freemium_register('Histórico Free')->>'company_id')::uuid;
  vehicle := public.xrmovi_add_vehicle(company,'TESTH01','Operacional');
  perform public.xrmovi_fuel_save_v2(company,vehicle,current_date,12,50,100,'Posto Free','Abastecimento',false);
  perform public.xrmovi_oil_complete(company,vehicle,100,current_date,'Óleo',100,'Troca');

  page := public.xrmovi_basic_history(company,current_date,current_date,p_limit=>1);
  cursor_info := page->'next_cursor';
  next_page := public.xrmovi_basic_history(company,current_date,current_date,
    p_before=>(cursor_info->>'date')::date,p_before_kind=>cursor_info->>'kind',
    p_before_id=>(cursor_info->>'id')::uuid,p_limit=>1);
  if jsonb_array_length(page->'records') <> 1 or jsonb_array_length(next_page->'records') <> 1
    or page->'records'->0->>'id' = next_page->'records'->0->>'id'
    or next_page->>'next_cursor' is not null then
    raise exception 'The history cursor lost or duplicated same-date records';
  end if;
  page := public.xrmovi_basic_history(company,p_kind=>'fuel',p_vehicle=>vehicle,p_export=>true);
  if (page->'records'->0->>'amount')::numeric is distinct from 50
    or page->'records'->0->>'plate' is distinct from 'TESTH01'
    or jsonb_array_length(page->'records') <> 1 then
    raise exception 'Free export omitted basic data or ignored filters';
  end if;
  if jsonb_array_length(public.xrmovi_basic_history(company,p_vehicle=>other_vehicle)->'records') <> 0 then
    raise exception 'A vehicle identifier exposed another company’s data';
  end if;
  begin
    perform public.xrmovi_basic_history(other_company,p_export=>true);
    raise exception 'An unrelated company could be exported';
  exception when insufficient_privilege then null; end;

  perform public.xrmovi_start_trial(company);
  insert into xrmovi.memberships(company_id,user_id,role) values(company,staff_id,'collaborator');
  insert into xrmovi.staff_members(company_id,user_id,full_name) values(company,staff_id,'Histórico de combustível');
  perform public.xrmovi_staff_set_access(company,staff_id,'collaborator',
    '[{"module":"history","operation":"view"},{"module":"fuel","operation":"view"}]');
  perform set_config('request.jwt.claim.sub',staff_id::text,true);
  page := public.xrmovi_basic_history(company);
  if jsonb_array_length(page->'records') <> 1 or page->'records'->0->>'kind' is distinct from 'fuel' then
    raise exception 'History allowed records of an ungranted module';
  end if;
  begin
    perform public.xrmovi_basic_history(company,p_export=>true);
    raise exception 'History access also granted the export operation';
  exception when insufficient_privilege then null; end;
  begin
    perform public.xrmovi_basic_history(company,p_before=>current_date);
    raise exception 'History accepted an incomplete cursor';
  exception when invalid_parameter_value then null; end;
end
$test$;
rollback;
