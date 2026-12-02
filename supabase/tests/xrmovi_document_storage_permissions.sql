begin;
do $test$
declare
  owner_id uuid := gen_random_uuid();
  staff_id uuid := gen_random_uuid();
  company uuid;
  vehicle uuid;
  file_path text;
  legacy_path text;
  attachment uuid;
begin
  insert into auth.users(id,email,email_confirmed_at) values
    (owner_id,'documents-owner@example.invalid',now()),(staff_id,'documents-staff@example.invalid',now());
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  company := (public.xrmovi_freemium_register('Documentos Free')->>'company_id')::uuid;
  vehicle := public.xrmovi_add_vehicle(company,'TESTD01','Operacional');
  file_path := company||'/vehicle/'||vehicle||'/'||gen_random_uuid()||'.pdf';
  legacy_path := company||'/'||vehicle||'/'||gen_random_uuid()||'.pdf';
  insert into storage.objects(bucket_id,name,owner_id) values
    ('xrmovi-record-attachments',file_path,owner_id::text),
    ('xrmovi-vehicle-docs',legacy_path,owner_id::text);
  execute 'set local role authenticated';
  if exists(select from storage.objects o where o.name in (file_path,legacy_path)) then
    raise exception 'Free read private objects using Storage RLS';
  end if;
  begin
    perform public.xrmovi_attachment_register(company,'vehicle',vehicle,file_path,'anexo.pdf','application/pdf',400);
    raise exception 'Free could register a Premium file';
  exception when insufficient_privilege then null; end;
  execute 'reset role';

  perform public.xrmovi_start_trial(company);
  execute 'set local role authenticated';
  if (select count(*) from storage.objects o where o.name in (file_path,legacy_path)) <> 2 then
    raise exception 'Pro could not read existing files under Storage RLS';
  end if;
  attachment := public.xrmovi_attachment_register(company,'vehicle',vehicle,file_path,'anexo.pdf','application/pdf',400);
  perform public.xrmovi_register_vehicle_document(company,vehicle,legacy_path,'legado.pdf','application/pdf',400);
  if attachment is null or jsonb_array_length(public.xrmovi_company_document_catalog(company)) <> 1
    or jsonb_array_length(public.xrmovi_my_vehicle_documents(company,vehicle)) <> 1 then
    raise exception 'The existing document flows stopped working for Pro';
  end if;
  execute 'reset role';

  insert into xrmovi.memberships(company_id,user_id,role) values(company,staff_id,'collaborator');
  insert into xrmovi.staff_members(company_id,user_id,full_name) values(company,staff_id,'Observador de documentos');
  perform public.xrmovi_staff_set_access(company,staff_id,'collaborator',
    '[{"module":"documents","operation":"view"},{"module":"attachments","operation":"view"}]');
  perform set_config('request.jwt.claim.sub',staff_id::text,true);
  execute 'set local role authenticated';
  if exists(select from storage.objects o where o.name in (file_path,legacy_path))
    or jsonb_array_length(public.xrmovi_company_document_catalog(company)) <> 0 then
    raise exception 'Document access exposed a source module outside the grant';
  end if;
  execute 'reset role';
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  perform public.xrmovi_staff_set_access(company,staff_id,'collaborator',
    '[{"module":"documents","operation":"view"},{"module":"attachments","operation":"view"},
      {"module":"vehicles","operation":"view"}]');
  perform set_config('request.jwt.claim.sub',staff_id::text,true);
  execute 'set local role authenticated';
  if not exists(select from storage.objects o where o.name=file_path)
    or not public.xrmovi_can_access_doc_path(legacy_path,false)
    or public.xrmovi_can_access_doc_path(legacy_path,true)
    or public.xrmovi_attachment_access(gen_random_uuid()||'/vehicle/'||vehicle||'/'||gen_random_uuid()||'.pdf',false) then
    raise exception 'Attachment rights were not constrained by company and operation';
  end if;
  begin
    insert into storage.objects(bucket_id,name,owner_id)
    values('xrmovi-record-attachments',company||'/vehicle/'||vehicle||'/'||gen_random_uuid()||'.pdf',staff_id::text);
    raise exception 'A read-only attachment permission also allowed object upload';
  exception when insufficient_privilege then null; end;
  execute 'reset role';
end
$test$;
rollback;
