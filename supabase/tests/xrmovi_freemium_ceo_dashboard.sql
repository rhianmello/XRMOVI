begin;

do $test$
declare
  manager uuid := gen_random_uuid();
  owner_id uuid := gen_random_uuid();
  admin_id uuid := gen_random_uuid();
  patient_owner uuid := gen_random_uuid();
  company_id uuid;
  pro_company uuid;
  billing_id uuid;
  trial_account uuid;
  pending_pix uuid;
  checkout_id uuid;
  legacy_plan text;
  result jsonb;
begin
  if has_function_privilege('anon','public.xrmovi_admin_freemium_overview(integer,text,text,text,uuid,integer)','execute')
    or has_table_privilege('authenticated','xrmovi.product_activity_daily','select,insert,update,delete') then
    raise exception 'Freemium reporting has unexpected grants';
  end if;
  insert into auth.users (id,email,email_confirmed_at,raw_user_meta_data,raw_app_meta_data) values
    (owner_id,'free-owner@example.invalid',now(),null,null),
    (patient_owner,'trial-owner@example.invalid',now(),null,null),
    (manager,'managed-staff@example.invalid',now(),'{"signup_product":"xrmovi"}','{"xrmovi_staff_managed_company_id":"synthetic"}'),
    (admin_id,'ceo@example.invalid',now(),'{"signup_product":"xrmovi"}',null);
  insert into xrmovi.platform_admins(user_id) values (admin_id);

  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  result := public.xrmovi_freemium_register('Empresa Free sintética');
  company_id := (result->>'company_id')::uuid;
  billing_id := (result->>'account_id')::uuid;
  if (public.xrmovi_freemium_register('Reenvio')->>'company_id')::uuid <> company_id
    or (select count(*) from xrmovi.free_account_acquisition a where a.account_id=billing_id) <> 1 then
    raise exception 'Registration retries must preserve one Free acquisition';
  end if;
  insert into xrmovi.account_commercial_labels (account_id,classification,reason,classified_by)
    values (billing_id,'external','Classificação da fixture',admin_id);
  if not public.xrmovi_record_product_activity(company_id)
    or public.xrmovi_record_product_activity(company_id)
    or not public.xrmovi_record_product_activity(company_id,'financial')
    or public.xrmovi_record_product_activity(company_id,'financial')
    or public.xrmovi_record_product_activity(company_id,'private-data') then
    raise exception 'Product activity must be scoped, deduplicated and allowlisted';
  end if;
  begin
    perform public.xrmovi_admin_freemium_overview();
    raise exception 'An owner accessed the CEO summary';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub',patient_owner::text,true);
  result := public.xrmovi_freemium_register('Empresa trial sintética');
  pro_company := (result->>'company_id')::uuid;
  trial_account := (result->>'account_id')::uuid;
  perform public.xrmovi_start_trial(pro_company);
  insert into xrmovi.memberships (company_id,user_id,role) values (pro_company,manager,'administrator');
  insert into xrmovi.staff_members (company_id,user_id,full_name) values (pro_company,manager,'Funcionário sintético');
  if public.xrmovi_record_product_activity(company_id) or public.xrmovi_record_product_activity(pro_company,'financial') then
    raise exception 'Activity crosses a company boundary or tracks Pro as Free demand';
  end if;
  perform set_config('request.jwt.claim.sub',manager::text,true);
  begin
    perform public.xrmovi_admin_freemium_overview();
    raise exception 'An employee accessed the CEO summary';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  if public.xrmovi_record_product_activity(company_id) then raise exception 'Platform admin counted'; end if;
  result := public.xrmovi_admin_freemium_overview();
  if result->>'registered_people' <> '2' or result->>'accounts' <> '2' or result->>'free' <> '1'
    or result->>'trials' <> '1' or result->>'active_daily' <> '1' or result->>'linked_employees' <> '1'
    or result->>'customers' <> '0' or result #>> '{demand,0,feature}' <> 'financial'
    or result #>> '{demand,0,companies}' <> '1' then
    raise exception 'Unexpected executive summary: %',result;
  end if;
  if result->'funnel' is distinct from '{"free_created":2,"no_checkout":2,"checkout_started":0,"awaiting_payment":0,"closed_without_payment":0,"confirmed_payment":0}'::jsonb then
    raise exception 'The funnel must include both Free acquisitions before checkout';
  end if;
  result := public.xrmovi_admin_freemium_overview(7,'free','free','external',company_id,1);
  if result->>'accounts' <> '1' or result->>'active_companies' <> '1' or result->>'linked_employees' <> '0'
    or result #>> '{funnel,free_created}' is distinct from '1' then
    raise exception 'Filters returned the wrong commercial scope: %',result;
  end if;

  select a.plan_code into legacy_plan from xrmovi.billing_accounts a where a.id=billing_id;
  insert into xrmovi.billing_checkout_intents (account_id,plan_code,requested_by,amount_brl)
    values (billing_id,legacy_plan,owner_id,29.90) returning id into checkout_id;
  insert into xrmovi.billing_ledger(account_id,checkout_id,provider,event_id,provider_payment_id,amount_brl)
    values (billing_id,checkout_id,'mercadopago','fixture-event','fixture-charge',29.90);
  insert into xrmovi.pix_payment_intents(account_id,company_id,plan_code,amount_brl,status,provider_payment_id,paid_at)
    values (billing_id,company_id,legacy_plan,29.90,'paid','fixture-charge',now());
  insert into xrmovi.pix_payment_intents(account_id,company_id,plan_code,amount_brl,status)
    values (trial_account,pro_company,legacy_plan,29.90,'pending') returning id into pending_pix;
  insert into xrmovi.billing_checkout_intents(account_id,plan_code,requested_by,amount_brl,status)
    values (trial_account,legacy_plan,patient_owner,29.90,'failed');
  result := public.xrmovi_admin_freemium_overview();
  if (result->>'average_revenue')::numeric is distinct from 29.90
    or (result->>'conversion_rate')::numeric is distinct from 100.00
    or result->'funnel' is distinct from '{"free_created":2,"no_checkout":0,"checkout_started":2,"awaiting_payment":1,"closed_without_payment":0,"confirmed_payment":1}'::jsonb then
    raise exception 'Confirmed commercial events are not deduplicated: %',result;
  end if;
  update xrmovi.pix_payment_intents set status='expired' where id=pending_pix;
  result := public.xrmovi_admin_freemium_overview();
  if result->'funnel' is distinct from '{"free_created":2,"no_checkout":0,"checkout_started":2,"awaiting_payment":0,"closed_without_payment":1,"confirmed_payment":1}'::jsonb then
    raise exception 'An expired checkout was not distinguished from a pending attempt';
  end if;
end;
$test$;

rollback;
