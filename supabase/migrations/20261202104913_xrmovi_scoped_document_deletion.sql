create table if not exists xrmovi.document_delete_jobs (
  company_id uuid not null,
  source_type text not null check (source_type in ('record','legacy')),
  attachment_id uuid not null,
  actor_id uuid not null,
  object_path text not null,
  authorized_at timestamptz not null default now(),
  primary key (company_id,source_type,attachment_id,actor_id)
);
alter table xrmovi.document_delete_jobs enable row level security;
revoke all on table xrmovi.document_delete_jobs from public,anon,authenticated,service_role;

insert into xrmovi.staff_permissions(company_id,user_id,module,operation)
select m.company_id,m.user_id,defaults.module,'delete'
from xrmovi.memberships m join xrmovi.staff_members s using(company_id,user_id)
cross join (values ('documents'),('attachments')) defaults(module)
where m.role='manager' on conflict do nothing;

create or replace function public.xrmovi_document_delete_prepare(cid uuid, p_source text, p_attachment_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  kind_value text;
  rid uuid;
  path_value text;
  file_name text;
  removed boolean := false;
begin
  perform xrmovi.assert_manual_operation(cid,'attachments','delete');
  if p_attachment_id is null or p_source is null or p_source not in ('record','legacy') then
    raise exception 'Identificação do documento inválida.' using errcode='22023';
  end if;
  if p_source='legacy' then
    perform xrmovi.assert_manual_operation(cid,'documents','delete');
    select 'vehicle',d.vehicle_id,d.object_path,d.original_name into kind_value,rid,path_value,file_name
    from xrmovi.vehicle_documents d where d.company_id=cid and d.id=p_attachment_id;
  else
    select a.entity_kind,a.record_id,a.object_path,a.original_name into kind_value,rid,path_value,file_name
    from xrmovi.record_attachments a where a.company_id=cid and a.id=p_attachment_id;
  end if;
  if path_value is null then
    select a.entity_kind,a.record_id into kind_value,rid from xrmovi.document_deletion_audit a
    where a.company_id=cid and a.source_type=p_source and a.attachment_id=p_attachment_id
    order by a.deleted_at desc limit 1;
    if not found then raise exception 'Documento não encontrado.' using errcode='22023'; end if;
    removed := true;
  end if;
  if not xrmovi.linked_file_allowed(cid,kind_value,rid,'delete') then
    raise exception 'Acesso ao documento não autorizado.' using errcode='42501';
  end if;
  if removed then
    return jsonb_build_object('attachment_id',p_attachment_id,'source',p_source,'already_deleted',true);
  end if;
  if path_value not like cid::text||'/'||(case when p_source='record' then kind_value||'/' else '' end)||rid::text||'/%'
    or length(path_value)>600 or path_value like '%..%' then
    raise exception 'Documento com vínculo inválido.' using errcode='42501';
  end if;

  insert into xrmovi.document_delete_jobs as j(company_id,source_type,attachment_id,actor_id,object_path)
    values(cid,p_source,p_attachment_id,actor,path_value)
  on conflict (company_id,source_type,attachment_id,actor_id) do update
    set authorized_at=now(),object_path=excluded.object_path;
  return jsonb_build_object('attachment_id',p_attachment_id,'source',p_source,'name',file_name,
    'bucket',case when p_source='record' then 'xrmovi-record-attachments' else 'xrmovi-vehicle-docs' end,
    'path',path_value,'kind',kind_value,'record_id',rid,'already_deleted',false);
end;
$function$;

create or replace function public.xrmovi_document_delete_commit(
  cid uuid, p_source text, p_attachment_id uuid, p_path text, p_actor uuid
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare
  kind_value text;
  rid uuid;
  path_value text;
  file_name text;
begin
  if auth.jwt()->>'role' is distinct from 'service_role' then
    raise exception 'Acesso exclusivo do serviço.' using errcode='42501';
  end if;
  perform xrmovi.lock_company_account(cid);
  if exists(select from xrmovi.document_deletion_audit a
    where a.company_id=cid and a.source_type=p_source and a.attachment_id=p_attachment_id
      and a.object_path=p_path) then return true; end if;
  if not exists (select from xrmovi.document_delete_jobs j where j.company_id=cid and j.source_type=p_source
    and j.attachment_id=p_attachment_id and j.actor_id=p_actor and j.object_path=p_path) then
    raise exception 'Exclusão sem autorização registrada.' using errcode='42501';
  end if;
  if p_source='record' then
    select a.entity_kind,a.record_id,a.object_path,a.original_name into kind_value,rid,path_value,file_name
    from xrmovi.record_attachments a where a.company_id=cid and a.id=p_attachment_id for update;
  else
    select 'vehicle',d.vehicle_id,d.object_path,d.original_name into kind_value,rid,path_value,file_name
    from xrmovi.vehicle_documents d where d.company_id=cid and d.id=p_attachment_id for update;
  end if;
  if not found or path_value is distinct from p_path then
    raise exception 'Registro de documento divergente.' using errcode='22023';
  end if;
  if exists(select from storage.objects o where o.name=p_path and o.bucket_id=
    case when p_source='record' then 'xrmovi-record-attachments' else 'xrmovi-vehicle-docs' end) then
    raise exception 'A remoção do arquivo ainda não foi confirmada.' using errcode='23514';
  end if;
  insert into xrmovi.document_deletion_audit(
    company_id,source_type,attachment_id,entity_kind,record_id,object_path,original_name,deleted_by
  ) values(cid,p_source,p_attachment_id,kind_value,rid,path_value,file_name,p_actor);
  if p_source='record' then
    delete from xrmovi.record_attachments where company_id=cid and id=p_attachment_id;
  else
    delete from xrmovi.vehicle_documents where company_id=cid and id=p_attachment_id;
  end if;
  delete from xrmovi.document_delete_jobs j
    where j.company_id=cid and j.source_type=p_source and j.attachment_id=p_attachment_id;
  return true;
end;
$function$;

revoke all on function public.xrmovi_document_delete_prepare(uuid,text,uuid)
  from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_document_delete_prepare(uuid,text,uuid) to authenticated;
revoke all on function public.xrmovi_document_delete_commit(uuid,text,uuid,text,uuid)
  from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_document_delete_commit(uuid,text,uuid,text,uuid) to service_role;

create or replace function public.xrmovi_document_deletion_history(
  cid uuid,p_kind text default null,p_record_id uuid default null
)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare actor uuid := auth.uid();
begin
  perform xrmovi.assert_manual_operation(cid,'activities','view');
  perform xrmovi.assert_manual_operation(cid,'attachments','view');
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
      'kind',e.entity_kind,'record_id',e.record_id,'name',e.original_name,
      'deleted_at',e.deleted_at,'actor',coalesce(u.email,'Usuário desativado'),'source',e.source_type
    ) order by e.deleted_at desc,e.id desc),'[]'::jsonb)
    from (
      select a.* from xrmovi.document_deletion_audit a
      where a.company_id=cid and (p_kind is null or a.entity_kind=p_kind)
        and (p_record_id is null or a.record_id=p_record_id)
        and (a.source_type<>'legacy' or xrmovi.staff_actor_has_permission(cid,actor,'documents','view'))
        and xrmovi.staff_actor_has_permission(cid,actor,
          case a.entity_kind when 'driver' then 'drivers' when 'vehicle' then 'vehicles'
            when 'fuel' then 'fuel' when 'maintenance' then 'maintenance'
            when 'expense' then 'expenses' when 'fine' then 'fines' end,'view')
      order by a.deleted_at desc,a.id desc limit 100
    ) e left join auth.users u on u.id=e.deleted_by
  );
end;
$function$;

revoke all on function public.xrmovi_document_deletion_history(uuid,text,uuid)
  from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_document_deletion_history(uuid,text,uuid) to authenticated;
