insert into xrmovi.staff_permission_catalog(module,operation,feature_code)
values ('company_settings','view','companies'),('company_settings','edit','companies')
on conflict (module,operation) do nothing;

insert into xrmovi.staff_permissions(company_id,user_id,module,operation)
select m.company_id,m.user_id,defaults.module,defaults.operation
from xrmovi.memberships m join xrmovi.staff_members s using(company_id,user_id)
cross join (values ('company_settings','view'),('company_settings','edit'),('employees','view')) defaults(module,operation)
where m.role='manager' on conflict do nothing;

create or replace function public.xrmovi_company_name_save(cid uuid,p_name text)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  clean_name text := regexp_replace(coalesce(p_name,''),'^[[:space:]]+|[[:space:]]+$','','g');
  saved jsonb;
begin
  perform xrmovi.assert_manual_operation(cid,'company_settings','edit');
  perform xrmovi.assert_manual_vehicle_writable(cid,null);
  if char_length(clean_name) not between 2 and 160 then
    raise exception 'Informe um nome com 2 a 160 caracteres.' using errcode='22023';
  end if;
  update xrmovi.companies c set name=clean_name where c.id=cid
  returning jsonb_build_object('id',c.id,'name',c.name) into saved;
  return saved;
end;
$function$;

-- The previous RPC linked a confirmed email without the account holder's consent.
-- Always use the staff enrollment operation, which distinguishes new and existing identities.
create or replace function public.xrmovi_account_add_member(cid uuid,member_email text,member_role text default 'manager')
returns jsonb language plpgsql security definer set search_path = ''
as $function$
begin
  raise exception 'Para cadastrar um funcionário, abra Usuários e Permissões.' using errcode='42501';
end;
$function$;

create or replace function public.xrmovi_team_list(cid uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  perform xrmovi.staff_manager_role(cid,auth.uid(),'view');
  return (
    select coalesce(jsonb_agg(jsonb_build_object('role',xrmovi.staff_access_role(m.role),'email',u.email,
      'joined_at',m.created_at) order by case when m.role='owner' then 0 else 1 end,m.created_at),'[]'::jsonb)
    from xrmovi.memberships m join auth.users u on u.id=m.user_id where m.company_id=cid
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_account_overview(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare aid uuid; o jsonb; effective jsonb;
begin
 effective := public.xrmovi_access_status(cid);
 if effective->>'can_manage_billing' is distinct from 'true' then
  raise exception 'Somente o titular da assinatura pode gerenciar o plano.' using errcode='42501';
 end if;
 select a.id into aid from xrmovi.billing_accounts a
 join xrmovi.account_companies ac on ac.account_id=a.id
 where ac.company_id=cid and a.owner_id=auth.uid();
 if aid is null then raise exception 'Somente o titular da assinatura pode gerenciar o plano.' using errcode='42501'; end if;
 select jsonb_build_object(
 'account_id',a.id,'plan_code',a.plan_code,'plan',p.title,'status',a.status,'provider',a.provider,'owner',true,'trial_end',a.trial_end,
 'paid_through',a.paid_through,'price_brl',p.monthly_brl,'company_limit',p.company_limit,
 'contract_limit',p.contract_limit,'vehicle_limit',p.vehicle_limit,'seat_limit',p.seat_limit,
 'companies_used',(select count(*) from xrmovi.account_companies ac where ac.account_id=a.id),
 'vehicles_used',(select count(*) from xrmovi.vehicles v join xrmovi.account_companies ac on ac.company_id=v.company_id where ac.account_id=a.id),
 'contracts_used',(select count(*) from xrmovi.contracts c join xrmovi.account_companies ac on ac.company_id=c.company_id where ac.account_id=a.id),
 'seats_used',(select count(distinct m.user_id) from xrmovi.memberships m join xrmovi.account_companies ac on ac.company_id=m.company_id where ac.account_id=a.id),
 'companies', (select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,
     'vehicles',(select count(*) from xrmovi.vehicles v where v.company_id=c.id),
     'contracts',(select count(*) from xrmovi.contracts k where k.company_id=c.id),
     'users',(select count(*) from xrmovi.memberships m where m.company_id=c.id)
   ) order by c.name),'[]'::jsonb)
   from xrmovi.account_companies ac join xrmovi.companies c on c.id=ac.company_id where ac.account_id=a.id)
 ) into o from xrmovi.billing_accounts a join xrmovi.plans p on p.code=a.plan_code where a.id=aid;
 return o || jsonb_build_object('effective_access',effective);
end $function$;

create or replace function public.xrmovi_my_companies()
returns jsonb language sql stable security definer set search_path = ''
as $function$
  select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'role',m.role,
    'plan',case when m.role = 'owner' then s.plan_code end,
    'status',case when m.role = 'owner' then s.status else commercial.access_state end,
    'trial_end',case when m.role = 'owner' then s.trial_end end,
    'vehicle_limit',case when m.role = 'owner' then p.vehicle_limit end,
    'seat_limit',case when m.role = 'owner' then p.seat_limit end,
    'logo_path',case when xrmovi.staff_actor_has_permission(c.id,m.user_id,'company_branding','view') then c.logo_path end,
    'logo_url',case when xrmovi.staff_actor_has_permission(c.id,m.user_id,'company_branding','view') then c.logo_url end) order by c.name,c.id),'[]'::jsonb)
  from xrmovi.memberships m join xrmovi.companies c on c.id = m.company_id
  join xrmovi.subscriptions s on s.company_id = c.id
  join xrmovi.plans p on p.code = s.plan_code
  join xrmovi.account_companies ac on ac.company_id = c.id
  cross join lateral xrmovi.billing_account_commercial_access(ac.account_id) commercial
  left join xrmovi.staff_members staff on (staff.company_id,staff.user_id) = (m.company_id,m.user_id)
  where m.user_id = auth.uid() and xrmovi.staff_credentials_ready(m.user_id)
    and (m.role = 'owner' or (staff.status = 'active' and xrmovi.tier_entitles(commercial.tier_code,'employees')));
$function$;

revoke all on function public.xrmovi_company_name_save(uuid,text),public.xrmovi_account_add_member(uuid,text,text),
  public.xrmovi_team_list(uuid),public.xrmovi_account_overview(uuid),public.xrmovi_my_companies()
  from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_company_name_save(uuid,text),public.xrmovi_account_add_member(uuid,text,text),
  public.xrmovi_team_list(uuid),public.xrmovi_account_overview(uuid),public.xrmovi_my_companies() to authenticated;
