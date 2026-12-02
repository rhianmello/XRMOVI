create or replace function public.xrmovi_staff_list(cid uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare result jsonb;
begin
  if not xrmovi.staff_actor_has_permission(cid,auth.uid(),'employees','view') then
    raise exception 'Você não tem permissão para consultar esta equipe.' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id',s.user_id,'company_id',s.company_id,'full_name',s.full_name,'email',u.email,
    'job_title',s.job_title,'role',xrmovi.staff_access_role(m.role),'status',s.status,'created_at',s.created_at,
    'password_change_required',coalesce(c.password_change_required,false),
    'temporary_expired',coalesce(c.password_change_required and c.temporary_expires_at<=now(),false),
    'can_reissue',xrmovi.staff_is_exclusively_managed(cid,s.user_id),
    'permissions',xrmovi.staff_granted_permissions(cid,s.user_id)
  ) order by s.full_name,s.user_id),'[]'::jsonb) into result
  from xrmovi.staff_members s
  join xrmovi.memberships m using(company_id,user_id)
  join auth.users u on u.id=s.user_id
  left join xrmovi.staff_credentials c on c.user_id=s.user_id
  where s.company_id=cid and m.role<>'owner';
  return result;
end;
$function$;

create or replace function public.xrmovi_staff_update(
  cid uuid,p_user uuid,p_name text,p_job_title text,p_role text,p_permissions jsonb
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
begin
  perform public.xrmovi_staff_update_profile(cid,p_user,p_name,p_job_title);
  perform public.xrmovi_staff_set_access(cid,p_user,p_role,p_permissions);
  return true;
end;
$function$;

revoke all on function public.xrmovi_staff_list(uuid),public.xrmovi_staff_update(uuid,uuid,text,text,text,jsonb)
  from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_staff_list(uuid),public.xrmovi_staff_update(uuid,uuid,text,text,text,jsonb)
  to authenticated;
