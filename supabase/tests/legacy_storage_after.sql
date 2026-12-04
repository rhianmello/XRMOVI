begin;

do $test$
declare
  fixture record;
  payment record;
  attachment text;
  document text;
  proof text;
begin
  select * into strict fixture from preserve_storage_fixture;
  if pg_temp.legacy_storage_snapshot(fixture.company_id) is distinct from fixture.snapshot then
    raise exception 'Migration changed one of the legacy history or Storage rows';
  end if;

  select object_path into strict attachment from xrmovi.record_attachments where company_id=fixture.company_id;
  select object_path into strict document from xrmovi.vehicle_documents where company_id=fixture.company_id;
  select photo_path into strict proof from xrmovi.odometer_reports where company_id=fixture.company_id;
  perform set_config('request.jwt.claim.sub',fixture.owner_id::text,true);
  if not public.xrmovi_attachment_access(attachment,false)
    or not public.xrmovi_can_access_doc_path(document,false)
    or not public.xrmovi_can_access_odometer_photo(proof)
    or jsonb_array_length(public.xrmovi_attachment_list(fixture.company_id,'vehicle',fixture.vehicle_id)) <> 1 then
    raise exception 'A paid legacy user lost access to a preserved object';
  end if;

  select a.id,a.paid_through into strict payment from xrmovi.billing_accounts a where a.owner_id=fixture.owner_id;
  update xrmovi.billing_accounts set paid_through=now()-interval '1 second' where id=payment.id;
  if public.xrmovi_attachment_access(attachment,false)
    or public.xrmovi_can_access_doc_path(document,false)
    or public.xrmovi_can_access_odometer_photo(proof)
    or pg_temp.legacy_storage_snapshot(fixture.company_id) is distinct from fixture.snapshot
    or (select count(*) from storage.objects) <> fixture.object_count then
    raise exception 'Free downgrade changed or exposed a private document or history';
  end if;
  update xrmovi.billing_accounts set paid_through=payment.paid_through where id=payment.id;
  if not public.xrmovi_attachment_access(attachment,false)
    or not public.xrmovi_can_access_doc_path(document,false)
    or not public.xrmovi_can_access_odometer_photo(proof) then
    raise exception 'Restored commercial access did not restore the exact legacy documents';
  end if;
end;
$test$;

rollback;
