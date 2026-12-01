begin;
do $test$
declare
  owner_id uuid := gen_random_uuid();
  worker_id uuid := gen_random_uuid();
  session_one uuid := gen_random_uuid();
  session_two uuid := gen_random_uuid();
  company uuid;
  data jsonb;
begin
  insert into auth.users(id,email,email_confirmed_at) values
    (owner_id,'presence-owner@example.invalid',now()),(worker_id,'presence-worker@example.invalid',now());
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  data := public.xrmovi_freemium_register('Presença sintética');
  company := (data->>'company_id')::uuid;
  perform public.xrmovi_start_trial(company);
  insert into xrmovi.memberships values (company,worker_id,'collaborator',now());
  insert into xrmovi.staff_members(company_id,user_id,full_name) values(company,worker_id,'Funcionário de teste');
  insert into auth.sessions values(session_one,worker_id,now(),null),(session_two,worker_id,now(),null);
  perform set_config('request.jwt.claim.sub',worker_id::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('session_id',session_one)::text,true);
  perform public.xrmovi_staff_presence_ping(company);
  perform public.xrmovi_staff_presence_ping(company);
  perform set_config('request.jwt.claims',jsonb_build_object('session_id',session_two)::text,true);
  perform public.xrmovi_staff_presence_ping(company);
  begin
    perform public.xrmovi_staff_presence_list(company);
    raise exception 'Employee monitored other employees without permission';
  exception when insufficient_privilege then null; end;
  perform public.xrmovi_staff_presence_logout(company);
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  data := public.xrmovi_staff_presence_list(company);
  if jsonb_array_length(data) <> 1 or not (data->0->>'online')::boolean then
    raise exception 'Signing out one session should not remove the other or count the owner';
  end if;
  update xrmovi.staff_presence_sessions set last_seen_at=now()-interval '6 minutes' where session_id=session_one;
  data := public.xrmovi_staff_presence_list(company);
  if (data->0->>'online')::boolean or data->0->>'last_seen_at' is null then
    raise exception 'Inactivity did not mark offline while preserving the latest activity';
  end if;
end;
$test$;
rollback;
