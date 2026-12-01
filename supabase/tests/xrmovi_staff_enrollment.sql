begin;
do $test$
declare
  actor uuid := gen_random_uuid();
  holder uuid := gen_random_uuid();
  worker uuid := gen_random_uuid();
  stranger uuid := gen_random_uuid();
  company uuid;
  invite uuid;
  ticket uuid;
  data jsonb;
begin
  insert into auth.users(id,email,email_confirmed_at,encrypted_password) values
    (actor,'enrollment-owner@example.invalid',now(),'synthetic-owner'),
    (holder,'enrollment-existing@example.invalid',now(),'synthetic-existing'),
    (stranger,'enrollment-stranger@example.invalid',now(),'synthetic-stranger');
  perform set_config('request.jwt.claim.sub',actor::text,true);
  data := public.xrmovi_freemium_register('Equipe de teste');
  company := (data->>'company_id')::uuid;
  begin
    perform public.xrmovi_staff_prepare_enrollment(company,'enrollment-existing@example.invalid','Funcionário existente',null,'collaborator','active','[]');
    raise exception 'Free account created an invite';
  exception when insufficient_privilege then null; end;
  perform public.xrmovi_start_trial(company);
  invite := public.xrmovi_staff_prepare_enrollment(company,'Enrollment-existing@example.invalid','Funcionário existente',null,'collaborator','active',
    '[{"module":"vehicles","operation":"view"}]');
  perform set_config('request.jwt.claim.sub',stranger::text,true);
  begin
    perform public.xrmovi_staff_accept_invite(invite);
    raise exception 'Unrelated user used an invitation';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',holder::text,true);
  if jsonb_array_length(public.xrmovi_staff_my_invites()) <> 1 then raise exception 'Existing account cannot discover its invite'; end if;
  perform public.xrmovi_staff_accept_invite(invite);
  if not xrmovi.staff_actor_has_permission(company,holder,'vehicles','view')
    or not exists(select from auth.users where id=holder and encrypted_password='synthetic-existing') then
    raise exception 'Accepting an invite changed Auth or failed to grant the requested access';
  end if;
  perform set_config('request.jwt.claim.sub',actor::text,true);
  invite := public.xrmovi_staff_prepare_enrollment(company,'enrollment-new@example.invalid','Pessoa cadastrada','Operação','collaborator','active',
    '[{"module":"vehicles","operation":"view"}]');
  insert into auth.users(id,email,email_confirmed_at,encrypted_password,raw_app_meta_data) values
    (worker,'enrollment-new@example.invalid',now(),'synthetic-managed',
      jsonb_build_object('xrmovi_staff_managed_company_id',company,'xrmovi_staff_invite_id',invite));
  perform set_config('request.jwt.claims','{"role":"service_role"}',true);
  perform public.xrmovi_staff_finalize_managed(invite,actor,worker,repeat('1',64),repeat('2',64),clock_timestamp()+interval '1 day');
  perform set_config('request.jwt.claim.sub',worker::text,true);
  perform set_config('request.jwt.claims','{}',true);
  if xrmovi.staff_actor_has_permission(company,worker,'vehicles','view') or
    not (public.xrmovi_staff_credentials_status()->>'password_change_required')::boolean then
    raise exception 'Managed account obtained the company permission before rotation';
  end if;
  begin
    perform public.xrmovi_assert_company_access(company);
    raise exception 'Managed user escaped the guard of a legacy RPC';
  exception when insufficient_privilege then null; end;
  begin
    perform public.xrmovi_freemium_register('Empresa indevida');
    raise exception 'Managed user created another subscription';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',actor::text,true);
  begin
    perform public.xrmovi_staff_reissue_prepare(company,holder,repeat('4',64),repeat('5',64),clock_timestamp()+interval '1 day');
    raise exception 'A manager reset an independent account';
  exception when insufficient_privilege then null; end;
  ticket := public.xrmovi_staff_reissue_prepare(company,worker,repeat('4',64),repeat('5',64),clock_timestamp()+interval '1 day');
  perform set_config('request.jwt.claims','{"role":"service_role"}',true);
  if public.xrmovi_staff_reissue_finish(company,worker,actor,ticket) then
    raise exception 'Reissue was confirmed before the Auth update';
  end if;
  update auth.users set encrypted_password='synthetic-reissued' where id=worker;
  if not public.xrmovi_staff_reissue_finish(company,worker,actor,ticket) then
    raise exception 'Verified recovery did not complete';
  end if;
  perform set_config('request.jwt.claims','{}',true);
  perform public.xrmovi_staff_update_profile(company,holder,'Nome revisado','Coordenação');
  perform public.xrmovi_staff_remove(company,holder,'Remoção de teste');
  if exists (select from xrmovi.memberships m where m.company_id=company and m.user_id=holder)
    or not exists (select from auth.users where id=holder)
    or jsonb_array_length(public.xrmovi_staff_history(company,holder)) < 3 then
    raise exception 'Removal changed the Auth identity or lost the history';
  end if;
end;
$test$;
rollback;
