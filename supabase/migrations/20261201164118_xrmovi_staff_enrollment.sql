create table if not exists xrmovi.staff_invites (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references xrmovi.companies(id),
  actor_user_id uuid not null references auth.users(id),
  email text not null,
  full_name text not null,
  job_title text,
  access_role text not null check (access_role in ('administrator','collaborator')),
  member_status text not null check (member_status in ('active','blocked')),
  permissions jsonb not null,
  expires_at timestamptz not null default (now() + interval '7 days'),
  accepted_at timestamptz,
  canceled_at timestamptz
);

create unique index if not exists xrmovi_staff_active_invite_idx on xrmovi.staff_invites(company_id, email)
  where accepted_at is null and canceled_at is null;
create index if not exists xrmovi_staff_invite_email_idx on xrmovi.staff_invites(email);
alter table xrmovi.staff_invites enable row level security;
revoke all on table xrmovi.staff_invites from public, anon, authenticated, service_role;

create or replace function public.xrmovi_staff_prepare_enrollment(
  cid uuid, p_email text, p_name text, p_job_title text, p_role text, p_status text, p_permissions jsonb
)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  actor_role text;
  email_address text := lower(btrim(coalesce(p_email, '')));
  invite_id uuid;
  normalized jsonb;
begin
  perform xrmovi.staff_manager_role(cid, actor, 'create');
  perform xrmovi.lock_company_account(cid);
  actor_role := xrmovi.staff_manager_role(cid, actor, 'create');
  if p_role is null or p_role not in ('administrator','collaborator') or p_status is null
    or p_status not in ('active','blocked') or length(coalesce(btrim(p_name), '')) not between 2 and 160
    or length(coalesce(btrim(p_job_title),'')) > 120 or length(email_address) > 320
    or email_address !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
    or jsonb_typeof(p_permissions) is distinct from 'array' then
    raise exception 'Dados do funcionário inválidos.' using errcode = '22023';
  end if;
  if p_role = 'administrator' and actor_role <> 'owner' then
    raise exception 'Somente o titular pode designar administradores.' using errcode = '42501';
  end if;
  if jsonb_array_length(p_permissions) > (select count(*) from xrmovi.staff_permission_catalog)
    or exists (select 1 from jsonb_array_elements(p_permissions) x where jsonb_typeof(x) <> 'object') then
    raise exception 'Lista de permissões inválida.' using errcode = '22023';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('module', p.module, 'operation', p.operation)
    order by p.module, p.operation), '[]'::jsonb) into normalized
  from xrmovi.staff_permission_catalog p join
    (select distinct r.module, r.operation from jsonb_to_recordset(p_permissions) r(module text, operation text)) q
    using (module, operation);
  if jsonb_array_length(normalized) <> jsonb_array_length(p_permissions) then
    raise exception 'Permissões duplicadas ou inválidas.' using errcode = '22023';
  end if;
  if exists (select 1 from jsonb_to_recordset(normalized) q(module text, operation text)
    where (p_role = 'collaborator' and q.module = 'employees')
      or not xrmovi.staff_actor_has_permission(cid, actor, q.module, q.operation)) then
    raise exception 'Você não pode conceder essas permissões.' using errcode = '42501';
  end if;
  if exists (select 1 from xrmovi.memberships m join auth.users u on u.id = m.user_id
    where m.company_id = cid and lower(u.email) = email_address) then
    raise exception 'Já existe um vínculo para este e-mail na empresa.' using errcode = '23514';
  end if;
  update xrmovi.staff_invites i set canceled_at = now() where i.company_id = cid and i.email = email_address
    and i.accepted_at is null and i.canceled_at is null and i.expires_at <= now();
  insert into xrmovi.staff_invites(company_id, actor_user_id, email, full_name, job_title, access_role,
    member_status, permissions) values (cid, actor, email_address, btrim(p_name), nullif(btrim(p_job_title), ''),
      p_role, p_status, normalized) on conflict do nothing returning id into invite_id;
  if invite_id is null then raise exception 'Já existe um convite pendente.' using errcode = '23514'; end if;
  insert into xrmovi.staff_activity_log(company_id, actor_user_id, action, after_data)
    values (cid, actor, 'staff_invited', jsonb_build_object('invite_id', invite_id, 'role', p_role));
  return invite_id;
end;
$function$;

create or replace function public.xrmovi_staff_enrollment_details(p_invite uuid, p_actor uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare result jsonb;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Acesso exclusivo do serviço.' using errcode = '42501';
  end if;
  select jsonb_build_object('company_id', i.company_id, 'email', i.email, 'full_name', i.full_name,
    'existing_auth', exists(select 1 from auth.users u where lower(u.email) = i.email)) into result
  from xrmovi.staff_invites i where i.id = p_invite and i.actor_user_id = p_actor
    and i.accepted_at is null and i.canceled_at is null and i.expires_at > now();
  return result;
end;
$function$;

create or replace function xrmovi.staff_finish_invite(
  p_invite uuid, p_user uuid, p_managed boolean, p_actor uuid default null,
  p_salt text default null, p_verifier text default null, p_expires timestamptz default null
)
returns jsonb language plpgsql security invoker set search_path = ''
as $function$
declare
  invitation xrmovi.staff_invites%rowtype;
  company uuid;
  metadata jsonb;
  inviter_role text;
begin
  select i.company_id into company from xrmovi.staff_invites i where i.id = p_invite;
  if company is null then raise exception 'Convite inválido.' using errcode = '42501'; end if;
  perform xrmovi.lock_company_account(company);
  select * into invitation from xrmovi.staff_invites i where i.id = p_invite for update;
  if not found or invitation.accepted_at is not null or invitation.canceled_at is not null or invitation.expires_at <= now()
    or (p_managed and invitation.actor_user_id is distinct from p_actor) then
    raise exception 'Convite inválido ou já utilizado.' using errcode = '42501';
  end if;
  select u.raw_app_meta_data into metadata from auth.users u where u.id = p_user
    and lower(u.email) = invitation.email and u.email_confirmed_at is not null for update;
  if not found then raise exception 'Confirme o e-mail autorizado para aceitar este convite.' using errcode = '42501'; end if;
  if p_managed then
    if metadata ->> 'xrmovi_staff_invite_id' is distinct from p_invite::text then
      raise exception 'A identidade Auth não pertence a este cadastro.' using errcode = '42501';
    end if;
    perform xrmovi.staff_enroll_credentials(p_user, company, p_salt, p_verifier, p_expires);
  elsif not xrmovi.staff_credentials_ready(p_user) then
    raise exception 'Finalize o primeiro acesso antes de aceitar um convite.' using errcode = '42501';
  end if;
  select xrmovi.staff_access_role(m.role) into inviter_role from xrmovi.memberships m
    where m.company_id = company and m.user_id = invitation.actor_user_id;
  if inviter_role is null or inviter_role not in ('owner','administrator')
    or (inviter_role <> 'owner' and invitation.access_role = 'administrator')
    or not xrmovi.staff_permission_is_granted(company, invitation.actor_user_id, 'employees', 'create')
    or exists (select 1 from jsonb_to_recordset(invitation.permissions) q(module text, operation text)
      where not xrmovi.staff_permission_is_granted(company, invitation.actor_user_id, q.module, q.operation)) then
    raise exception 'O convite não está mais autorizado.' using errcode = '42501';
  end if;
  insert into xrmovi.memberships(company_id, user_id, role) values(company, p_user, invitation.access_role);
  insert into xrmovi.staff_members(company_id, user_id, full_name, job_title, status)
    values(company, p_user, invitation.full_name, invitation.job_title, invitation.member_status);
  insert into xrmovi.staff_permissions(company_id, user_id, module, operation)
    select company, p_user, q.module, q.operation from jsonb_to_recordset(invitation.permissions) q(module text, operation text);
  update xrmovi.staff_invites set accepted_at = now() where id = p_invite;
  insert into xrmovi.staff_activity_log(company_id, actor_user_id, subject_user_id, action, after_data)
    values(company, case when p_managed then p_actor else p_user end, p_user, 'staff_enrolled',
      jsonb_build_object('role', invitation.access_role, 'status', invitation.member_status, 'managed', p_managed));
  return jsonb_build_object('company_id', company, 'user_id', p_user, 'role', invitation.access_role);
end;
$function$;

create or replace function public.xrmovi_staff_finalize_managed(
  p_invite uuid, p_actor uuid, p_user uuid, p_salt text, p_verifier text, p_expires timestamptz
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Acesso exclusivo do serviço.' using errcode = '42501';
  end if;
  return xrmovi.staff_finish_invite(p_invite, p_user, true, p_actor, p_salt, p_verifier, p_expires);
end;
$function$;

create or replace function public.xrmovi_staff_accept_invite(p_invite uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or auth.jwt() ->> 'is_anonymous' = 'true' then
    raise exception 'Entre na conta convidada.' using errcode = '42501';
  end if;
  return xrmovi.staff_finish_invite(p_invite, auth.uid(), false);
end;
$function$;

create or replace function public.xrmovi_staff_my_invites()
returns jsonb language sql stable security definer set search_path = ''
as $function$
  select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'company_id', i.company_id,
    'company_name', c.name, 'role', i.access_role, 'expires_at', i.expires_at) order by i.expires_at), '[]'::jsonb)
  from auth.users u join xrmovi.staff_invites i on i.email = lower(u.email)
  join xrmovi.companies c on c.id = i.company_id
  where u.id = auth.uid() and u.email_confirmed_at is not null and xrmovi.staff_credentials_ready(u.id)
    and i.accepted_at is null and i.canceled_at is null and i.expires_at > now();
$function$;

revoke all on function xrmovi.staff_finish_invite(uuid, uuid, boolean, uuid, text, text, timestamptz),
  public.xrmovi_staff_enrollment_details(uuid, uuid),
  public.xrmovi_staff_finalize_managed(uuid, uuid, uuid, text, text, timestamptz),
  public.xrmovi_staff_prepare_enrollment(uuid, text, text, text, text, text, jsonb),
  public.xrmovi_staff_accept_invite(uuid), public.xrmovi_staff_my_invites()
  from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_staff_prepare_enrollment(uuid, text, text, text, text, text, jsonb),
  public.xrmovi_staff_accept_invite(uuid), public.xrmovi_staff_my_invites() to authenticated;
grant execute on function public.xrmovi_staff_enrollment_details(uuid, uuid),
  public.xrmovi_staff_finalize_managed(uuid, uuid, uuid, text, text, timestamptz) to service_role;

create or replace function public.xrmovi_staff_update_profile(cid uuid, p_user uuid, p_name text, p_job_title text)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  previous jsonb;
  current_profile jsonb;
begin
  perform xrmovi.staff_target_role(cid, actor, p_user, 'edit');
  if length(coalesce(btrim(p_name), '')) not between 2 and 160 or length(coalesce(btrim(p_job_title),'')) > 120 then
    raise exception 'Nome ou cargo inválido.' using errcode = '22023';
  end if;
  select jsonb_build_object('full_name',s.full_name,'job_title',s.job_title) into strict previous
    from xrmovi.staff_members s where s.company_id = cid and s.user_id = p_user;
  current_profile := jsonb_build_object('full_name',btrim(p_name),'job_title',nullif(btrim(p_job_title),''));
  if previous is distinct from current_profile then
    update xrmovi.staff_members set full_name = btrim(p_name), job_title = nullif(btrim(p_job_title),''), updated_at = now()
      where company_id = cid and user_id = p_user;
    insert into xrmovi.staff_activity_log(company_id, actor_user_id, subject_user_id, action, before_data, after_data)
      values(cid, actor, p_user, 'staff_profile_changed', previous, current_profile);
  end if;
  return current_profile;
end;
$function$;

create or replace function public.xrmovi_staff_remove(cid uuid, p_user uuid, p_reason text)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare actor uuid := auth.uid(); previous jsonb;
begin
  perform xrmovi.staff_target_role(cid, actor, p_user, 'delete');
  if length(btrim(coalesce(p_reason,''))) not between 4 and 500 then
    raise exception 'Informe a justificativa.' using errcode = '22023';
  end if;
  select jsonb_build_object('role',m.role,'status',s.status,'permissions',xrmovi.staff_granted_permissions(cid,p_user))
    into strict previous from xrmovi.staff_members s join xrmovi.memberships m using(company_id,user_id)
    where s.company_id = cid and s.user_id = p_user;
  delete from xrmovi.memberships where company_id = cid and user_id = p_user;
  insert into xrmovi.staff_activity_log(company_id, actor_user_id, subject_user_id, action, before_data, reason)
    values(cid, actor, p_user, 'staff_removed', previous, btrim(p_reason));
  return true;
end;
$function$;

create or replace function public.xrmovi_staff_history(cid uuid, p_user uuid, p_limit integer default 30)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare result jsonb;
begin
  if not xrmovi.staff_actor_has_permission(cid,auth.uid(),'employees','view') or
     not xrmovi.staff_actor_has_permission(cid,auth.uid(),'activities','view') then
    raise exception 'Você não tem permissão para consultar este histórico.' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(to_jsonb(events) order by events.occurred_at desc, events.id desc),'[]'::jsonb) into result
    from (select l.* from xrmovi.staff_activity_log l where l.company_id = cid
      and (p_user is null or l.subject_user_id = p_user)
      order by l.occurred_at desc, l.id desc limit greatest(1,least(coalesce(p_limit,30),100))) events;
  return result;
end;
$function$;

revoke all on function public.xrmovi_staff_update_profile(uuid, uuid, text, text),
  public.xrmovi_staff_remove(uuid, uuid, text), public.xrmovi_staff_history(uuid, uuid, integer)
  from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_staff_update_profile(uuid, uuid, text, text),
  public.xrmovi_staff_remove(uuid, uuid, text), public.xrmovi_staff_history(uuid, uuid, integer) to authenticated;

create or replace function xrmovi.staff_is_exclusively_managed(p_company uuid, p_user uuid)
returns boolean language sql stable security invoker set search_path = ''
as $function$
  select exists (select from xrmovi.staff_credentials c join auth.users u on u.id = c.user_id
    where c.managed_company_id = p_company and c.user_id = p_user
      and u.raw_app_meta_data ->> 'xrmovi_staff_managed_company_id' = p_company::text)
    and not exists (select from xrmovi.memberships m where m.user_id = p_user and m.company_id <> p_company)
    and not exists (select from xrmovi.billing_accounts a where a.owner_id = p_user);
$function$;
revoke all on function xrmovi.staff_is_exclusively_managed(uuid,uuid) from public, anon, authenticated, service_role;

create or replace function public.xrmovi_staff_reissue_prepare(
  cid uuid, p_user uuid, p_salt text, p_verifier text, p_expires timestamptz
)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare actor uuid := auth.uid(); fingerprint text; ticket uuid;
begin
  perform xrmovi.staff_target_role(cid,actor,p_user,'edit');
  select md5(u.encrypted_password) into fingerprint from auth.users u where u.id = p_user for update;
  if fingerprint is null or not xrmovi.staff_is_exclusively_managed(cid,p_user) then
    raise exception 'A recuperação desta conta deve ser feita pelo titular.' using errcode = '42501';
  end if;
  if p_salt is null or p_salt !~ '^[0-9a-f]{64}$' or p_verifier is null or p_verifier !~ '^[0-9a-f]{64}$'
    or p_expires is null or p_expires <= clock_timestamp() or p_expires > clock_timestamp() + interval '2 days' then
    raise exception 'Credencial inválida.' using errcode = '22023';
  end if;
  update xrmovi.staff_credentials c set password_change_required = true, ready_after = null,
    reissue_id = gen_random_uuid(), reissue_by = actor, reissue_started_at = clock_timestamp(),
    salt = p_salt, verifier = p_verifier, auth_fingerprint = fingerprint, temporary_expires_at = p_expires,
    transition_id = null, candidate_verifier = null
  where c.user_id = p_user
    and (c.reissue_id is null or c.reissue_started_at < clock_timestamp() - interval '5 minutes')
    and (not c.password_change_required or c.transition_id is null or c.temporary_expires_at <= clock_timestamp())
    returning c.reissue_id into ticket;
  if ticket is null then raise exception 'Existe uma alteração de senha em andamento.' using errcode = '23514'; end if;
  return ticket;
end;
$function$;

create or replace function public.xrmovi_staff_reissue_finish(cid uuid, p_user uuid, p_actor uuid, p_ticket uuid)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare fingerprint text;
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Acesso exclusivo do serviço.' using errcode = '42501'; end if;
  perform xrmovi.lock_company_account(cid);
  select md5(u.encrypted_password) into fingerprint from auth.users u where u.id = p_user for update;
  if fingerprint is null or not xrmovi.staff_is_exclusively_managed(cid,p_user) then return false; end if;
  update xrmovi.staff_credentials c set reissue_id = null, reissue_by = null, reissue_started_at = null,
    issued_after = clock_timestamp(), auth_fingerprint = fingerprint
  where c.user_id = p_user and c.managed_company_id = cid and c.reissue_id = p_ticket
    and c.reissue_by = p_actor and c.auth_fingerprint is distinct from fingerprint
    and exists (select from xrmovi.staff_members s where s.company_id = cid and s.user_id = p_user)
    and xrmovi.staff_permission_is_granted(cid,p_actor,'employees','edit');
  if not found then return false; end if;
  insert into xrmovi.staff_activity_log(company_id,actor_user_id,subject_user_id,action)
    values(cid,p_actor,p_user,'staff_temporary_password_reissued');
  return true;
end;
$function$;

revoke all on function public.xrmovi_staff_reissue_prepare(uuid,uuid,text,text,timestamptz),
  public.xrmovi_staff_reissue_finish(uuid,uuid,uuid,uuid) from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_staff_reissue_prepare(uuid,uuid,text,text,timestamptz) to authenticated;
grant execute on function public.xrmovi_staff_reissue_finish(uuid,uuid,uuid,uuid) to service_role;
