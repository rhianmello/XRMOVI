begin;

do $test$
declare
  owner_id uuid := gen_random_uuid();
  employee_id uuid := gen_random_uuid();
  pro_owner uuid := gen_random_uuid();
  free_account uuid;
  free_company uuid;
  pro_account uuid;
  pro_company uuid;
  extra_company uuid;
  inactive_vehicle uuid;
  inactive_driver uuid;
  stored_vehicle uuid;
  stored_driver uuid;
  assigned_vehicle uuid;
  original_vehicles uuid[];
  original_drivers uuid[];
  selection jsonb;
begin
  insert into auth.users(id, email, email_confirmed_at) values
    (owner_id, 'quota-free@example.invalid', now()), (employee_id, 'quota-worker@example.invalid', now()),
    (pro_owner, 'quota-pro@example.invalid', now());
  perform set_config('request.jwt.claim.sub', owner_id::text, true);
  selection := public.xrmovi_freemium_register('Quota Free');
  free_account := (selection ->> 'account_id')::uuid;
  free_company := (selection ->> 'company_id')::uuid;

  with fixtures as (
    insert into xrmovi.vehicles(company_id, plate, model, status)
    values (free_company, 'TEST100', 'Sintético', 'Ativo'), (free_company, 'TEST101', 'Sintético', 'Manutenção'),
      (free_company, 'TEST102', 'Sintético', 'Ativo') returning id
  ) select array_agg(id order by id) into original_vehicles from fixtures;
  with fixtures as (
    insert into xrmovi.drivers(company_id, name)
    values (free_company, 'Motorista 1'), (free_company, 'Motorista 2'), (free_company, 'Motorista 3') returning id
  ) select array_agg(id order by id) into original_drivers from fixtures;

  begin
    insert into xrmovi.vehicles(company_id, plate, model) values (free_company, 'TEST103', 'Excedente');
    raise exception 'Fourth active vehicle accepted';
  exception when check_violation then null;
  end;
  begin
    insert into xrmovi.drivers(company_id, name) values (free_company, 'Motorista excedente');
    raise exception 'Fourth active driver accepted';
  exception when check_violation then null;
  end;

  insert into xrmovi.vehicles(company_id, plate, model, status)
    values (free_company, 'TEST104', 'Inativo sintético', 'Inativo') returning id into inactive_vehicle;
  insert into xrmovi.drivers(company_id, name, active)
    values (free_company, 'Motorista inativo', false) returning id into inactive_driver;
  begin
    update xrmovi.vehicles v set status = 'Ativo' where v.id = inactive_vehicle;
    raise exception 'Over-capacity activation accepted';
  exception when check_violation then null;
  end;
  begin
    update xrmovi.drivers d set active = true where d.id = inactive_driver;
    raise exception 'Over-capacity driver activation accepted';
  exception when check_violation then null;
  end;

  insert into xrmovi.companies(name) values ('Empresa excedente') returning id into extra_company;
  begin
    insert into xrmovi.account_companies values (free_account, extra_company);
    raise exception 'Second company accepted in Free';
  exception when check_violation then null;
  end;
  begin
    insert into xrmovi.memberships(company_id, user_id, role) values (free_company, employee_id, 'manager');
    raise exception 'Free accepted an employee';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into xrmovi.contracts(company_id, name) values (free_company, 'Contrato profissional');
    raise exception 'Professional contract accepted in Free';
  exception when insufficient_privilege then null;
  end;

  perform public.xrmovi_free_capacity_select(free_company, original_vehicles, original_drivers);
  update xrmovi.vehicles v set status = 'Inativo' where v.id = original_vehicles[1];
  update xrmovi.drivers d set active = false where d.id = original_drivers[1];
  if exists (select from xrmovi.free_capacity_selections s where s.account_id = free_account
    and (original_vehicles[1] = any(s.vehicle_ids) or original_drivers[1] = any(s.driver_ids))) then
    raise exception 'Deactivation did not release the selection slot';
  end if;
  update xrmovi.vehicles v set status = 'Ativo' where v.id = inactive_vehicle;
  update xrmovi.drivers d set active = true where d.id = inactive_driver;
  if not exists (select from xrmovi.free_capacity_selections s where s.account_id = free_account
    and inactive_vehicle = any(s.vehicle_ids) and not (original_vehicles[1] = any(s.vehicle_ids))
    and inactive_driver = any(s.driver_ids) and not (original_drivers[1] = any(s.driver_ids))) then
    raise exception 'Selection did not update as slots were reactivated';
  end if;

  insert into xrmovi.billing_accounts(owner_id, plan_code, status) values (pro_owner, 'start', 'pending')
    returning id into pro_account;
  insert into xrmovi.companies(name) values ('Quota legada') returning id into pro_company;
  insert into xrmovi.account_companies values (pro_account, pro_company);
  insert into xrmovi.memberships(company_id, user_id, role) values (pro_company, pro_owner, 'owner');
  insert into xrmovi.manual_access_grants(account_id, valid_until, reason, granted_by)
    values (pro_account, now() + interval '1 day', 'Validação sintética', pro_owner);
  insert into xrmovi.vehicles(company_id, plate, model, status)
    select pro_company, 'PRO00' || n, 'Legado', 'Inativo' from generate_series(1, 5) n;
  begin
    insert into xrmovi.vehicles(company_id, plate, model) values (pro_company, 'PRO006', 'Legado excedente');
    raise exception 'Historical total vehicle limit changed';
  exception when check_violation then null;
  end;
  if (select count(*) from xrmovi.vehicles v where v.company_id = pro_company) <> 5 then
    raise exception 'Legacy data count changed';
  end if;

  perform set_config('request.jwt.claim.sub', pro_owner::text, true);
  select v.id into strict stored_vehicle from xrmovi.vehicles v where v.company_id = pro_company order by v.id limit 1;
  if public.xrmovi_vehicle_status_update(pro_company, stored_vehicle, 'Ativo', 'Inativo', 'Validação sintética')
    is distinct from 'Ativo' then
    raise exception 'Legacy Pro could not reactivate an existing vehicle';
  end if;
  if public.xrmovi_save_vehicle(pro_company, stored_vehicle, 'PRO006', 'Marca', 'Modelo', 'Leve',
      null, null, 10, '', 'Edição sintética') is distinct from stored_vehicle then
    raise exception 'Legacy Pro vehicle editing changed';
  end if;
  stored_driver := public.xrmovi_driver_save(pro_company, null, 'Motorista legado', '', '', '', null, true, '', null);
  assigned_vehicle := public.xrmovi_vehicle_save_with_driver(pro_company, stored_vehicle, 'PRO006', 'Marca', 'Modelo', 'Leve',
    null, null, 9, '', 'Vínculo sintético', stored_driver);
  if assigned_vehicle is distinct from stored_vehicle
    or not exists (select from xrmovi.vehicles v where v.id = stored_vehicle and v.driver_id = stored_driver
      and v.odometer_value = 10) then
    raise exception 'Legacy assignment must preserve the most recent odometer';
  end if;
end;
$test$;

rollback;
