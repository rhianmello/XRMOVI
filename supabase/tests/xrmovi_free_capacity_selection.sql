begin;

do $test$
declare
  owner_id uuid := gen_random_uuid();
  outsider uuid := gen_random_uuid();
  account_id uuid;
  first_company uuid;
  second_company uuid;
  free_vehicle_ids uuid[];
  second_vehicle_ids uuid[];
  free_driver_ids uuid[];
  disabled_vehicle uuid;
  result jsonb;
  snapshot jsonb;
  current_snapshot jsonb;
  api_role text;
begin
  foreach api_role in array array['anon', 'authenticated', 'service_role'] loop
    if has_table_privilege(api_role, 'xrmovi.free_capacity_selections', 'SELECT, INSERT, UPDATE, DELETE') then
      raise exception 'Unexpected direct capacity privileges';
    end if;
  end loop;

  insert into auth.users(id, email, email_confirmed_at) values
    (owner_id, 'selection@example.invalid', now()), (outsider, 'selection-outsider@example.invalid', now());
  insert into xrmovi.billing_accounts(owner_id, plan_code, status)
    values (owner_id, 'pro', 'active') returning id into account_id;
  insert into xrmovi.manual_access_grants(account_id, valid_until, reason, granted_by)
    values (account_id, now() + interval '1 day', 'Validação sintética', owner_id);
  insert into xrmovi.companies(name) values ('Seleção — primeira empresa') returning id into first_company;
  insert into xrmovi.companies(name) values ('Seleção — segunda empresa') returning id into second_company;
  insert into xrmovi.account_companies values (account_id, first_company), (account_id, second_company);
  insert into xrmovi.memberships(company_id, user_id, role)
    values (first_company, owner_id, 'owner'), (second_company, owner_id, 'owner');

  with fixtures as (
    insert into xrmovi.vehicles(company_id, plate, model, status)
      values (first_company, 'TESTA01', 'Sintético', 'Ativo'), (first_company, 'TESTA02', 'Sintético', 'Manutenção'),
        (first_company, 'TESTA03', 'Sintético', 'Ativo'), (first_company, 'TESTA04', 'Sintético', 'Ativo')
      returning id
  ) select array_agg(id order by id) into free_vehicle_ids from fixtures;
  with fixtures as (
    insert into xrmovi.vehicles(company_id, plate, model, status)
      values (second_company, 'TESTB01', 'Sintético', 'Ativo') returning id
  ) select array_agg(id) into second_vehicle_ids from fixtures;
  insert into xrmovi.vehicles(company_id, plate, model, status)
    values (first_company, 'TESTC01', 'Sintético', 'Inativo') returning id into disabled_vehicle;
  with fixtures as (
    insert into xrmovi.drivers(company_id, name)
      values (first_company, 'Motorista 1'), (first_company, 'Motorista 2'),
        (first_company, 'Motorista 3'), (first_company, 'Motorista 4') returning id
  ) select array_agg(id order by id) into free_driver_ids from fixtures;
  update xrmovi.manual_access_grants g set revoked_at = now() where g.granted_by = owner_id;

  snapshot := jsonb_build_object(
    'companies', (select jsonb_agg(c order by c.id) from xrmovi.companies c),
    'vehicles', (select jsonb_agg(v order by v.id) from xrmovi.vehicles v),
    'drivers', (select jsonb_agg(d order by d.id) from xrmovi.drivers d),
    'members', (select jsonb_agg(m order by m.company_id, m.user_id) from xrmovi.memberships m)
  );

  perform set_config('request.jwt.claim.sub', outsider::text, true);
  begin
    perform public.xrmovi_free_capacity_select(first_company, free_vehicle_ids[1:3], free_driver_ids[1:3]);
    raise exception 'Unrelated user changed a company selection';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub', owner_id::text, true);
  begin
    perform public.xrmovi_free_capacity_select(first_company, free_vehicle_ids, free_driver_ids[1:3]);
    raise exception 'More than three active vehicles selected';
  exception when check_violation then null;
  end;
  begin
    perform public.xrmovi_free_capacity_select(first_company, free_vehicle_ids[1:3], free_driver_ids);
    raise exception 'More than three active drivers selected';
  exception when check_violation then null;
  end;
  begin
    perform public.xrmovi_free_capacity_select(first_company, second_vehicle_ids, free_driver_ids[1:3]);
    raise exception 'Record from another company selected';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.xrmovi_free_capacity_select(first_company, array[disabled_vehicle], '{}'::uuid[]);
    raise exception 'Administratively inactive vehicle selected';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.xrmovi_free_capacity_select(first_company, array[free_vehicle_ids[1], free_vehicle_ids[1]], '{}'::uuid[]);
    raise exception 'Duplicate record accepted';
  exception when invalid_parameter_value then null;
  end;

  result := public.xrmovi_free_capacity_select(first_company, free_vehicle_ids[1:3], free_driver_ids[1:3]);
  if result ->> 'company_id' is distinct from first_company::text
    or result -> 'vehicle_ids' is distinct from to_jsonb(free_vehicle_ids[1:3])
    or result -> 'driver_ids' is distinct from to_jsonb(free_driver_ids[1:3])
    or not exists (select from xrmovi.free_capacity_selections s where s.company_id = first_company) then
    raise exception 'Selection was not saved';
  end if;

  if public.xrmovi_free_capacity_select(first_company, free_vehicle_ids[1:3], free_driver_ids[1:3]) is distinct from result then
    raise exception 'An unchanged selection must be idempotent';
  end if;

  result := public.xrmovi_free_capacity_select(second_company, second_vehicle_ids, '{}'::uuid[]);
  if result ->> 'company_id' is distinct from second_company::text
    or exists (select from xrmovi.free_capacity_selections s where s.company_id = first_company) then
    raise exception 'Selection did not switch the active company';
  end if;

  current_snapshot := jsonb_build_object(
    'companies', (select jsonb_agg(c order by c.id) from xrmovi.companies c),
    'vehicles', (select jsonb_agg(v order by v.id) from xrmovi.vehicles v),
    'drivers', (select jsonb_agg(d order by d.id) from xrmovi.drivers d),
    'members', (select jsonb_agg(m order by m.company_id, m.user_id) from xrmovi.memberships m)
  );
  if current_snapshot is distinct from snapshot then
    raise exception 'Selection mutated preserved operational records';
  end if;
end;
$test$;

rollback;
