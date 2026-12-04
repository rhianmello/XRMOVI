begin;

do $test$
declare
  holder uuid := gen_random_uuid();
  ceo uuid := gen_random_uuid();
  signup jsonb;
  aid uuid;
  cid uuid;
  original_billing jsonb;
  explanation text := 'Justificativa sintética de homologação.';
begin
  insert into auth.users(id,email,email_confirmed_at) values
    (holder,'ceo-test-owner@example.invalid',now()),(ceo,'ceo-test-admin@example.invalid',now());
  insert into xrmovi.platform_admins(user_id) values (ceo);
  perform set_config('request.jwt.claim.sub',holder::text,true);
  signup := public.xrmovi_freemium_register('Auditoria comercial sintética');
  aid := (signup->>'account_id')::uuid;
  cid := (signup->>'company_id')::uuid;
  select to_jsonb(a) into strict original_billing from xrmovi.billing_accounts a where a.id=aid;

  begin
    perform public.xrmovi_admin_commercial_label_set(aid,'external',explanation);
    raise exception 'Owner was allowed to classify their own account';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.xrmovi_admin_manual_access(aid,7,explanation,false);
    raise exception 'Owner was allowed to grant themselves access';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.xrmovi_admin_client_access(aid,true,explanation);
    raise exception 'Owner was allowed to alter the platform access decision';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub',ceo::text,true);
  begin
    perform public.xrmovi_admin_commercial_label_set(aid,'external','');
    raise exception 'Classification without justification was accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.xrmovi_admin_manual_access(aid,7,'',false);
    raise exception 'Manual access without justification was accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.xrmovi_admin_client_access(aid,true,'');
    raise exception 'Administrative blocking without justification was accepted';
  exception when raise_exception then
    if sqlerrm not like 'Informe o motivo%' then raise; end if;
  end;

  perform public.xrmovi_admin_commercial_label_set(aid,'external',explanation);
  perform public.xrmovi_admin_manual_access(aid,7,explanation,false);
  perform public.xrmovi_admin_manual_access(aid,7,explanation,true);
  perform public.xrmovi_admin_client_access(aid,true,explanation);
  perform public.xrmovi_admin_client_access(aid,false,explanation);

  if (select count(*) from xrmovi.admin_audit d where d.company_id=cid and d.actor_id=ceo
    and d.details->>'reason'=explanation and d.action in ('blocked','released','manual_access_granted','manual_access_revoked')) <> 4
    or not exists(select from xrmovi.account_commercial_label_audit d
      where d.account_id=aid and d.actor_id=ceo and d.reason=explanation
      and d.previous_classification='unclassified' and d.classification='external')
    or (select to_jsonb(a) from xrmovi.billing_accounts a where a.id=aid) is distinct from original_billing then
    raise exception 'CEO intervention lacked an audit trail or changed the billing record';
  end if;
end;
$test$;

rollback;
