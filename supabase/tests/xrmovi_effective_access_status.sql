begin;
do $test$
declare
  owner_id uuid := gen_random_uuid();
  staff_id uuid := gen_random_uuid();
  company uuid;
  account uuid;
  vehicles uuid[] := '{}';
  state jsonb;
begin
  insert into auth.users(id,email,email_confirmed_at) values
    (owner_id,'access-owner@example.invalid',now()),(staff_id,'access-staff@example.invalid',now());
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  state := public.xrmovi_freemium_register('Acesso comercial');
  company := (state->>'company_id')::uuid;
  account := (state->>'account_id')::uuid;
  state := public.xrmovi_access_status(company);
  if state->>'tier' is distinct from 'free' or state->>'allowed' is distinct from 'true'
    or state->>'billing_required' is distinct from 'false' or state->>'paid_through' is not null
    or state->'limits'->>'vehicles' is distinct from '3'
    or state->'limits'->>'drivers' is distinct from '3'
    or state->'limits'->>'employees' is distinct from '0' then
    raise exception 'A new Free owner was blocked, billed or assigned the wrong limits';
  end if;

  perform public.xrmovi_start_trial(company);
  for i in 1..4 loop
    vehicles := array_append(vehicles,public.xrmovi_add_vehicle(company,'TESTA0'||i,'Veículo '||i));
  end loop;
  insert into xrmovi.memberships(company_id,user_id,role) values(company,staff_id,'collaborator');
  insert into xrmovi.staff_members(company_id,user_id,full_name) values(company,staff_id,'Funcionário teste');
  perform set_config('request.jwt.claim.sub',staff_id::text,true);
  state := public.xrmovi_access_status(company);
  if state->>'access_state' is distinct from 'trial' or state->>'allowed' is distinct from 'true'
    or state->>'can_manage_billing' is distinct from 'false' or state->>'plan' is not null
    or state->>'limits' is not null or state->>'trial_end' is not null then
    raise exception 'Employee access exposed the owner billing data';
  end if;

  update xrmovi.billing_accounts set trial_end=now()-interval '1 day' where id=account;
  if public.xrmovi_access_status(company)->>'access_state' is distinct from 'suspended' then
    raise exception 'A staff link survived Free downgrade as active';
  end if;
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  state := public.xrmovi_access_status(company);
  if state->>'access_state' is distinct from 'free' or state->>'allowed' is distinct from 'true'
    or state->>'trial_used' is distinct from 'true' or state->>'selection_required' is distinct from 'true' then
    raise exception 'Expired trial blocked Free or omitted the required capacity selection';
  end if;
  perform public.xrmovi_free_capacity_select(company,vehicles[1:3],'{}');
  state := public.xrmovi_access_status(company);
  if state->'usage'->>'vehicles' is distinct from '3' or state->'usage'->>'stored_vehicles' is distinct from '4'
    or state->>'selection_required' is distinct from 'false' or state->'free_selection'->>'company_id' is distinct from company::text then
    raise exception 'The archive changed stored history or was included in the operating quota';
  end if;

  insert into xrmovi.client_access(account_id,blocked,reason,changed_by)
    values(account,true,'Teste local de bloqueio',owner_id);
  state := public.xrmovi_access_status(company);
  if state->>'access_state' is distinct from 'blocked' or state->>'allowed' is distinct from 'false'
    or state->>'limits' is not null then
    raise exception 'Administrative blocking did not take precedence over Free';
  end if;
end
$test$;
rollback;
