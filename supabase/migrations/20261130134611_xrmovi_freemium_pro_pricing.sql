-- Version new sales independently from the SKUs on legacy contracts and intents.
-- This internal helper is used by trusted checkout paths after their transition.
create or replace function xrmovi.freemium_pro_quote(p_count integer)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  included_vehicles constant integer := 5;
  base_cents constant integer := 2990;
  initial_band_end constant integer := 10;
  initial_increment constant integer := 400;
  middle_band_end constant integer := 40;
  middle_band_increase constant integer := 4000;
  final_band_end constant integer := 100;
  final_band_increase constant integer := 7000;
  flexible_limit constant integer := 1000000;
  initial_band_increase constant integer := (initial_band_end - included_vehicles) * initial_increment;
  vehicle_count integer;
  additional_cents integer;
  monthly_cents integer;
  monthly_brl numeric(10, 2);
  sku text;
  plan xrmovi.plans%rowtype;
begin
  if p_count is null or p_count < 1 or p_count > final_band_end then
    raise exception 'Informe uma quantidade válida de veículos (1 a %).', final_band_end
      using errcode = '22023';
  end if;

  vehicle_count := greatest(included_vehicles, p_count);
  sku := 'freemium_pro_' || vehicle_count;
  additional_cents := case
    when vehicle_count <= initial_band_end then
      (vehicle_count - included_vehicles) * initial_increment
    when vehicle_count <= middle_band_end then
      initial_band_increase + round((vehicle_count - initial_band_end)::numeric *
        middle_band_increase / (middle_band_end - initial_band_end))::integer
    else
      initial_band_increase + middle_band_increase + round((vehicle_count - middle_band_end)::numeric *
        final_band_increase / (final_band_end - middle_band_end))::integer
  end;
  monthly_cents := base_cents + additional_cents;
  monthly_brl := monthly_cents::numeric / 100;

  insert into xrmovi.plans
    (code, title, vehicle_limit, seat_limit, company_limit, contract_limit, monthly_brl, active)
  values
    (sku, 'XRMOVI Pro · ' || vehicle_count || ' veículos', vehicle_count,
      flexible_limit, flexible_limit, flexible_limit, monthly_brl, true)
  on conflict (code) do nothing;

  select * into plan from xrmovi.plans where code = sku;
  if not found
    or plan.active is distinct from true
    or plan.monthly_brl is distinct from monthly_brl
    or plan.vehicle_limit is distinct from vehicle_count
    or plan.seat_limit is distinct from flexible_limit
    or plan.company_limit is distinct from flexible_limit
    or plan.contract_limit is distinct from flexible_limit then
    raise exception 'Tabela de preços inconsistente; a contratação foi interrompida.'
      using errcode = '23514';
  end if;

  return pg_catalog.jsonb_build_object(
    'code', plan.code, 'title', plan.title, 'vehicle_limit', plan.vehicle_limit,
    'included_vehicles', included_vehicles, 'additional_vehicles', vehicle_count - included_vehicles,
    'base_cents', base_cents, 'additional_total_cents', additional_cents,
    'monthly_cents', monthly_cents, 'monthly_brl', plan.monthly_brl,
    'company_limit', plan.company_limit, 'contract_limit', plan.contract_limit,
    'seat_limit', plan.seat_limit, 'pricing_model', 'tiered_freemium_pro_v1'
  );
end;
$function$;

revoke all on function xrmovi.freemium_pro_quote(integer)
  from public, anon, authenticated, service_role;
