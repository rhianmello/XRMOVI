begin;
do $test$
declare
  owner_id uuid := gen_random_uuid();
  employee_id uuid := gen_random_uuid();
  company uuid;
  vehicle uuid;
  attachment uuid;
  file_path text;
  prepared jsonb;
begin
  insert into auth.users(id,email,email_confirmed_at) values
    (owner_id,'delete-owner@example.invalid',now()),(employee_id,'delete-employee@example.invalid',now());
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  company := (public.xrmovi_freemium_register('Exclusão controlada')->>'company_id')::uuid;
  vehicle := public.xrmovi_add_vehicle(company,'TESTDEL','Operacional');
  file_path := company||'/vehicle/'||vehicle||'/'||gen_random_uuid()||'.pdf';
  insert into storage.objects(bucket_id,name,owner_id)
    values('xrmovi-record-attachments',file_path,owner_id::text);
  insert into xrmovi.record_attachments(
    company_id,entity_kind,record_id,vehicle_id,original_name,object_path,content_type,size_bytes,uploaded_by
  ) values (company,'vehicle',vehicle,vehicle,'documento.pdf',file_path,'application/pdf',400,owner_id)
  returning id into attachment;
  begin
    perform public.xrmovi_document_delete_prepare(company,'record',attachment);
    raise exception 'Free could authorize the removal of a private document';
  exception when insufficient_privilege then null; end;
  perform public.xrmovi_start_trial(company);
  perform set_config('request.jwt.claims','{"role":"service_role"}',true);
  begin
    perform public.xrmovi_document_delete_commit(company,'record',attachment,file_path,owner_id);
    raise exception 'The service removed metadata without a registered authorization';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claims','{"role":"authenticated"}',true);

  insert into xrmovi.memberships(company_id,user_id,role) values(company,employee_id,'collaborator');
  insert into xrmovi.staff_members(company_id,user_id,full_name) values(company,employee_id,'Funcionário teste');
  perform public.xrmovi_staff_set_access(company,employee_id,'collaborator',
    '[{"module":"attachments","operation":"delete"}]');
  perform set_config('request.jwt.claim.sub',employee_id::text,true);
  begin
    perform public.xrmovi_document_delete_prepare(company,'record',attachment);
    raise exception 'Attachment delete alone allowed removing files from another module';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  perform public.xrmovi_staff_set_access(company,employee_id,'collaborator',
    '[{"module":"attachments","operation":"delete"},{"module":"vehicles","operation":"view"}]');
  perform set_config('request.jwt.claim.sub',employee_id::text,true);
  prepared := public.xrmovi_document_delete_prepare(company,'record',attachment);
  if prepared->>'path' is distinct from file_path or prepared->>'already_deleted' is distinct from 'false' then
    raise exception 'The document authorization did not bind the target';
  end if;

  perform set_config('request.jwt.claims','{"role":"service_role"}',true);
  begin
    perform public.xrmovi_document_delete_commit(company,'record',attachment,file_path,employee_id);
    raise exception 'The service finalized while the file still existed';
  exception when check_violation then null; end;
  delete from storage.objects where bucket_id='xrmovi-record-attachments' and name=file_path;
  if not public.xrmovi_document_delete_commit(company,'record',attachment,file_path,employee_id)
    or not public.xrmovi_document_delete_commit(company,'record',attachment,file_path,employee_id) then
    raise exception 'Authorized deletion could not be finalized or safely retried';
  end if;
  perform set_config('request.jwt.claims','{"role":"authenticated"}',true);
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  prepared := public.xrmovi_document_delete_prepare(company,'record',attachment);
  if prepared->>'already_deleted' is distinct from 'true' or prepared->>'path' is not null
    or jsonb_array_length(public.xrmovi_document_deletion_history(company,'vehicle',vehicle)) <> 1
    or exists (select from xrmovi.record_attachments a where a.id=attachment) then
    raise exception 'The retained history or removed record did not match the deletion';
  end if;
end
$test$;
rollback;
