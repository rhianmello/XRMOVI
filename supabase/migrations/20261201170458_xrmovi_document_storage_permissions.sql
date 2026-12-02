insert into xrmovi.staff_permissions(company_id,user_id,module,operation)
select m.company_id,m.user_id,defaults.module,defaults.operation
from xrmovi.memberships m join xrmovi.staff_members s using(company_id,user_id)
cross join (values ('attachments','view'),('documents','view'),('attachments','create'),
 ('documents','create'),('company_branding','view'),('company_branding','edit')) defaults(module,operation)
where m.role in ('manager','driver') and (defaults.operation='view' or m.role='manager')
on conflict do nothing;

create or replace function xrmovi.linked_file_allowed(
  cid uuid, kind text, rid uuid, p_operation text
)
returns boolean language plpgsql stable security invoker set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  scope text;
begin
  scope := case kind when 'driver' then 'drivers' when 'vehicle' then 'vehicles'
    when 'fuel' then 'fuel' when 'maintenance' then 'maintenance'
    when 'expense' then 'expenses' when 'fine' then 'fines' end;
  if scope is null
    or not xrmovi.staff_actor_has_permission(cid,actor,'attachments',p_operation)
    or not xrmovi.staff_actor_has_permission(cid,actor,scope,'view') then return false; end if;
  if kind='driver' and exists (
    select from xrmovi.memberships m where m.company_id=cid and m.user_id=actor and m.role='driver'
  ) then return false; end if;
  return case kind
    when 'driver' then exists(select from xrmovi.drivers d where d.company_id=cid and d.id=rid)
    when 'vehicle' then exists(select from xrmovi.vehicles v where v.company_id=cid and v.id=rid)
    when 'maintenance' then exists(select from xrmovi.maintenance_tasks m where m.company_id=cid and m.id=rid)
    when 'fuel' then exists(select from xrmovi.fuel_entries f where f.company_id=cid and f.id=rid)
    when 'expense' then exists(select from xrmovi.vehicle_expenses e where e.company_id=cid and e.id=rid)
    when 'fine' then exists(select from xrmovi.traffic_fines f where f.company_id=cid and f.id=rid)
    else false end;
end;
$function$;

create or replace function xrmovi.linked_file_path_allowed(p_path text, kind text, p_write boolean)
returns boolean language plpgsql stable security invoker set search_path = ''
as $function$
declare
  parts text[] := string_to_array(p_path,'/');
  cid uuid;
  rid uuid;
  operation text := case when p_write then 'create' else 'view' end;
begin
  if cardinality(parts) is distinct from (case when kind is null then 4 else 3 end)
    or parts[1] !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    or parts[cardinality(parts)-1] !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    or parts[cardinality(parts)] !~ '^[0-9a-f-]{36}[.](pdf|jpg|png|webp)$' then return false; end if;
  cid := parts[1]::uuid;
  rid := parts[cardinality(parts)-1]::uuid;
  if kind='vehicle' and not xrmovi.staff_actor_has_permission(cid,auth.uid(),'documents',operation) then
    return false;
  end if;
  return xrmovi.linked_file_allowed(cid,coalesce(kind,parts[2]),rid,operation);
exception when invalid_text_representation then return false;
end;
$function$;

create or replace function public.xrmovi_attachment_access(p_path text, p_write boolean)
returns boolean language sql stable security definer set search_path = ''
as $function$
  select xrmovi.linked_file_path_allowed(p_path,null,p_write);
$function$;

create or replace function public.xrmovi_can_access_doc_path(path text, write_access boolean)
returns boolean language sql stable security definer set search_path = ''
as $function$
  select xrmovi.linked_file_path_allowed(path,'vehicle',write_access);
$function$;

create or replace function public.xrmovi_fuel_file_access(object_name text, need_write boolean)
returns boolean language sql stable security definer set search_path = ''
as $function$
  select xrmovi.linked_file_path_allowed(object_name,'fuel',need_write);
$function$;

create or replace function public.xrmovi_maintenance_file_access(object_name text, need_write boolean)
returns boolean language sql stable security definer set search_path = ''
as $function$
  select xrmovi.linked_file_path_allowed(object_name,'maintenance',need_write);
$function$;

create or replace function public.xrmovi_can_access_odometer_photo(p_path text)
returns boolean language sql stable security definer set search_path = ''
as $function$
  select exists (
    select from (
      select company_id from xrmovi.odometer_reports where photo_path=p_path
      union all
      select company_id from xrmovi.driver_service_submissions where photo_path=p_path
    ) proof where xrmovi.staff_actor_has_permission(proof.company_id,auth.uid(),'attachments','view')
    and (xrmovi.staff_actor_has_permission(proof.company_id,auth.uid(),'mileage','view')
      or xrmovi.staff_actor_has_permission(proof.company_id,auth.uid(),'approvals','view'))
    and not exists (select from xrmovi.memberships m
      where m.company_id=proof.company_id and m.user_id=auth.uid() and m.role='driver')
  );
$function$;

create or replace function public.xrmovi_logo_access(object_name text, need_write boolean)
returns boolean language plpgsql stable security definer set search_path = ''
as $function$
begin
  if object_name !~ '^[0-9a-f-]{36}/[0-9a-f-]{36}[.](png|jpg|webp)$' then return false; end if;
  return xrmovi.staff_actor_has_permission(split_part(object_name,'/',1)::uuid,auth.uid(),
    'company_branding',case when need_write then 'edit' else 'view' end);
exception when invalid_text_representation then return false;
end;
$function$;

revoke all on function xrmovi.linked_file_allowed(uuid,text,uuid,text),xrmovi.linked_file_path_allowed(text,text,boolean)
  from public,anon,authenticated,service_role;
revoke all on function public.xrmovi_attachment_access(text,boolean),public.xrmovi_can_access_doc_path(text,boolean),
  public.xrmovi_fuel_file_access(text,boolean),public.xrmovi_maintenance_file_access(text,boolean),
  public.xrmovi_can_access_odometer_photo(text),public.xrmovi_logo_access(text,boolean)
  from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_attachment_access(text,boolean),public.xrmovi_can_access_doc_path(text,boolean),
  public.xrmovi_fuel_file_access(text,boolean),public.xrmovi_maintenance_file_access(text,boolean),
  public.xrmovi_can_access_odometer_photo(text),public.xrmovi_logo_access(text,boolean) to authenticated;

CREATE OR REPLACE FUNCTION public.xrmovi_attachment_list(cid uuid, kind text, rid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ begin
  if not xrmovi.linked_file_allowed(cid,kind,rid,'view') then
    raise exception 'Acesso ao anexo não autorizado.' using errcode='42501';
  end if;
  return (
select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'name',a.original_name,'path',a.object_path,'created_at',a.created_at,'entity_kind',a.entity_kind) order by a.created_at desc),'[]'::jsonb)
from xrmovi.record_attachments a
where a.company_id=cid and a.entity_kind=kind and a.record_id=rid
); end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_attachment_register(cid uuid, kind text, rid uuid, p_path text, p_name text, p_type text, p_size bigint)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare output_id uuid; vid uuid;
begin
 perform xrmovi.assert_manual_operation(cid,'attachments','create');
 if kind is null or rid is null or not public.xrmovi_attachment_access(p_path,true)
  or p_path not like cid::text||'/'||kind||'/'||rid::text||'/%' then
  raise exception 'Anexo não autorizado.' using errcode='42501';
 end if;
 if num_nonnulls(p_type,p_size,p_name) <> 3 or p_type not in ('application/pdf','image/jpeg','image/png','image/webp') or p_size not between 1 and 10485760 or length(p_name) not between 1 and 200 then raise exception 'Invalid attachment';end if;
 if not exists(select 1 from storage.objects o where o.bucket_id='xrmovi-record-attachments' and o.name=p_path and o.owner_id=(select auth.uid())::text) then raise exception 'Upload not found';end if;
 vid:=case kind when 'vehicle' then rid when 'maintenance' then (select vehicle_id from xrmovi.maintenance_tasks where company_id=cid and id=rid) when 'fuel' then (select vehicle_id from xrmovi.fuel_entries where company_id=cid and id=rid) when 'expense' then (select vehicle_id from xrmovi.vehicle_expenses where company_id=cid and id=rid) when 'fine' then (select vehicle_id from xrmovi.traffic_fines where company_id=cid and id=rid) else null end;
 insert into xrmovi.record_attachments(company_id,entity_kind,record_id,vehicle_id,original_name,object_path,content_type,size_bytes,uploaded_by)
 values(cid,kind,rid,vid,p_name,p_path,p_type,p_size,(select auth.uid())) returning id into output_id;
 return output_id;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_company_document_catalog(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform xrmovi.assert_manual_operation(cid,'documents','view');
 perform xrmovi.assert_manual_operation(cid,'attachments','view');
 return (
  select coalesce(jsonb_agg(jsonb_build_object(
   'id',a.id,'name',a.original_name,'path',a.object_path,
   'created_at',a.created_at,'kind',a.entity_kind,
   'vehicle_id',a.vehicle_id,'record_id',a.record_id,'plate',v.plate,
   'driver_name',case when a.entity_kind='driver' then d.name else null end,
   'expires_on',case when a.entity_kind='driver' then d.cnh_expires_on else null end
  ) order by a.created_at desc),'[]'::jsonb)
  from xrmovi.record_attachments a
  left join xrmovi.vehicles v on v.company_id=a.company_id and v.id=a.vehicle_id
  left join xrmovi.drivers d on d.company_id=a.company_id and d.id=a.record_id and a.entity_kind='driver'
  where a.company_id=cid and xrmovi.linked_file_allowed(cid,a.entity_kind,a.record_id,'view')
 );
end;
$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_company_logo_save(cid uuid, p_path text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  saved jsonb;
BEGIN
  PERFORM xrmovi.assert_manual_operation(cid,'company_branding','edit');
  IF p_path IS NULL
    OR split_part(p_path, '/', 1) <> cid::text
    OR NOT coalesce(public.xrmovi_logo_access(p_path, true), false)
    OR NOT EXISTS (
      SELECT 1 FROM storage.objects o
      WHERE o.bucket_id = 'xrmovi-company-logos'
        AND o.name = p_path
    ) THEN
    RAISE EXCEPTION 'Invalid company logo' USING ERRCODE = '22023';
  END IF;

  UPDATE xrmovi.companies c
  SET logo_path = p_path
  WHERE c.id = cid
  RETURNING jsonb_build_object(
    'id', c.id, 'name', c.name,
    'logo_path', c.logo_path, 'logo_url', c.logo_url
  ) INTO saved;

  IF saved IS NULL THEN
    RAISE EXCEPTION 'Company not found' USING ERRCODE = '22023';
  END IF;
  RETURN saved;
END;
$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_fuel_register_receipt(cid uuid, fid uuid, p_path text, p_name text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare out_id uuid;
begin
 perform xrmovi.assert_manual_operation(cid,'attachments','create');
 if fid is null or not public.xrmovi_fuel_file_access(p_path,true) or p_path not like cid::text||'/'||fid::text||'/%' then
  raise exception 'Comprovante não autorizado.' using errcode='42501';
 end if;
 if p_name is null or length(p_name) not between 1 and 200 then raise exception 'Invalid file';end if;
 if not exists(select 1 from storage.objects o where o.bucket_id='xrmovi-fuel-receipts' and o.name=p_path and o.owner_id=auth.uid()::text) then raise exception 'File not found';end if;
insert into xrmovi.fuel_receipts(company_id,fuel_id,object_path,original_name,uploaded_by) values(cid,fid,p_path,p_name,auth.uid()) returning id into out_id;
return out_id;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_maintenance_files(cid uuid, tid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ begin
  if not xrmovi.linked_file_allowed(cid,'maintenance',tid,'view') then
    raise exception 'Acesso aos anexos da manutenção não autorizado.' using errcode='42501';
  end if;
  return (
select coalesce(jsonb_agg(jsonb_build_object('path',a.object_path,'name',a.original_name,'date',a.created_at) order by a.created_at desc),'[]'::jsonb)
from xrmovi.maintenance_attachments a where a.company_id=cid and a.task_id=tid
); end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_maintenance_register_file(cid uuid, tid uuid, path text, original_name text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare out_id uuid;
begin
 perform xrmovi.assert_manual_operation(cid,'attachments','create');
 if tid is null or not public.xrmovi_maintenance_file_access(path,true) or path not like cid::text||'/'||tid::text||'/%' then
  raise exception 'Anexo de manutenção não autorizado.' using errcode='42501';
 end if;
 if original_name is null or length(original_name) not between 1 and 200 then raise exception 'Invalid filename';end if;
 if not exists(select 1 from storage.objects o where o.bucket_id='xrmovi-maintenance-docs' and o.name=path and o.owner_id=(select auth.uid())::text) then raise exception 'File not found';end if;
 insert into xrmovi.maintenance_attachments(company_id,task_id,object_path,original_name,uploaded_by) values(cid,tid,path,original_name,(select auth.uid())) returning id into out_id;
 return out_id;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_my_vehicle_documents(cid uuid, vid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ begin
  perform xrmovi.assert_manual_operation(cid,'documents','view');
  if not xrmovi.linked_file_allowed(cid,'vehicle',vid,'view') then
    raise exception 'Acesso aos documentos do veículo não autorizado.' using errcode='42501';
  end if;
  return (
select coalesce(jsonb_agg(jsonb_build_object('id',d.id,'name',d.original_name,'path',d.object_path,'created_at',d.created_at) order by d.created_at desc),'[]'::jsonb)
from xrmovi.vehicle_documents d where d.company_id=cid and d.vehicle_id=vid
); end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_register_vehicle_document(cid uuid, vid uuid, p_path text, p_name text, p_type text, p_size bigint)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare doc_id uuid;
begin
 perform xrmovi.assert_manual_operation(cid,'documents','create');
 if vid is null or not public.xrmovi_can_access_doc_path(p_path,true) or p_path not like cid::text||'/'||vid::text||'/%' then
  raise exception 'Documento não autorizado.' using errcode='42501';
 end if;
 if num_nonnulls(p_type,p_size,p_name) <> 3 or p_type not in ('application/pdf','image/jpeg','image/png','image/webp') or p_size<=0 or p_size>10485760 or length(p_name) not between 1 and 200 then raise exception 'Invalid document';end if;
 if not exists(select 1 from storage.objects where bucket_id='xrmovi-vehicle-docs' and name=p_path and owner_id=(select auth.uid())::text) then raise exception 'Uploaded file not found';end if;
 insert into xrmovi.vehicle_documents(company_id,vehicle_id,object_path,original_name,content_type,size_bytes,uploaded_by) values(cid,vid,p_path,p_name,p_type,p_size,(select auth.uid())) returning id into doc_id;
 return doc_id;
end $function$;

revoke all on function public.xrmovi_attachment_list(uuid,text,uuid),public.xrmovi_attachment_register(uuid,text,uuid,text,text,text,bigint),
  public.xrmovi_company_document_catalog(uuid),public.xrmovi_my_vehicle_documents(uuid,uuid),
  public.xrmovi_register_vehicle_document(uuid,uuid,text,text,text,bigint),public.xrmovi_maintenance_files(uuid,uuid),
  public.xrmovi_maintenance_register_file(uuid,uuid,text,text),public.xrmovi_fuel_register_receipt(uuid,uuid,text,text),
  public.xrmovi_company_logo_save(uuid,text) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_attachment_list(uuid,text,uuid),public.xrmovi_attachment_register(uuid,text,uuid,text,text,text,bigint),
  public.xrmovi_company_document_catalog(uuid),public.xrmovi_my_vehicle_documents(uuid,uuid),
  public.xrmovi_register_vehicle_document(uuid,uuid,text,text,text,bigint),public.xrmovi_maintenance_files(uuid,uuid),
  public.xrmovi_maintenance_register_file(uuid,uuid,text,text),public.xrmovi_fuel_register_receipt(uuid,uuid,text,text),
  public.xrmovi_company_logo_save(uuid,text) to authenticated;
