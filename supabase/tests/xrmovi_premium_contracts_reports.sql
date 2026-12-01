begin;
do $test$
declare
  owner_id uuid := gen_random_uuid();
  staff_id uuid := gen_random_uuid();
  company uuid;
  vehicle uuid;
  contract uuid;
  report jsonb;
begin
  insert into auth.users(id,email,email_confirmed_at) values
    (owner_id,'reports-owner@example.invalid',now()),(staff_id,'reports-staff@example.invalid',now());
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  company := (public.xrmovi_freemium_register('Relatórios e contratos')->>'company_id')::uuid;
  vehicle := public.xrmovi_add_vehicle(company,'TESTR01','Operacional');
  perform public.xrmovi_fuel_save_v2(company,vehicle,current_date,12,60,50,'Posto','',false);
  perform public.xrmovi_expense_save(company,null,vehicle,'outros','Despesa',current_date,null,25,current_date,'',null);
  begin
    perform public.xrmovi_contract_create(company,'Não autorizado',null,null);
    raise exception 'Free created a Premium contract';
  exception when insufficient_privilege then null; end;
  begin
    perform public.xrmovi_contracts_list(company);
    raise exception 'Free read Premium contracts';
  exception when insufficient_privilege then null; end;
  begin
    perform public.xrmovi_cost_report(company,current_date,current_date);
    raise exception 'Free read professional reports';
  exception when insufficient_privilege then null; end;
  begin
    perform public.xrmovi_financial_intelligence(company);
    raise exception 'Free read professional indicators';
  exception when insufficient_privilege then null; end;

  perform public.xrmovi_start_trial(company);
  contract := public.xrmovi_contract_create(company,'Contrato Premium','Cliente','REF1');
  if jsonb_array_length(public.xrmovi_contracts_list(company)) <> 1 or contract is null then
    raise exception 'The Premium owner could not manage contracts';
  end if;
  report := public.xrmovi_cost_report(company,current_date,current_date);
  if (report->'fuel'->0->>'cost')::numeric is distinct from 60
    or (report->'expenses'->0->>'amount')::numeric is distinct from 25
    or (public.xrmovi_financial_intelligence(company)->'vehicles'->0->>'fuel_cost')::numeric is distinct from 60 then
    raise exception 'The changes lost records from the existing financial report';
  end if;
  insert into xrmovi.memberships(company_id,user_id,role) values(company,staff_id,'collaborator');
  insert into xrmovi.staff_members(company_id,user_id,full_name) values(company,staff_id,'Relatório de combustível');
  perform public.xrmovi_staff_set_access(company,staff_id,'collaborator',
    '[{"module":"financial_reports","operation":"view"},{"module":"fuel","operation":"view"}]');
  perform set_config('request.jwt.claim.sub',staff_id::text,true);
  report := public.xrmovi_cost_report(company,current_date,current_date);
  if jsonb_array_length(report->'expenses') <> 0 or jsonb_array_length(report->'fuel') <> 1 then
    raise exception 'The financial report exposed modules outside the staff grant';
  end if;
  if public.xrmovi_financial_intelligence(company)->>'without_contract' is not null then
    raise exception 'The indicators exposed contracts without their grant';
  end if;
  begin
    perform public.xrmovi_contracts_list(company);
    raise exception 'A financial report grant also allowed contract access';
  exception when insufficient_privilege then null; end;
  begin
    perform public.xrmovi_cost_report(gen_random_uuid(),current_date,current_date);
    raise exception 'Staff read another company’s report';
  exception when insufficient_privilege then null; end;
end
$test$;
rollback;
