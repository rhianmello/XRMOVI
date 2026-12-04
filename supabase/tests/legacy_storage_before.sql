create temporary table preserve_storage_fixture (
  company_id uuid,
  owner_id uuid,
  vehicle_id uuid,
  object_count integer,
  snapshot jsonb
);

create function pg_temp.legacy_storage_snapshot(cid uuid)
returns jsonb language sql stable set search_path = ''
as $function$
  select jsonb_build_object(
    'attachments',(select jsonb_agg(to_jsonb(a) order by id) from xrmovi.record_attachments a where company_id=cid),
    'documents',(select jsonb_agg(to_jsonb(d) order by id) from xrmovi.vehicle_documents d where company_id=cid),
    'odometer_reports',(select jsonb_agg(to_jsonb(r) order by id) from xrmovi.odometer_reports r where company_id=cid),
    'maintenance',(select jsonb_agg(to_jsonb(m) order by id) from xrmovi.maintenance_tasks m where company_id=cid),
    'fuel_history',(select jsonb_agg(to_jsonb(f) order by id) from xrmovi.fuel_entries f where company_id=cid),
    'objects',(select jsonb_agg(to_jsonb(o) order by bucket_id,name) from storage.objects o)
  );
$function$;

do $fixture$
declare
  fixture record;
  vehicle uuid;
  attachment text;
  document text;
  proof text;
begin
  select * into strict fixture from preserve_legacy_fixture;
  select id into strict vehicle from xrmovi.vehicles where company_id=fixture.company_id;
  attachment := concat_ws('/',fixture.company_id,'vehicle',vehicle,gen_random_uuid()||'.pdf');
  document := concat_ws('/',fixture.company_id,vehicle,gen_random_uuid()||'.pdf');
  proof := concat_ws('/','historical-qr',vehicle,gen_random_uuid()||'.jpg');

  insert into storage.objects(bucket_id,name,owner_id) values
    ('xrmovi-record-attachments',attachment,fixture.owner_id::text),
    ('xrmovi-vehicle-docs',document,fixture.owner_id::text),
    ('xrmovi-odometer-proof',proof,fixture.owner_id::text),
    ('xrmovi-odometer-proof','fixture-unlinked/'||gen_random_uuid()||'.jpg',fixture.owner_id::text);
  insert into xrmovi.record_attachments
    (company_id,entity_kind,record_id,vehicle_id,object_path,original_name,content_type,size_bytes,uploaded_by)
    values (fixture.company_id,'vehicle',vehicle,vehicle,attachment,'synthetic-record.pdf','application/pdf',123,fixture.owner_id);
  insert into xrmovi.vehicle_documents
    (company_id,vehicle_id,object_path,original_name,content_type,size_bytes,uploaded_by)
    values (fixture.company_id,vehicle,document,'synthetic-document.pdf','application/pdf',234,fixture.owner_id);
  insert into xrmovi.odometer_reports(company_id,vehicle_id,source,meter,photo_path,status)
    values (fixture.company_id,vehicle,'driver_qr',10050,proof,'approved');
  insert into xrmovi.maintenance_tasks(company_id,vehicle_id,title,due_date)
    values (fixture.company_id,vehicle,'Histórico sintético de manutenção',current_date);
  insert into xrmovi.fuel_entries(company_id,vehicle_id,fueled_on,liters,total_cost)
    values (fixture.company_id,vehicle,current_date,10,65.90);

  insert into preserve_storage_fixture values
    (fixture.company_id,fixture.owner_id,vehicle,4,pg_temp.legacy_storage_snapshot(fixture.company_id));
end;
$fixture$;
