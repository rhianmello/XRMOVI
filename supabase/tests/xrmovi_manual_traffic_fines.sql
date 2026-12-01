begin;
do $test$
declare
  owner_id uuid := gen_random_uuid();
  staff_id uuid := gen_random_uuid();
  company uuid;
  kept uuid;
  archived uuid;
  fine uuid;
  driver_id uuid;
  data jsonb;
begin
  insert into auth.users(id,email,email_confirmed_at) values
    (owner_id,'manual-fines@example.invalid',now()),(staff_id,'fines-observer@example.invalid',now());
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  company := (public.xrmovi_freemium_register('Multas Free')->>'company_id')::uuid;
  kept := public.xrmovi_add_vehicle(company,'TESTF01','Operacional');
  archived := public.xrmovi_add_vehicle(company,'TESTF02','Excedente');
  driver_id := public.xrmovi_driver_save(company,null,'Motorista de teste',null,null,null,null,true,null,null);
  fine := public.xrmovi_traffic_fine_save(company,null,kept,driver_id,'AUTO123','Órgão',null,
    'Multa manual',current_date,null,null,100,null,null,null,null,'company','paid',current_date,null,null,null);
  data := public.xrmovi_traffic_fines_list(company)->0;
  if (data->>'id')::uuid is distinct from fine or data->>'expense_id' is null
    or jsonb_array_length(public.xrmovi_expenses_list(company)) <> 1 then
    raise exception 'Basic Free fines or their accounting were unavailable';
  end if;
  begin
    perform public.xrmovi_traffic_fine_history(company,fine);
    raise exception 'Free read Premium audit records';
  exception when insufficient_privilege then null; end;
  perform public.xrmovi_free_capacity_select(company,array[kept],array[driver_id]);
  begin
    perform public.xrmovi_traffic_fine_save(company,null,archived,null,'AUTO222','Órgão',null,
      'Multa sem autorização',current_date,null,null,100,null,null,null,null,'company','pending',null,null,null,null);
    raise exception 'An archived vehicle accepted a fine';
  exception when insufficient_privilege then null; end;

  perform public.xrmovi_start_trial(company);
  if jsonb_array_length(public.xrmovi_traffic_fine_history(company,fine)) <> 1 then
    raise exception 'Premium trial could not read the preserved fine audit';
  end if;
  insert into xrmovi.memberships(company_id,user_id,role) values(company,staff_id,'collaborator');
  insert into xrmovi.staff_members(company_id,user_id,full_name) values(company,staff_id,'Observador de multas');
  perform public.xrmovi_staff_set_access(company,staff_id,'collaborator',
    '[{"module":"fines","operation":"view"},{"module":"activities","operation":"view"}]');
  perform set_config('request.jwt.claim.sub',staff_id::text,true);
  data := public.xrmovi_traffic_fines_list(company)->0;
  if (data->>'id')::uuid is distinct from fine or data->>'driver_id' is not null
    or data->>'driver_name' is not null or data->>'expense_id' is not null then
    raise exception 'Fine read exposed private driver or linked expense data';
  end if;
  data := public.xrmovi_traffic_fine_history(company,fine)->0->'after';
  if data ?| array['driver_id','expense_id'] or data->>'id' is null then
    raise exception 'Fine changes exposed private associations';
  end if;
  if has_table_privilege('authenticated','xrmovi.traffic_fines','SELECT')
    or has_table_privilege('authenticated','xrmovi.traffic_fine_changes','SELECT') then
    raise exception 'Direct table grants can bypass RPC permissions';
  end if;
end
$test$;
rollback;
