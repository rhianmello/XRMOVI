create table if not exists xrmovi.staff_presence_sessions (
  company_id uuid not null,
  user_id uuid not null,
  session_id uuid not null,
  last_seen_at timestamptz not null,
  signed_out_at timestamptz,
  primary key(company_id,user_id,session_id),
  foreign key(company_id,user_id) references xrmovi.staff_members(company_id,user_id) on delete cascade
);
alter table xrmovi.staff_presence_sessions enable row level security;
revoke all on table xrmovi.staff_presence_sessions from public, anon, authenticated, service_role;

create or replace function public.xrmovi_staff_presence_ping(p_company uuid)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  current_session uuid;
  observed timestamptz := clock_timestamp();
begin
  select a.id into current_session from auth.sessions a where a.user_id = actor
    and a.id::text = auth.jwt()->>'session_id' and (a.not_after is null or a.not_after > observed);
  if current_session is null or not xrmovi.staff_credentials_ready(actor) or not exists (
    select from xrmovi.staff_members s join xrmovi.memberships m using(company_id,user_id)
    join xrmovi.account_companies ac on ac.company_id = s.company_id
    cross join lateral xrmovi.billing_account_commercial_access(ac.account_id) d
    where s.company_id = p_company and s.user_id = actor and m.role <> 'owner' and s.status = 'active'
      and xrmovi.tier_entitles(d.tier_code,'employee_presence')
  ) then
    raise exception 'Presença indisponível para este vínculo.' using errcode = '42501';
  end if;
  insert into xrmovi.staff_presence_sessions as p(company_id,user_id,session_id,last_seen_at)
    values(p_company,actor,current_session,observed)
  on conflict(company_id,user_id,session_id) do update set last_seen_at = excluded.last_seen_at
    where p.signed_out_at is null and p.last_seen_at < excluded.last_seen_at - interval '30 seconds';
  return true;
end;
$function$;

create or replace function public.xrmovi_staff_presence_logout(p_company uuid)
returns boolean language plpgsql security definer set search_path = ''
as $function$
begin
  update xrmovi.staff_presence_sessions p set signed_out_at = clock_timestamp()
  where p.company_id = p_company and p.user_id = auth.uid() and p.session_id::text = auth.jwt()->>'session_id'
    and p.signed_out_at is null;
  return found;
end;
$function$;

create or replace function public.xrmovi_staff_presence_list(p_company uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare result jsonb;
begin
  if not xrmovi.staff_actor_has_permission(p_company,auth.uid(),'employee_presence','view') then
    raise exception 'Você não tem acesso à presença desta equipe.' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('user_id', s.user_id,
    'online', s.status = 'active' and not coalesce(c.password_change_required,false) and observed.online,
    'last_seen_at',observed.last_seen_at) order by s.user_id),'[]'::jsonb) into result
  from xrmovi.staff_members s join xrmovi.memberships m using(company_id,user_id)
  left join xrmovi.staff_credentials c on c.user_id = s.user_id
  cross join lateral (
    select max(p.last_seen_at) last_seen_at, coalesce(bool_or(a.id is not null and p.signed_out_at is null
      and p.last_seen_at > now() - interval '5 minutes' and (c.ready_after is null or a.created_at > c.ready_after)),false) online
    from xrmovi.staff_presence_sessions p left join auth.sessions a on a.id = p.session_id and a.user_id = p.user_id
      and (a.not_after is null or a.not_after > now())
    where p.company_id = s.company_id and p.user_id = s.user_id
  ) observed
  where s.company_id = p_company and m.role <> 'owner';
  return result;
end;
$function$;

revoke all on function public.xrmovi_staff_presence_ping(uuid), public.xrmovi_staff_presence_logout(uuid),
  public.xrmovi_staff_presence_list(uuid) from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_staff_presence_ping(uuid), public.xrmovi_staff_presence_logout(uuid),
  public.xrmovi_staff_presence_list(uuid) to authenticated;
