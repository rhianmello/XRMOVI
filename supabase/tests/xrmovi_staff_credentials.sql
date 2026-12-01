begin;
do $test$
declare
  worker uuid := gen_random_uuid();
  company uuid;
  old_session uuid := gen_random_uuid();
  new_session uuid := gen_random_uuid();
  transition uuid;
  done boolean;
begin
  insert into xrmovi.companies(name) values ('Autenticação sintética') returning id into company;
  insert into auth.users(id, email, email_confirmed_at, raw_app_meta_data, encrypted_password)
    values (worker, 'rotation@example.invalid', now(), jsonb_build_object('xrmovi_staff_managed_company_id', company), 'synthetic-original-hash');
  if xrmovi.staff_credentials_ready(worker) then raise exception 'Provisioning account had access'; end if;
  perform xrmovi.staff_enroll_credentials(worker, company, repeat('1',64), repeat('2',64), clock_timestamp() + interval '1 hour');
  perform pg_sleep(0.002);
  insert into auth.sessions values (old_session, worker, clock_timestamp(), null);
  perform set_config('request.jwt.claim.sub', worker::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object('session_id', old_session)::text, true);
  if xrmovi.staff_credentials_ready(worker) or not (public.xrmovi_staff_credentials_status()->>'password_change_required')::boolean then
    raise exception 'Temporary session accessed company data';
  end if;
  if has_function_privilege('authenticated', 'public.xrmovi_staff_rotation_begin(uuid,uuid,text)', 'EXECUTE') then
    raise exception 'Rotation mutation is callable from the browser';
  end if;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  update xrmovi.staff_credentials set temporary_expires_at = now() where user_id = worker;
  begin
    perform public.xrmovi_staff_rotation_begin(worker, old_session, repeat('3',64));
    raise exception 'Expired credential was accepted';
  exception when insufficient_privilege then null; end;
  update xrmovi.staff_credentials set temporary_expires_at = clock_timestamp() + interval '1 hour' where user_id = worker;
  begin
    perform public.xrmovi_staff_rotation_begin(worker, old_session, repeat('2',64));
    raise exception 'Temporary password reused';
  exception when invalid_parameter_value then null; end;
  transition := public.xrmovi_staff_rotation_begin(worker, old_session, repeat('3',64));
  if transition is distinct from public.xrmovi_staff_rotation_begin(worker, old_session, repeat('3',64)) then
    raise exception 'Retry created a conflicting rotation';
  end if;
  begin
    perform public.xrmovi_staff_rotation_begin(worker, old_session, repeat('4',64));
    raise exception 'A different rotation was allowed concurrently';
  exception when check_violation then null; end;
  if public.xrmovi_staff_rotation_finish(worker, transition) then
    raise exception 'A rotation was completed without a change in Auth';
  end if;
  update auth.users set encrypted_password = 'synthetic-replacement-hash' where id = worker;
  done := public.xrmovi_staff_rotation_finish(worker, transition);
  if not done then raise exception 'An updated password was not confirmed'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('session_id', old_session)::text, true);
  if xrmovi.staff_credentials_ready(worker) then raise exception 'The temporary session survived rotation'; end if;
  perform pg_sleep(0.002);
  insert into auth.sessions values (new_session, worker, clock_timestamp(), null);
  perform set_config('request.jwt.claims', jsonb_build_object('session_id', new_session)::text, true);
  if not xrmovi.staff_credentials_ready(worker) then raise exception 'A new session was unexpectedly rejected'; end if;
end;
$test$;
rollback;
