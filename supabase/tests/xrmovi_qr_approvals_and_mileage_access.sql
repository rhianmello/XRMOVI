begin;
do $test$
declare
  owner_id uuid := gen_random_uuid();
  reviewer_id uuid := gen_random_uuid();
  company uuid;
  account uuid;
  vehicle uuid;
  initial_token uuid;
  token uuid;
  proof text;
  service_proof text;
  report_id uuid;
  service_id uuid;
  payload jsonb;
begin
  insert into auth.users(id,email,email_confirmed_at) values
    (owner_id,'qr-owner@example.invalid',now()),(reviewer_id,'qr-reviewer@example.invalid',now());
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  payload := public.xrmovi_freemium_register('Frota QR');
  company := (payload->>'company_id')::uuid;
  account := (payload->>'account_id')::uuid;
  vehicle := public.xrmovi_add_vehicle(company,'TESTQR1','Operacional');
  perform public.xrmovi_mileage_submit_admin(company,vehicle,100,'Registro Free');
  select r.qr_token into initial_token from xrmovi.vehicle_mileage_rules r where r.vehicle_id=vehicle;
  payload := public.xrmovi_mileage_dashboard(company);
  if initial_token is null or payload->'vehicles'->0->>'meter' is distinct from '100.0'
    or payload->'vehicles'->0->>'qr_token' is not null or payload->>'weekday' is not null
    or public.xrmovi_qr_vehicle_info(initial_token) is not null then
    raise exception 'An existing Free vehicle lost manual mileage or exposed Premium controls';
  end if;
  begin
    perform public.xrmovi_mileage_qr_rotate(company,vehicle);
    raise exception 'Free can rotate a QR token';
  exception when insufficient_privilege then null; end;

  perform public.xrmovi_start_trial(company);
  token := public.xrmovi_mileage_qr_rotate(company,vehicle);
  if token is null or token=initial_token or public.xrmovi_qr_vehicle_info(initial_token) is not null
    or public.xrmovi_qr_vehicle_info(token)->>'id' is distinct from vehicle::text then
    raise exception 'QR creation did not revoke the old token or bind the new one';
  end if;
  proof := 'qr/'||vehicle||'/'||gen_random_uuid()||'.png';
  service_proof := 'qr-services/'||vehicle||'/'||gen_random_uuid()||'.png';
  insert into storage.objects(bucket_id,name,owner_id,metadata) values
    ('xrmovi-odometer-proof',proof,'','{"size":500}'),
    ('xrmovi-odometer-proof',service_proof,'','{"size":500}');
  execute 'set local role service_role';
  payload := public.xrmovi_qr_submit(token,120,'Motorista de teste',proof);
  service_id := public.xrmovi_qr_service_submit(token,'fuel','Motorista de teste',current_date,
    120,12,70,'Posto teste',null,null,service_proof);
  execute 'reset role';
  if payload->>'status' is distinct from 'pending' or service_id is null then
    raise exception 'Authorized QR submissions did not reach the approval queue';
  end if;
  report_id := (public.xrmovi_mileage_dashboard(company)->'pending'->0->>'id')::uuid;
  if report_id is null or jsonb_array_length(public.xrmovi_driver_service_pending(company)) <> 1 then
    raise exception 'The Premium owner could not see pending submissions';
  end if;
  insert into xrmovi.memberships(company_id,user_id,role) values(company,reviewer_id,'collaborator');
  insert into xrmovi.staff_members(company_id,user_id,full_name) values(company,reviewer_id,'Aprovador de teste');
  perform public.xrmovi_staff_set_access(company,reviewer_id,'collaborator',
    '[{"module":"mileage","operation":"view"},{"module":"approvals","operation":"view"},
      {"module":"approvals","operation":"approve"}]');
  perform set_config('request.jwt.claim.sub',reviewer_id::text,true);
  payload := public.xrmovi_mileage_dashboard(company);
  if payload->'vehicles'->0->>'qr_token' is not null or payload->'pending'->0->>'photo' is not null
    or public.xrmovi_driver_service_pending(company)->0->>'photo_path' is not null then
    raise exception 'Approval access exposed QR tokens or attachments outside the grant';
  end if;
  begin
    perform public.xrmovi_mileage_bulk_review(company,array[report_id],'accept','Validação local');
    raise exception 'Individual approval granted batch approval';
  exception when insufficient_privilege then null; end;
  perform public.xrmovi_mileage_review(company,report_id,'accept',null,'Validação local');
  perform public.xrmovi_driver_service_review(company,service_id,'reject','Registro de homologação');
  if has_function_privilege('anon','public.xrmovi_qr_vehicle_info(uuid)','EXECUTE')
    or has_function_privilege('authenticated','public.xrmovi_qr_submit(uuid,numeric,text,text)','EXECUTE') then
    raise exception 'A QR RPC bypassed the server service role';
  end if;
  update xrmovi.billing_accounts set trial_end=now()-interval '1 day' where id=account;
  if public.xrmovi_qr_vehicle_info(token) is not null then
    raise exception 'A valid QR token remained usable after downgrade';
  end if;
  begin
    perform public.xrmovi_qr_submit(token,120,'Motorista de teste',proof);
    raise exception 'A new QR submission reached a downgraded company';
  exception when insufficient_privilege then null; end;
end
$test$;
rollback;
