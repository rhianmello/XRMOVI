alter table xrmovi.memberships drop constraint if exists memberships_role_check;
alter table xrmovi.memberships add constraint memberships_role_check
  check (role in ('owner', 'manager', 'driver', 'administrator', 'collaborator'));

create table if not exists xrmovi.staff_members (
  company_id uuid not null,
  user_id uuid not null,
  full_name text not null check (length(btrim(full_name)) between 2 and 160),
  job_title text check (length(job_title) <= 120),
  status text not null default 'active' check (status in ('active', 'blocked')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (company_id, user_id),
  foreign key (company_id, user_id) references xrmovi.memberships(company_id, user_id) on delete cascade
);

create table if not exists xrmovi.staff_permission_catalog (
  module text not null,
  operation text not null check (operation in ('view', 'create', 'edit', 'delete', 'approve', 'export')),
  feature_code text not null references xrmovi.entitlement_features(code),
  primary key (module, operation)
);

create table if not exists xrmovi.staff_permissions (
  company_id uuid not null,
  user_id uuid not null,
  module text not null,
  operation text not null,
  primary key (company_id, user_id, module, operation),
  foreign key (company_id, user_id) references xrmovi.staff_members(company_id, user_id) on delete cascade,
  foreign key (module, operation) references xrmovi.staff_permission_catalog(module, operation)
);

create table if not exists xrmovi.staff_activity_log (
  id bigint generated always as identity primary key,
  company_id uuid not null references xrmovi.companies(id),
  actor_user_id uuid,
  subject_user_id uuid,
  action text not null,
  before_data jsonb,
  after_data jsonb,
  reason text,
  occurred_at timestamptz not null default clock_timestamp()
);

create index if not exists xrmovi_staff_activity_company_occurred_idx
  on xrmovi.staff_activity_log (company_id, occurred_at desc, id desc);

alter table xrmovi.staff_members enable row level security;
alter table xrmovi.staff_permission_catalog enable row level security;
alter table xrmovi.staff_permissions enable row level security;
alter table xrmovi.staff_activity_log enable row level security;

revoke all on table xrmovi.staff_members, xrmovi.staff_permission_catalog, xrmovi.staff_permissions,
  xrmovi.staff_activity_log from public, anon, authenticated, service_role;

insert into xrmovi.staff_permission_catalog(module, operation, feature_code)
select modules.module, operations.operation, modules.feature_code
from (values
  ('overview', 'dashboard_basic', array['view']),
  ('management_dashboard', 'dashboard_management', array['view']),
  ('vehicles', 'vehicles', array['view','create','edit','delete']),
  ('drivers', 'drivers', array['view','create','edit','delete']),
  ('mileage', 'odometer_manual', array['view','create','edit','delete']),
  ('oil', 'oil_manual', array['view','create','edit','delete']),
  ('fuel', 'fuel_manual', array['view','create','edit','delete']),
  ('maintenance', 'maintenance_manual', array['view','create','edit','delete']),
  ('work_orders', 'work_orders', array['view','create','edit','delete']),
  ('expenses', 'expenses_manual', array['view','create','edit','delete']),
  ('contracts', 'contracts', array['view','create','edit','delete']),
  ('fines', 'fines_basic', array['view','create','edit','delete']),
  ('documents', 'documents', array['view','create','edit','delete','export']),
  ('attachments', 'attachments', array['view','create','edit','delete','export']),
  ('alerts', 'maintenance_alerts', array['view','edit']),
  ('expiry_alerts', 'expiry_alerts', array['view','edit']),
  ('notifications', 'operational_notifications', array['view','edit']),
  ('history', 'history', array['view']),
  ('activities', 'audit_history', array['view']),
  ('financial_reports', 'financial_reports', array['view','export']),
  ('pdf_reports', 'pdf_reports', array['view','export']),
  ('pdf_photos', 'pdf_with_photos', array['view','export']),
  ('excel_reports', 'excel_management', array['view','export']),
  ('simple_export', 'basic_export', array['export']),
  ('qr', 'qr', array['view','create','edit','delete']),
  ('approvals', 'submission_approval', array['view','approve']),
  ('driver_submissions', 'driver_submissions', array['view','create']),
  ('employees', 'employees', array['view','create','edit','delete']),
  ('employee_presence', 'employee_presence', array['view']),
  ('advanced_filters', 'advanced_filters', array['view']),
  ('advanced_indicators', 'advanced_indicators', array['view']),
  ('vehicle_ranking', 'vehicle_ranking', array['view']),
  ('cost_per_km', 'cost_per_km', array['view']),
  ('bulk_operations', 'bulk_operations', array['create','edit']),
  ('company_branding', 'company_branding', array['view','edit']),
  ('fuel_quality', 'fuel_quality', array['view']),
  ('fleet_assistant', 'fleet_assistant', array['view']),
  ('automations', 'operational_automations', array['view','edit'])
) as modules(module, feature_code, operation_codes)
cross join lateral unnest(modules.operation_codes) as operations(operation)
on conflict (module, operation) do nothing;

create or replace function xrmovi.staff_access_role(p_role text)
returns text language sql immutable security invoker set search_path = ''
as $function$
  select case p_role when 'manager' then 'administrator' when 'driver' then 'collaborator' else p_role end;
$function$;

revoke all on function xrmovi.staff_access_role(text) from public, anon, authenticated, service_role;

-- Retain the original membership and role. The directory normalizes historical
-- roles so the operational routes can be migrated without replacing identities.
with legacy_members as (
  insert into xrmovi.staff_members (company_id, user_id, full_name, created_at, updated_at)
  select m.company_id, m.user_id,
    case when length(split_part(u.email, '@', 1)) between 2 and 160 then split_part(u.email, '@', 1)
      else 'Funcionário' end,
    m.created_at, m.created_at
  from xrmovi.memberships m join auth.users u on u.id = m.user_id
  where m.role in ('manager', 'driver')
  on conflict (company_id, user_id) do nothing
  returning company_id, user_id
)
insert into xrmovi.staff_permissions(company_id, user_id, module, operation)
select lm.company_id, lm.user_id, p.module, p.operation
from legacy_members lm
join xrmovi.memberships m on (m.company_id, m.user_id) = (lm.company_id, lm.user_id)
join xrmovi.staff_permission_catalog p
  on (p.operation = 'view' and p.module in ('overview','vehicles','drivers','mileage','oil','fuel','maintenance','history'))
  or (m.role = 'manager' and p.module in ('vehicles','drivers','mileage','oil','fuel','maintenance','expenses','fines')
    and p.operation in ('view','create','edit'))
on conflict (company_id, user_id, module, operation) do nothing;

create or replace function xrmovi.staff_permission_is_granted(
  p_company uuid, p_user uuid, p_module text, p_operation text
)
returns boolean language sql stable security invoker set search_path = ''
as $function$
  select exists (
    select 1 from xrmovi.memberships m
    join xrmovi.account_companies ac on ac.company_id = m.company_id
    join xrmovi.billing_accounts a on a.id = ac.account_id
    cross join lateral xrmovi.billing_account_commercial_access(a.id) access_context
    join xrmovi.staff_permission_catalog p on p.module = p_module and p.operation = p_operation
    left join xrmovi.staff_members s on (s.company_id, s.user_id) = (m.company_id, m.user_id)
    where m.company_id = p_company and m.user_id = p_user
      and xrmovi.tier_entitles(access_context.tier_code, p.feature_code)
      and (
        (m.role = 'owner' and a.owner_id = m.user_id)
        or (m.role <> 'owner' and s.status = 'active'
          and xrmovi.tier_entitles(access_context.tier_code, 'employees')
          and exists (select 1 from xrmovi.staff_permissions permission
            where (permission.company_id, permission.user_id) = (m.company_id, m.user_id)
              and (permission.module, permission.operation) = (p.module, p.operation)))
      )
  );
$function$;

revoke all on function xrmovi.staff_permission_is_granted(uuid, uuid, text, text)
  from public, anon, authenticated, service_role;

create or replace function xrmovi.staff_actor_has_permission(
  p_company uuid, p_user uuid, p_module text, p_operation text
)
returns boolean language plpgsql stable security invoker set search_path = ''
as $function$
begin
  if p_user is null or auth.jwt() ->> 'is_anonymous' = 'true' or not xrmovi.staff_credentials_ready(p_user) then
    return false;
  end if;
  return xrmovi.staff_permission_is_granted(p_company, p_user, p_module, p_operation);
end;
$function$;

revoke all on function xrmovi.staff_actor_has_permission(uuid, uuid, text, text)
  from public, anon, authenticated, service_role;

create or replace function xrmovi.staff_manager_role(p_company uuid, p_actor uuid, p_operation text)
returns text language plpgsql stable security invoker set search_path = ''
as $function$
declare
  actor_role text;
begin
  select xrmovi.staff_access_role(m.role) into actor_role from xrmovi.memberships m
    where m.company_id = p_company and m.user_id = p_actor;
  if actor_role is null or actor_role not in ('owner', 'administrator')
    or not xrmovi.staff_actor_has_permission(p_company, p_actor, 'employees', p_operation) then
    raise exception 'Você não tem permissão para gerenciar esta equipe.' using errcode = '42501';
  end if;
  return actor_role;
end;
$function$;

revoke all on function xrmovi.staff_manager_role(uuid, uuid, text)
  from public, anon, authenticated, service_role;

create or replace function xrmovi.staff_target_role(
  p_company uuid, p_actor uuid, p_subject uuid, p_operation text
)
returns text language plpgsql security invoker set search_path = ''
as $function$
declare
  actor_role text;
  target_role text;
begin
  if p_subject is null or p_actor is not distinct from p_subject then
    raise exception 'Você não pode editar suas próprias permissões.' using errcode = '42501';
  end if;
  perform xrmovi.staff_manager_role(p_company, p_actor, p_operation);
  perform xrmovi.lock_company_account(p_company);
  actor_role := xrmovi.staff_manager_role(p_company, p_actor, p_operation);
  select xrmovi.staff_access_role(m.role) into target_role from xrmovi.memberships m
    join xrmovi.staff_members s on (s.company_id, s.user_id) = (m.company_id, m.user_id)
    where m.company_id = p_company and m.user_id = p_subject for update of m, s;
  if target_role is null or target_role = 'owner' or (actor_role <> 'owner' and target_role = 'administrator') then
    raise exception 'O perfil solicitado está fora do seu nível de acesso.' using errcode = '42501';
  end if;
  if actor_role <> 'owner' and exists (
    select 1 from xrmovi.staff_permissions p where p.company_id = p_company and p.user_id = p_subject
      and not xrmovi.staff_actor_has_permission(p_company, p_actor, p.module, p.operation)
  ) then
    raise exception 'O funcionário possui permissões fora do seu alcance.' using errcode = '42501';
  end if;
  return actor_role;
end;
$function$;

revoke all on function xrmovi.staff_target_role(uuid, uuid, uuid, text)
  from public, anon, authenticated, service_role;

create or replace function xrmovi.staff_granted_permissions(p_company uuid, p_user uuid)
returns jsonb language sql stable security invoker set search_path = ''
as $function$
  select coalesce(jsonb_agg(jsonb_build_object('module', p.module, 'operation', p.operation)
    order by p.module, p.operation), '[]'::jsonb)
  from xrmovi.staff_permissions p where p.company_id = p_company and p.user_id = p_user;
$function$;

revoke all on function xrmovi.staff_granted_permissions(uuid, uuid) from public, anon, authenticated, service_role;

create or replace function public.xrmovi_staff_set_access(
  cid uuid, p_user uuid, p_role text, p_permissions jsonb
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  actor_role text;
  previous_state jsonb;
  following_state jsonb;
  requested jsonb;
begin
  actor_role := xrmovi.staff_target_role(cid, actor, p_user, 'edit');
  if p_role is null or p_role not in ('administrator', 'collaborator') then
    raise exception 'Perfil de acesso inválido.' using errcode = '22023';
  end if;
  if p_role = 'administrator' and actor_role <> 'owner' then
    raise exception 'Somente o titular pode designar administradores.' using errcode = '42501';
  end if;
  if jsonb_typeof(p_permissions) is distinct from 'array' then
    raise exception 'Informe uma lista de permissões.' using errcode = '22023';
  end if;
  if jsonb_array_length(p_permissions) > (select count(*) from xrmovi.staff_permission_catalog)
    or exists (select 1 from jsonb_array_elements(p_permissions) x where jsonb_typeof(x) <> 'object') then
    raise exception 'Lista de permissões inválida.' using errcode = '22023';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('module', q.module, 'operation', q.operation)
    order by q.module, q.operation), '[]'::jsonb) into requested
  from (select distinct r.module, r.operation from jsonb_to_recordset(p_permissions) r(module text, operation text)) q
  join xrmovi.staff_permission_catalog p on (p.module, p.operation) = (q.module, q.operation);
  if jsonb_array_length(requested) <> jsonb_array_length(p_permissions) then
    raise exception 'Permissões duplicadas ou inválidas.' using errcode = '22023';
  end if;
  if p_role = 'collaborator' and exists (select 1 from jsonb_to_recordset(requested) q(module text, operation text)
      where q.module = 'employees') then
    raise exception 'Gestão de funcionários exige perfil de administrador.' using errcode = '42501';
  end if;
  if exists (select 1 from jsonb_to_recordset(requested) q(module text, operation text)
      where not xrmovi.staff_actor_has_permission(cid, actor, q.module, q.operation)) then
    raise exception 'Você não pode conceder uma permissão que não possui.' using errcode = '42501';
  end if;

  select jsonb_build_object('role', xrmovi.staff_access_role(m.role),
    'permissions', xrmovi.staff_granted_permissions(cid, p_user)) into previous_state
  from xrmovi.memberships m where m.company_id = cid and m.user_id = p_user;
  following_state := jsonb_build_object('role', p_role, 'permissions', requested);
  if previous_state is not distinct from following_state then return following_state; end if;

  update xrmovi.memberships m set role = p_role where m.company_id = cid and m.user_id = p_user;
  delete from xrmovi.staff_permissions p where p.company_id = cid and p.user_id = p_user;
  insert into xrmovi.staff_permissions (company_id, user_id, module, operation)
    select cid, p_user, q.module, q.operation from jsonb_to_recordset(requested) q(module text, operation text);
  update xrmovi.staff_members s set updated_at = now() where s.company_id = cid and s.user_id = p_user;
  insert into xrmovi.staff_activity_log (company_id, actor_user_id, subject_user_id, action, before_data, after_data)
    values (cid, actor, p_user, 'staff_access_changed', previous_state, following_state);
  return following_state;
end;
$function$;

revoke all on function public.xrmovi_staff_set_access(uuid, uuid, text, jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_staff_set_access(uuid, uuid, text, jsonb) to authenticated;

create or replace function public.xrmovi_staff_set_status(cid uuid, p_user uuid, p_status text, p_reason text)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  previous_status text;
begin
  perform xrmovi.staff_target_role(cid, actor, p_user, 'edit');
  if p_status is null or p_status not in ('active','blocked') or length(btrim(coalesce(p_reason, ''))) not between 4 and 500 then
    raise exception 'Informe uma situação válida e a justificativa.' using errcode = '22023';
  end if;
  select s.status into strict previous_status from xrmovi.staff_members s where s.company_id = cid and s.user_id = p_user;
  if previous_status is distinct from p_status then
    update xrmovi.staff_members s set status = p_status, updated_at = now()
      where s.company_id = cid and s.user_id = p_user;
    insert into xrmovi.staff_activity_log (company_id, actor_user_id, subject_user_id, action, before_data, after_data, reason)
      values (cid, actor, p_user, 'staff_status_changed', jsonb_build_object('status', previous_status),
        jsonb_build_object('status', p_status), btrim(p_reason));
  end if;
  return jsonb_build_object('user_id', p_user, 'status', p_status);
end;
$function$;

revoke all on function public.xrmovi_staff_set_status(uuid, uuid, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_staff_set_status(uuid, uuid, text, text) to authenticated;

create or replace function public.xrmovi_staff_list(cid uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare
  result jsonb;
begin
  if not xrmovi.staff_actor_has_permission(cid, auth.uid(), 'employees', 'view') then
    raise exception 'Você não tem permissão para consultar esta equipe.' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('user_id', s.user_id, 'company_id', s.company_id,
    'full_name', s.full_name, 'email', u.email, 'job_title', s.job_title, 'role', xrmovi.staff_access_role(m.role),
    'status', s.status, 'created_at', s.created_at, 'permissions', xrmovi.staff_granted_permissions(s.company_id, s.user_id))
    order by s.full_name, s.user_id), '[]'::jsonb) into result
  from xrmovi.staff_members s join xrmovi.memberships m on (m.company_id, m.user_id) = (s.company_id, s.user_id)
  join auth.users u on u.id = s.user_id
  where s.company_id = cid and m.role <> 'owner';
  return result;
end;
$function$;

revoke all on function public.xrmovi_staff_list(uuid) from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_staff_list(uuid) to authenticated;
