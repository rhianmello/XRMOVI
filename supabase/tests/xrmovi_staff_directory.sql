begin;

do $test$
declare
  owner_id uuid := gen_random_uuid();
  admin_id uuid := gen_random_uuid();
  member_id uuid := gen_random_uuid();
  stranger_id uuid := gen_random_uuid();
  target_company uuid;
  billing_id uuid;
  signup jsonb;
  directory jsonb;
begin
  if has_table_privilege('authenticated', 'xrmovi.staff_permissions', 'INSERT, UPDATE, DELETE, SELECT')
    or has_function_privilege('anon', 'public.xrmovi_staff_list(uuid)', 'EXECUTE') then
    raise exception 'Staff data is exposed to callers without authorization';
  end if;

  insert into auth.users(id,email,email_confirmed_at) values
    (owner_id, 'staff-owner@example.invalid', now()), (admin_id, 'staff-admin@example.invalid', now()),
    (member_id, 'staff-member@example.invalid', now()), (stranger_id, 'staff-stranger@example.invalid', now());
  perform set_config('request.jwt.claim.sub', owner_id::text, true);
  signup := public.xrmovi_freemium_register('Empresa de equipe');
  target_company := (signup ->> 'company_id')::uuid;
  billing_id := (signup ->> 'account_id')::uuid;
  perform public.xrmovi_start_trial(target_company);

  insert into xrmovi.memberships(company_id, user_id, role) values
    (target_company, admin_id, 'administrator'), (target_company, member_id, 'collaborator');
  insert into xrmovi.staff_members(company_id, user_id, full_name) values
    (target_company, admin_id, 'Administradora'), (target_company, member_id, 'Colaborador');

  perform public.xrmovi_staff_set_access(target_company, admin_id, 'administrator',
    '[{"module":"employees","operation":"view"},{"module":"employees","operation":"edit"},{"module":"vehicles","operation":"view"}]');
  perform public.xrmovi_staff_set_access(target_company, member_id, 'collaborator',
    '[{"module":"mileage","operation":"create"}]');
  if not xrmovi.staff_actor_has_permission(target_company, member_id, 'mileage', 'create')
    or xrmovi.staff_actor_has_permission(target_company, member_id, 'mileage', 'delete')
    or xrmovi.staff_actor_has_permission(target_company, stranger_id, 'vehicles', 'view') then
    raise exception 'Effective permissions did not match the selected operation and company';
  end if;

  perform set_config('request.jwt.claim.sub', admin_id::text, true);
  directory := public.xrmovi_staff_list(target_company);
  if jsonb_array_length(directory) <> 2 then
    raise exception 'Authorized directory should exclude the account owner';
  end if;
  begin
    perform public.xrmovi_staff_set_access(target_company, member_id, 'collaborator',
      '[{"module":"fuel","operation":"delete"}]');
    raise exception 'An administrator granted rights beyond their own';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.xrmovi_staff_set_access(target_company, admin_id, 'administrator', '[]');
    raise exception 'An employee modified their own privileges';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.xrmovi_staff_set_access(target_company, owner_id, 'collaborator', '[]');
    raise exception 'The owner could be demoted by an employee';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.xrmovi_staff_set_access(target_company, member_id, 'collaborator',
      '[{"module":"vehicles","operation":"view"}]');
    raise exception 'An administrator removed a permission they did not control';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub', owner_id::text, true);
  perform public.xrmovi_staff_set_access(target_company, member_id, 'collaborator', '[]');
  perform set_config('request.jwt.claim.sub', admin_id::text, true);
  perform public.xrmovi_staff_set_access(target_company, member_id, 'collaborator',
    '[{"module":"vehicles","operation":"view"}]');
  if not xrmovi.staff_actor_has_permission(target_company, member_id, 'vehicles', 'view') then
    raise exception 'Delegation inside the administrator''s grant was rejected';
  end if;

  perform set_config('request.jwt.claim.sub', owner_id::text, true);
  perform public.xrmovi_staff_set_status(target_company, member_id, 'blocked', 'Bloqueio de teste');
  if xrmovi.staff_actor_has_permission(target_company, member_id, 'vehicles', 'view') then
    raise exception 'Blocked employee remained active';
  end if;
  perform public.xrmovi_staff_set_status(target_company, member_id, 'active', 'Desbloqueio de teste');
  if not xrmovi.staff_actor_has_permission(target_company, member_id, 'vehicles', 'view') then
    raise exception 'Unblocking lost existing permissions';
  end if;

  update xrmovi.billing_accounts set trial_end = now() where id = billing_id;
  if xrmovi.staff_actor_has_permission(target_company, member_id, 'vehicles', 'view')
    or not xrmovi.staff_actor_has_permission(target_company, owner_id, 'vehicles', 'view')
    or xrmovi.staff_actor_has_permission(target_company, owner_id, 'contracts', 'view')
    or not exists (select from xrmovi.staff_permissions p where p.company_id = target_company and p.user_id = member_id) then
    raise exception 'Free must suspend employee rights, retain data, and keep basic owner access';
  end if;

  if not exists (select from xrmovi.staff_activity_log l where l.company_id = target_company
    and l.subject_user_id = member_id and l.action = 'staff_status_changed') then
    raise exception 'Employee changes were not audited';
  end if;
end;
$test$;

rollback;
