begin;

do $test$
declare
  holder uuid := gen_random_uuid();
  ceo uuid := gen_random_uuid();
  staff uuid := gen_random_uuid();
  legacy_manager uuid := gen_random_uuid();
  customer_with_invite uuid := gen_random_uuid();
  company uuid;
  signups jsonb;
begin
  insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data,raw_app_meta_data) values
    (holder,'registered-owner@example.invalid',now(),null,null),
    (ceo,'registrations-ceo@example.invalid',now(),null,null),
    (staff,'managed-member@example.invalid',now(),'{"signup_product":"xrmovi"}','{"xrmovi_staff_managed_company_id":"synthetic"}'),
    (legacy_manager,'legacy-manager@example.invalid',now(),null,null),
    (customer_with_invite,'standalone@example.invalid',now(),'{"signup_product":"xrmovi"}',null);
  insert into xrmovi.platform_admins(user_id) values (ceo);
  perform set_config('request.jwt.claim.sub',holder::text,true);
  company := (public.xrmovi_freemium_register('Empresa sintética do cadastro')->>'company_id')::uuid;
  perform public.xrmovi_start_trial(company);
  insert into xrmovi.memberships(company_id,user_id,role) values
    (company,staff,'collaborator'),(company,legacy_manager,'manager'),(company,customer_with_invite,'collaborator');

  begin
    perform public.xrmovi_admin_auth_signups();
    raise exception 'A regular fleet owner could list platform signups';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub',ceo::text,true);
  signups:=public.xrmovi_admin_auth_signups();
  if jsonb_array_length(signups)<>2
    or not exists(select from jsonb_array_elements(signups) s where s->>'id'=holder::text
      and s->>'has_company'='true' and s->>'has_billing_account'='true')
    or not exists(select from jsonb_array_elements(signups) s where s->>'id'=customer_with_invite::text
      and s->>'has_company'='false' and s->>'origin'='xrmovi_signup')
    or has_function_privilege('anon','public.xrmovi_admin_auth_signups()','execute') then
    raise exception 'The signup list mixed staff and independent accounts';
  end if;
end;
$test$;

rollback;
