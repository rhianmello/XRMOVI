create function xrmovi.record_staff_operational_change()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  previous jsonb;
  current_record jsonb;
  snapshot_fields text[] := array[
    'id','module','status','category','priority','quantity','min_quantity','unit','kind','result',
    'due_date','completed_at','estimated_cost','actual_cost','cost'
  ];
  previous_snapshot jsonb;
  current_snapshot jsonb;
  changed_fields jsonb;
begin
  if actor is null or not exists (
    select from xrmovi.memberships m
    where m.company_id=new.company_id and m.user_id=actor and m.role<>'owner'
  ) then
    return new;
  end if;
  current_record := to_jsonb(new)-'updated_at';
  select jsonb_object_agg(key,value) into current_snapshot
    from jsonb_each(current_record) where key=any(snapshot_fields);
  if tg_op='UPDATE' then
    previous := to_jsonb(old)-'updated_at';
    if current_record=previous then return new; end if;
    select jsonb_object_agg(key,value) into previous_snapshot
      from jsonb_each(previous) where key=any(snapshot_fields);
    select jsonb_agg(key order by key) into changed_fields from jsonb_each(current_record)
      where value is distinct from previous->key;
    current_snapshot := current_snapshot || jsonb_build_object('changed_fields',changed_fields);
  end if;
  insert into xrmovi.staff_activity_log(company_id,actor_user_id,subject_user_id,action,before_data,after_data)
  values(new.company_id,actor,actor,tg_table_name||'_'||lower(tg_op),previous_snapshot,current_snapshot);
  return new;
end;
$function$;

revoke all on function xrmovi.record_staff_operational_change() from public,anon,authenticated,service_role;

create trigger xrmovi_work_order_staff_history after insert or update on xrmovi.work_orders
  for each row execute function xrmovi.record_staff_operational_change();
create trigger xrmovi_operations_record_staff_history after insert or update on xrmovi.operations_records
  for each row execute function xrmovi.record_staff_operational_change();
create trigger xrmovi_stock_movement_staff_history after insert on xrmovi.stock_movements
  for each row execute function xrmovi.record_staff_operational_change();
create trigger xrmovi_checklist_item_staff_history after insert on xrmovi.checklist_items
  for each row execute function xrmovi.record_staff_operational_change();
create trigger xrmovi_checklist_answer_staff_history after insert on xrmovi.checklist_answers
  for each row execute function xrmovi.record_staff_operational_change();
