-- Disposable fixture only. Load fixtures/freemium-pro-pricing.sql, the original
-- public.xrmovi_vehicle_quote, and the new pricing migration before these cases.

-- CASE: creates no billing SKUs before the new private quote is used
do $$
begin
  if (select count(*) from xrmovi.plans) <> 3 then
    raise exception 'Migration materialized SKUs or altered the legacy catalog';
  end if;
  if to_regprocedure('xrmovi.freemium_pro_quote(integer)') is null then
    raise exception 'Private Pro quote is missing';
  end if;
end;
$$;

-- CASE: prices the existing marginal increments on top of the new base
do $$
declare
  expected record;
  quote jsonb;
begin
  for expected in
    select * from (values
      (1, 5, 2990), (5, 5, 2990), (6, 6, 3390), (7, 7, 3790),
      (10, 10, 4990), (11, 11, 5123), (12, 12, 5257), (40, 40, 8990),
      (41, 41, 9107), (42, 42, 9223), (100, 100, 15990)
    ) cases(requested, capacity, cents)
  loop
    quote := xrmovi.freemium_pro_quote(expected.requested);
    if (quote ->> 'monthly_cents')::integer is distinct from expected.cents
      or (quote ->> 'monthly_brl')::numeric is distinct from expected.cents / 100.00
      or quote ->> 'code' is distinct from 'freemium_pro_' || expected.capacity
      or (quote ->> 'vehicle_limit')::integer is distinct from expected.capacity
      or (quote ->> 'included_vehicles')::integer is distinct from 5
      or (quote ->> 'additional_vehicles')::integer is distinct from expected.capacity - 5
      or (quote ->> 'base_cents')::integer is distinct from 2990
      or (quote ->> 'additional_total_cents')::integer is distinct from expected.cents - 2990
    then
      raise exception 'Wrong Pro quote for % vehicles: %', expected.requested, quote;
    end if;
  end loop;
end;
$$;

-- CASE: raises each of the 100 legacy quote inputs by exactly 1000 cents
do $$
declare
  requested integer;
  legacy jsonb;
  current_quote jsonb;
begin
  for requested in 1 .. 100 loop
    legacy := public.xrmovi_vehicle_quote(requested);
    current_quote := xrmovi.freemium_pro_quote(requested);
    if (current_quote ->> 'monthly_cents')::integer
      is distinct from (legacy ->> 'monthly_cents')::integer + 1000
      or current_quote ->> 'additional_total_cents' is distinct from legacy ->> 'additional_total_cents'
    then
      raise exception 'Legacy marginal increments changed for % vehicles', requested;
    end if;
  end loop;
end;
$$;

-- CASE: quotes a fixed SKU without changing the legacy or existing billing row
do $$
declare
  initial jsonb;
  repeated jsonb;
begin
  initial := xrmovi.freemium_pro_quote(5);
  repeated := xrmovi.freemium_pro_quote(3);
  if initial is distinct from repeated
    or (select count(*) from xrmovi.plans where code = 'freemium_pro_5') <> 1
    or (select monthly_brl from xrmovi.plans where code = 'freemium_pro_5') is distinct from 29.90
    or (select monthly_brl from xrmovi.plans where code = 'fleet_5') is distinct from 19.90
    or (select monthly_brl from xrmovi.plans where code = 'start') is distinct from 19.90
    or (select monthly_brl from xrmovi.plans where code = 'pro') is distinct from 39.90
    or (select title from xrmovi.plans where code = 'pro') is distinct from 'Pro'
  then
    raise exception 'SKU reuse or legacy price preservation failed';
  end if;
end;
$$;

-- CASE: rejects missing or out-of-range capacity
do $$
declare
  invalid_count integer;
begin
  foreach invalid_count in array array[null, 0, -1, 101, 2147483647] loop
    begin
      perform xrmovi.freemium_pro_quote(invalid_count);
      raise exception 'Invalid capacity accepted: %', invalid_count;
    exception when invalid_parameter_value then
      null;
    end;
  end loop;
end;
$$;

-- CASE: refuses mismatched and retired catalog entries without fixing them silently
do $$
declare
  requested integer;
begin
  update xrmovi.plans set monthly_brl = 19.90 where code = 'freemium_pro_30';
  update xrmovi.plans set vehicle_limit = 30 where code = 'freemium_pro_31';
  update xrmovi.plans set active = false where code = 'freemium_pro_32';
  update xrmovi.plans set seat_limit = 1 where code = 'freemium_pro_33';
  update xrmovi.plans set company_limit = null where code = 'freemium_pro_34';
  update xrmovi.plans set contract_limit = 1 where code = 'freemium_pro_35';
  for requested in 30 .. 35 loop
    begin
      perform xrmovi.freemium_pro_quote(requested);
      raise exception 'Inconsistent catalog entry accepted: %', requested;
    exception when check_violation then
      null;
    end;
  end loop;
  if (select monthly_brl from xrmovi.plans where code = 'freemium_pro_30') is distinct from 19.90
    or (select active from xrmovi.plans where code = 'freemium_pro_32') is distinct from false
  then
    raise exception 'Inconsistent catalog item was rewritten';
  end if;
end;
$$;

-- CASE: prevents direct quote execution and catalog writes by API roles
do $$
declare
  api_role text;
begin
  foreach api_role in array array['anon', 'authenticated', 'service_role'] loop
    if has_function_privilege(api_role, 'xrmovi.freemium_pro_quote(integer)', 'EXECUTE')
      or has_table_privilege(api_role, 'xrmovi.plans', 'INSERT, UPDATE, DELETE')
    then
      raise exception 'Unexpected pricing privileges for %', api_role;
    end if;
  end loop;
  if (select p.prosecdef from pg_proc as p
      where p.oid = 'xrmovi.freemium_pro_quote(integer)'::regprocedure)
  then
    raise exception 'Private helper must use caller privileges';
  end if;
end;
$$;
