begin;
do $test$
declare
  owner_id uuid := gen_random_uuid();
  staff_id uuid := gen_random_uuid();
  company uuid;
  vehicle uuid;
  work_order uuid;
  material uuid;
  template_id uuid;
  item_id uuid;
  entry uuid;
begin
  insert into auth.users(id,email,email_confirmed_at) values
    (owner_id,'operations-owner@example.invalid',now()),(staff_id,'operations-staff@example.invalid',now());
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  company := (public.xrmovi_freemium_register('Operações Pro')->>'company_id')::uuid;
  vehicle := public.xrmovi_add_vehicle(company,'TESTPR1','Operacional');
  begin
    perform public.xrmovi_os_list(company);
    raise exception 'Free read Premium work orders';
  exception when insufficient_privilege then null; end;
  begin
    perform public.xrmovi_operations_list(company,'almoxarifado');
    raise exception 'Free read Premium inventory';
  exception when insufficient_privilege then null; end;
  perform public.xrmovi_start_trial(company);
  work_order := public.xrmovi_os_save(company,null,'Ordem Pro','', 'frota','media','aberta',
    vehicle,null,null,null,10,0);
  material := public.xrmovi_operations_save(company,null,'almoxarifado','Peça teste','',null,
    null,null,null,null,10,1,'un',8,work_order);
  template_id := public.xrmovi_operations_save(company,null,'checklists','Vistoria teste','',null,
    null,null,null,null,0,0,null,0,null);
  item_id := public.xrmovi_checklist_item_add(company,template_id,'Conferir documentação');
  if (select vehicle_id from public.xrmovi_os_list(company)) is distinct from vehicle
    or public.xrmovi_stock_move(company,material,work_order,'saida',2,'Instalação') is distinct from 8::numeric then
    raise exception 'Existing Pro order or stock operations failed';
  end if;

  insert into xrmovi.memberships(company_id,user_id,role) values(company,staff_id,'collaborator');
  insert into xrmovi.staff_members(company_id,user_id,full_name) values(company,staff_id,'Operador de estoque');
  perform public.xrmovi_staff_set_access(company,staff_id,'collaborator',
    '[{"module":"stock_management","operation":"view"},{"module":"checklist_responses","operation":"create"}]');
  perform set_config('request.jwt.claim.sub',staff_id::text,true);
  if (select linked_order_id from public.xrmovi_operations_list(company,'almoxarifado')) is not null
    or (select order_id from public.xrmovi_stock_history(company,material)) is not null then
    raise exception 'Inventory read exposed unrelated work orders';
  end if;
  entry := public.xrmovi_checklist_answer_add(company,item_id,null,'conforme','Resultado de homologação');
  if entry is null then raise exception 'An answer grant failed to register an answer'; end if;
  begin
    perform public.xrmovi_operations_save(company,null,'checklists','Modelo indevido','',null,
      null,null,null,null,0,0,null,0,null);
    raise exception 'A checklist answer grant also granted template creation';
  exception when insufficient_privilege then null; end;
  begin
    perform public.xrmovi_stock_move(company,material,null,'saida',2,'Sem autorização');
    raise exception 'A stock view grant also granted mutations';
  exception when insufficient_privilege then null; end;
end
$test$;
rollback;
