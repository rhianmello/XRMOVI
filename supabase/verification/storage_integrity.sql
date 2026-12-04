-- Read-only release inventory. Results contain counts, never object paths or user IDs.
begin transaction isolation level repeatable read read only;

with references_used(bucket_id, company_id, object_name) as (
  select 'xrmovi-record-attachments',company_id,object_path from xrmovi.record_attachments
  union all select 'xrmovi-vehicle-docs',company_id,object_path from xrmovi.vehicle_documents
  union all select 'xrmovi-fuel-receipts',company_id,object_path from xrmovi.fuel_receipts
  union all select 'xrmovi-maintenance-docs',company_id,object_path from xrmovi.maintenance_attachments
  union all select 'xrmovi-company-logos',id,logo_path from xrmovi.companies where logo_path is not null
  union all select 'xrmovi-odometer-proof',company_id,photo_path from xrmovi.odometer_reports where photo_path is not null
  union all select 'xrmovi-odometer-proof',company_id,photo_path from xrmovi.driver_service_submissions where photo_path is not null
), scoped_objects as (
  select o.id,o.bucket_id,o.name,o.metadata,
    exists(select from references_used r where r.bucket_id=o.bucket_id and r.object_name=o.name) as has_reference
  from storage.objects o
  where o.bucket_id like 'xrmovi-%'
), per_bucket as (
  select b.id as bucket,b.public,count(o.id) as objects,
    count(o.id) filter (where o.has_reference) as objects_with_reference,
    count(o.id) filter (where not o.has_reference) as objects_without_current_reference,
    count(o.id) filter (where (o.metadata->>'size') ~ '^[1-9][0-9]*$') as positive_sizes,
    count(o.id) filter (where nullif(coalesce(o.metadata->>'eTag',o.metadata->>'etag'),'') is not null) as etags
  from storage.buckets b
  left join scoped_objects o on o.bucket_id=b.id
  where b.id like 'xrmovi-%'
  group by b.id,b.public
), references_by_bucket as (
  select r.bucket_id,count(*) as reference_rows,
    count(*) filter (where o.id is null) as references_without_object,
    count(*) filter (where split_part(r.object_name,'/',1)<>r.company_id::text) as non_company_prefix
  from references_used r
  left join scoped_objects o on o.bucket_id=r.bucket_id and o.name=r.object_name
  group by r.bucket_id
)
select p.*,coalesce(r.reference_rows,0) as reference_rows,
  coalesce(r.references_without_object,0) as references_without_object,
  coalesce(r.non_company_prefix,0) as non_company_prefix
from per_bucket p
left join references_by_bucket r on r.bucket_id=p.bucket
order by p.bucket;

rollback;
