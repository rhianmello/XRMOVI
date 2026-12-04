create or replace function public.xrmovi_admin_auth_signups()
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  if not exists(select from xrmovi.platform_admins where user_id=auth.uid()) then
    raise exception 'Acesso negado' using errcode='42501';
  end if;

  return (
    select coalesce(jsonb_agg(jsonb_build_object(
      'id',u.id,'email',u.email,'created_at',u.created_at,
      'email_confirmed',u.email_confirmed_at is not null,'has_signed_in',u.last_sign_in_at is not null,
      'has_billing_account',registration.has_billing_account,'has_company',registration.owns_company,
      'has_plan_request',exists(select from xrmovi.plan_requests p where p.requested_by=u.id),
      'origin',case when registration.independent_signup then 'xrmovi_signup' else 'xrmovi_billing' end
    ) order by u.created_at desc,u.id),'[]'::jsonb)
    from auth.users u
    cross join lateral (
      select exists(select from xrmovi.billing_accounts a where a.owner_id=u.id) as has_billing_account,
        exists(select from xrmovi.memberships m where m.user_id=u.id and m.role='owner') as owns_company,
        u.raw_user_meta_data->>'signup_product'='xrmovi' as independent_signup
    ) registration
    where u.email is not null and (
      registration.has_billing_account or registration.owns_company or (
        registration.independent_signup
        and not (coalesce(u.raw_app_meta_data,'{}'::jsonb) ? 'xrmovi_staff_managed_company_id')
      )
    )
  );
end;
$function$;

revoke all on function public.xrmovi_admin_auth_signups() from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_admin_auth_signups() to authenticated,service_role;
