create table if not exists xrmovi.staff_credentials (
  user_id uuid primary key references auth.users(id) on delete cascade,
  managed_company_id uuid not null references xrmovi.companies(id),
  password_change_required boolean not null default true,
  temporary_expires_at timestamptz,
  salt text,
  verifier text,
  auth_fingerprint text,
  transition_id uuid,
  candidate_verifier text,
  issued_after timestamptz not null default clock_timestamp(),
  reissue_id uuid,
  reissue_by uuid,
  reissue_started_at timestamptz,
  ready_after timestamptz,
  check (salt is null or salt ~ '^[0-9a-f]{64}$'),
  check (verifier is null or verifier ~ '^[0-9a-f]{64}$'),
  check (candidate_verifier is null or candidate_verifier ~ '^[0-9a-f]{64}$')
);

alter table xrmovi.staff_credentials enable row level security;
revoke all on table xrmovi.staff_credentials from public, anon, authenticated, service_role;

create or replace function xrmovi.staff_credentials_ready(p_user uuid)
returns boolean language sql stable security invoker set search_path = ''
as $function$
  select exists (
    select from auth.users u left join xrmovi.staff_credentials c on c.user_id = u.id
    where u.id = p_user and case
      when c.user_id is null then not (coalesce(u.raw_app_meta_data, '{}'::jsonb) ? 'xrmovi_staff_managed_company_id')
      else not c.password_change_required and c.ready_after is not null and p_user = auth.uid()
        and exists (select from auth.sessions s where s.user_id = p_user
          and s.id::text = auth.jwt() ->> 'session_id' and s.created_at > c.ready_after
          and (s.not_after is null or s.not_after > now()))
    end
  );
$function$;

revoke all on function xrmovi.staff_credentials_ready(uuid) from public, anon, authenticated, service_role;

create or replace function public.xrmovi_staff_credentials_status()
returns jsonb language sql stable security definer set search_path = ''
as $function$
  select jsonb_build_object('managed', c.user_id is not null or
    coalesce(u.raw_app_meta_data, '{}'::jsonb) ? 'xrmovi_staff_managed_company_id',
    'password_change_required', coalesce(c.password_change_required,
      coalesce(u.raw_app_meta_data, '{}'::jsonb) ? 'xrmovi_staff_managed_company_id'),
    'expired', coalesce(c.password_change_required and c.temporary_expires_at <= now(), false),
    'ready', xrmovi.staff_credentials_ready(u.id))
  from auth.users u left join xrmovi.staff_credentials c on c.user_id = u.id where u.id = auth.uid();
$function$;

revoke all on function public.xrmovi_staff_credentials_status() from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_staff_credentials_status() to authenticated;

create or replace function xrmovi.staff_enroll_credentials(
  p_user uuid, p_company uuid, p_salt text, p_verifier text, p_expires timestamptz
)
returns void language plpgsql security invoker set search_path = ''
as $function$
declare fingerprint text;
begin
  if p_salt is null or p_salt !~ '^[0-9a-f]{64}$' or p_verifier is null or p_verifier !~ '^[0-9a-f]{64}$'
    or p_expires is null or p_expires <= clock_timestamp() or p_expires > clock_timestamp() + interval '2 days' then
    raise exception 'Credencial temporária inválida.' using errcode = '22023';
  end if;
  select md5(u.encrypted_password) into fingerprint from auth.users u
    where u.id = p_user and u.raw_app_meta_data ->> 'xrmovi_staff_managed_company_id' = p_company::text
      and u.email_confirmed_at is not null for update;
  if fingerprint is null then
    raise exception 'A conta Auth não foi criada para esta empresa.' using errcode = '42501';
  end if;
  insert into xrmovi.staff_credentials (user_id, managed_company_id, salt, verifier,
    temporary_expires_at, auth_fingerprint)
    values (p_user, p_company, p_salt, p_verifier, p_expires, fingerprint);
end;
$function$;

revoke all on function xrmovi.staff_enroll_credentials(uuid, uuid, text, text, timestamptz)
  from public, anon, authenticated, service_role;

create or replace function public.xrmovi_staff_rotation_salt(p_user uuid, p_session uuid)
returns text language plpgsql stable security definer set search_path = ''
as $function$
declare result text;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Acesso exclusivo do serviço.' using errcode = '42501';
  end if;
  select c.salt into result from xrmovi.staff_credentials c join auth.sessions s on s.user_id = c.user_id
    where c.user_id = p_user and s.id = p_session and c.password_change_required
      and c.reissue_id is null and s.created_at > c.issued_after
      and c.temporary_expires_at > now() and (s.not_after is null or s.not_after > now());
  if result is null then
    raise exception 'Credencial temporária ou sessão inválida.' using errcode = '42501';
  end if;
  return result;
end;
$function$;

create or replace function public.xrmovi_staff_rotation_begin(p_user uuid, p_session uuid, p_candidate text)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare c xrmovi.staff_credentials%rowtype;
begin
  perform public.xrmovi_staff_rotation_salt(p_user, p_session);
  select * into strict c from xrmovi.staff_credentials where user_id = p_user for update;
  if not c.password_change_required or c.reissue_id is not null or c.temporary_expires_at <= clock_timestamp() then
    raise exception 'Credencial temporária inválida.' using errcode = '42501';
  end if;
  if p_candidate is null or p_candidate !~ '^[0-9a-f]{64}$' or p_candidate = c.verifier then
    raise exception 'A senha definitiva deve ser diferente da temporária.' using errcode = '22023';
  end if;
  if c.transition_id is not null then
    if c.candidate_verifier = p_candidate then return c.transition_id; end if;
    raise exception 'Existe uma alteração de senha em andamento.' using errcode = '23514';
  end if;
  update xrmovi.staff_credentials set transition_id = gen_random_uuid(), candidate_verifier = p_candidate
    where user_id = p_user returning transition_id into c.transition_id;
  return c.transition_id;
end;
$function$;

create or replace function public.xrmovi_staff_rotation_finish(p_user uuid, p_transition uuid)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare fingerprint text; c xrmovi.staff_credentials%rowtype;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Acesso exclusivo do serviço.' using errcode = '42501';
  end if;
  select md5(u.encrypted_password) into fingerprint from auth.users u where u.id = p_user for update;
  select * into c from xrmovi.staff_credentials where user_id = p_user for update;
  if not found or p_transition is null or c.transition_id is distinct from p_transition then return false; end if;
  if not c.password_change_required then return true; end if;
  if fingerprint is null or fingerprint is not distinct from c.auth_fingerprint then return false; end if;
  update xrmovi.staff_credentials set password_change_required = false, ready_after = clock_timestamp(),
    salt = null, verifier = null, candidate_verifier = null, auth_fingerprint = null, temporary_expires_at = null
  where user_id = p_user;
  insert into xrmovi.staff_activity_log(company_id, actor_user_id, subject_user_id, action)
    values (c.managed_company_id, p_user, p_user, 'staff_password_changed');
  return true;
end;
$function$;

create or replace function public.xrmovi_staff_rotation_abort(p_user uuid, p_transition uuid)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare fingerprint text;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Acesso exclusivo do serviço.' using errcode = '42501';
  end if;
  select md5(u.encrypted_password) into fingerprint from auth.users u where u.id = p_user for update;
  update xrmovi.staff_credentials set transition_id = null, candidate_verifier = null
    where user_id = p_user and transition_id = p_transition and password_change_required
      and auth_fingerprint = fingerprint;
  return found;
end;
$function$;

revoke all on function public.xrmovi_staff_rotation_salt(uuid, uuid),
  public.xrmovi_staff_rotation_begin(uuid, uuid, text), public.xrmovi_staff_rotation_finish(uuid, uuid),
  public.xrmovi_staff_rotation_abort(uuid, uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_staff_rotation_salt(uuid, uuid),
  public.xrmovi_staff_rotation_begin(uuid, uuid, text), public.xrmovi_staff_rotation_finish(uuid, uuid),
  public.xrmovi_staff_rotation_abort(uuid, uuid)
  to service_role;

create or replace function xrmovi.staff_prevent_managed_owner()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  if exists (select from auth.users u where u.id = new.owner_id
    and coalesce(u.raw_app_meta_data,'{}'::jsonb) ? 'xrmovi_staff_managed_company_id') then
    raise exception 'Uma conta gerenciada não pode criar uma assinatura própria.' using errcode = '42501';
  end if;
  return new;
end;
$function$;
revoke all on function xrmovi.staff_prevent_managed_owner() from public, anon, authenticated, service_role;
drop trigger if exists xrmovi_staff_managed_owner_guard on xrmovi.billing_accounts;
create trigger xrmovi_staff_managed_owner_guard before insert or update of owner_id on xrmovi.billing_accounts
  for each row execute function xrmovi.staff_prevent_managed_owner();

-- The legacy assertion serves mixed modules and cannot infer an operation.
-- New restricted staff must use individually authorized routes.
create or replace function public.xrmovi_assert_company_access(cid uuid)
returns void language plpgsql stable security definer set search_path = ''
as $function$
declare caller uuid := auth.uid();
begin
  if caller is null or cid is null or not xrmovi.staff_credentials_ready(caller) then
    raise exception 'Conta não autorizada' using errcode = '42501';
  end if;
  if exists (select from xrmovi.platform_admins pa where pa.user_id = caller) then return; end if;
  if not exists (select from xrmovi.memberships m left join xrmovi.staff_members s
      on (s.company_id,s.user_id) = (m.company_id,m.user_id)
    where m.company_id = cid and m.user_id = caller and m.role in ('owner','manager','driver')
      and s.status is distinct from 'blocked') then
    raise exception 'Empresa não autorizada' using errcode = '42501';
  end if;
  if not xrmovi.company_is_paid(cid) then
    raise exception 'Assinatura ainda não paga ou acesso suspenso. Escolha um plano e conclua o pagamento em Minha assinatura.'
      using errcode = '42501';
  end if;
end;
$function$;
