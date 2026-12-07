begin;
do $test$
declare
  owner_id uuid := gen_random_uuid();
  staff_id uuid := gen_random_uuid();
  outsider_id uuid := gen_random_uuid();
  company uuid;
  work_order uuid;
  material uuid;
  checklist uuid;
  item uuid;
  history jsonb;
begin
  insert into auth.users(id,email,email_confirmed_at) values
    (owner_id,'operations-auditor@example.invalid',now()),
    (staff_id,'operations-operator@example.invalid',now()),
    (outsider_id,'operations-outsider@example.invalid',now());
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  company := (public.xrmovi_freemium_register('Auditoria de operações')->>'company_id')::uuid;
  perform public.xrmovi_start_trial(company);
  insert into xrmovi.memberships(company_id,user_id,role) values(company,staff_id,'collaborator');
  insert into xrmovi.staff_members(company_id,user_id,full_name) values(company,staff_id,'Operador');
  perform public.xrmovi_staff_set_access(company,staff_id,'collaborator','[
    {"module":"work_orders","operation":"create"},{"module":"work_orders","operation":"edit"},
    {"module":"stock_management","operation":"create"},{"module":"stock_management","operation":"edit"},
    {"module":"operations_checklist","operation":"create"},{"module":"operations_checklist","operation":"edit"},
    {"module":"checklist_responses","operation":"create"}]');
  perform set_config('request.jwt.claim.sub',staff_id::text,true);
  work_order := public.xrmovi_os_save(company,null,'Ordem inicial','texto privado','frota','media','aberta',null,null,null,null,10,0);
  perform public.xrmovi_os_save(company,work_order,'Ordem inicial','texto privado','frota','media','em_execucao',null,null,null,null,10,0);
  perform public.xrmovi_os_save(company,work_order,'Ordem inicial','texto privado','frota','media','em_execucao',null,null,null,null,10,0);
  material := public.xrmovi_operations_save(company,null,'almoxarifado','Peça teste','',null,null,null,null,null,10,1,'un',8,null);
  perform public.xrmovi_stock_move(company,material,null,'saida',2,'comentário privado');
  checklist := public.xrmovi_operations_save(company,null,'checklists','Vistoria teste','',null,null,null,null,null,0,0,null,0,null);
  item := public.xrmovi_checklist_item_add(company,checklist,'Conferir documentação');
  perform public.xrmovi_checklist_answer_add(company,item,null,'conforme','comentário privado');

  begin
    perform public.xrmovi_staff_history(company,staff_id);
    raise exception 'Operador consultou trilha sem permissão';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',outsider_id::text,true);
  begin
    perform public.xrmovi_staff_history(company,null);
    raise exception 'Outra empresa consultou a trilha';
  exception when insufficient_privilege then null; end;

  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  select jsonb_agg(event) into history
    from jsonb_array_elements(public.xrmovi_staff_history(company,staff_id)) as entries(event)
    where event->>'action' not like 'staff_%';
  if jsonb_array_length(history)<>8
    or exists(select from jsonb_array_elements(history) as entries(event)
              where event->>'actor_user_id'<>staff_id::text or event->>'company_id'<>company::text)
    or not history @> jsonb_build_array(jsonb_build_object(
      'action','work_orders_update','before_data',jsonb_build_object('id',work_order,'status','aberta'),
      'after_data','{"status":"em_execucao","changed_fields":["status"]}'::jsonb))
    or not history @> '[{"action":"operations_records_update","before_data":{"quantity":10},"after_data":{"quantity":8}},
      {"action":"stock_movements_insert","after_data":{"quantity":2,"kind":"saida"}},
      {"action":"checklist_items_insert"},{"action":"checklist_answers_insert","after_data":{"result":"conforme"}}]'::jsonb
    or history::text like '%texto privado%' or history::text like '%comentário privado%' then
    raise exception 'Trilha incompleta, duplicada ou com dados privados';
  end if;
  if has_function_privilege('authenticated','xrmovi.record_staff_operational_change()','execute') then
    raise exception 'Cliente pode chamar a função de trigger';
  end if;
end;
$test$;
rollback;
