-- Traffic fines use their scoped RPCs so table reads cannot include private audit or driver fields.
revoke all on xrmovi.traffic_fines,xrmovi.traffic_fine_changes from public,anon,authenticated;
drop policy if exists traffic_fines_member_select on xrmovi.traffic_fines;
drop policy if exists traffic_fine_changes_manager_select on xrmovi.traffic_fine_changes;

insert into xrmovi.staff_permissions(company_id,user_id,module,operation)
select s.company_id,s.user_id,legacy.module,'view'
from xrmovi.staff_members s join xrmovi.memberships m using(company_id,user_id)
join (values ('driver','fines'),('manager','activities')) legacy(role,module) on legacy.role=m.role
on conflict do nothing;

create or replace function public.xrmovi_traffic_fines_list(cid uuid)
returns jsonb language plpgsql stable security definer set search_path to ''
as $$
declare can_view_drivers boolean; can_view_expenses boolean;
begin
 perform xrmovi.assert_manual_operation(cid,'fines','view');
 can_view_drivers := xrmovi.staff_actor_has_permission(cid,auth.uid(),'drivers','view');
 can_view_expenses := xrmovi.staff_actor_has_permission(cid,auth.uid(),'expenses','view');
 return coalesce((
 select jsonb_agg(jsonb_build_object(
  'id',f.id,'company_id',f.company_id,'vehicle_id',f.vehicle_id,'driver_id',case when can_view_drivers then f.driver_id end,
  'plate',v.plate,'driver_name',case when can_view_drivers then d.name end,
  'notice_number',f.notice_number,'authority',f.authority,'infraction_code',f.infraction_code,
  'description',f.description,'infraction_date',f.infraction_date,
  'notice_date',f.notice_date,'location',f.location,'amount',f.amount,
  'due_date',f.due_date,'driver_nomination_deadline',f.driver_nomination_deadline,
  'defense_deadline',f.defense_deadline,'points',f.points,
  'responsibility',f.responsibility,'status',f.status,'paid_on',f.paid_on,
  'notes',f.notes,'expense_id',case when can_view_expenses then f.expense_id end,'revision',f.revision,
  'created_at',f.created_at,'updated_at',f.updated_at)
 order by f.infraction_date desc,f.created_at desc)
 from xrmovi.traffic_fines f
 join xrmovi.vehicles v on v.id=f.vehicle_id and v.company_id=f.company_id
 left join xrmovi.drivers d on d.id=f.driver_id and d.company_id=f.company_id
 where f.company_id=cid
 ),'[]'::jsonb);
end $$;
revoke all on function public.xrmovi_traffic_fines_list(uuid) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_traffic_fines_list(uuid) to authenticated;

create or replace function public.xrmovi_traffic_fine_history(cid uuid,fid uuid)
returns jsonb language plpgsql stable security definer set search_path to ''
as $$
declare hidden_keys text[] := '{}';
begin
 perform xrmovi.assert_manual_operation(cid,'fines','view');
 perform xrmovi.assert_manual_operation(cid,'activities','view');
 if not xrmovi.staff_actor_has_permission(cid,auth.uid(),'drivers','view') then
  hidden_keys := array_append(hidden_keys,'driver_id');
 end if;
 if not xrmovi.staff_actor_has_permission(cid,auth.uid(),'expenses','view') then
  hidden_keys := array_append(hidden_keys,'expense_id');
 end if;
 if not exists(select 1 from xrmovi.traffic_fines where id=fid and company_id=cid)
 then raise exception 'Infração não encontrada.' using errcode='22023';end if;
 return coalesce((select jsonb_agg(jsonb_build_object(
 'date',a.created_at,'reason',a.reason,'actor',coalesce(u.email,'Usuário indisponível'),
 'before',a.before_data - hidden_keys,'after',a.after_data - hidden_keys) order by a.created_at desc,a.id desc)
 from (select * from xrmovi.traffic_fine_changes where company_id=cid and fine_id=fid
 order by created_at desc limit 100) a
 left join auth.users u on u.id=a.actor_id),'[]'::jsonb);
end $$;
revoke all on function public.xrmovi_traffic_fine_history(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_traffic_fine_history(uuid,uuid) to authenticated;

create or replace function public.xrmovi_traffic_fine_save(
 cid uuid, p_id uuid, p_vehicle uuid, p_driver uuid, p_number text, p_authority text,
 p_code text, p_description text, p_infraction_date date, p_notice_date date,
 p_location text, p_amount numeric, p_due date, p_nomination_due date,
 p_defense_due date, p_points integer, p_responsibility text,
 p_status text, p_paid date, p_notes text, p_expected_revision integer,
 p_reason text
) returns uuid language plpgsql security definer set search_path to ''
as $$
declare old xrmovi.traffic_fines%rowtype; newer xrmovi.traffic_fines%rowtype;
        expense uuid; actor uuid := auth.uid();
begin
 perform xrmovi.assert_manual_operation(cid,'fines',case when p_id is null then 'create' else 'edit' end);
 perform xrmovi.assert_manual_vehicle_writable(cid,p_vehicle);
 if p_id is not null then
  select * into old from xrmovi.traffic_fines where company_id=cid and id=p_id for update;
  if not found then raise exception 'Multa não encontrada nesta empresa.' using errcode='22023';end if;
  perform xrmovi.assert_manual_vehicle_writable(cid,old.vehicle_id);
  -- A fines-only editor may change the fine while retaining its existing driver.
  if p_driver is null and not xrmovi.staff_actor_has_permission(cid,actor,'drivers','view') then
   p_driver := old.driver_id;
  end if;
 end if;
 if p_driver is distinct from old.driver_id then
  perform xrmovi.assert_manual_operation(cid,'drivers','view');
  if p_driver is not null then
   perform xrmovi.assert_registry_operation(cid,'drivers','view',p_driver);
   if exists (
     select from xrmovi.account_companies ac join xrmovi.free_capacity_selections s on s.account_id=ac.account_id
     cross join lateral xrmovi.billing_account_commercial_access(ac.account_id) plan
     where ac.company_id=cid and plan.tier_code='free' and not (p_driver = any(s.driver_ids))
   ) then raise exception 'O motorista está disponível somente para consulta.' using errcode='42501';end if;
  end if;
 end if;
 if not exists(select 1 from xrmovi.vehicles where company_id=cid and id=p_vehicle)
 then raise exception 'Veículo não pertence à empresa.' using errcode='22023';end if;
 if p_driver is not null and not exists(
 select 1 from xrmovi.drivers where company_id=cid and id=p_driver)
 then raise exception 'Motorista não pertence à empresa.' using errcode='22023';end if;
 if length(trim(coalesce(p_number,''))) not between 3 and 120
 or length(trim(coalesce(p_authority,''))) not between 2 and 120
 or length(trim(coalesce(p_description,''))) not between 3 and 500
 or length(coalesce(p_code,''))>40 or length(coalesce(p_location,''))>300
 or length(coalesce(p_notes,''))>2000
 or p_infraction_date is null or p_amount is null or p_amount<=0
 or p_amount::text in ('NaN','Infinity','-Infinity') or round(p_amount,2)<>p_amount
 or (p_points is not null and p_points not between 0 and 30)
 or p_status not in ('pending','appeal','paid','canceled')
 or p_responsibility not in ('undetermined','company','driver','third_party')
 or (p_status='paid') is distinct from (p_paid is not null)
 or (p_paid is not null and p_paid>current_date)
 or (p_reason is not null and length(trim(p_reason)) not between 3 and 500)
 then raise exception 'Dados inválidos. Verifique auto, órgão, valor, situação, pagamento e datas.'
 using errcode='22023';end if;
 if p_id is null then
  insert into xrmovi.traffic_fines(
   company_id,vehicle_id,driver_id,notice_number,authority,infraction_code,description,
   infraction_date,notice_date,location,amount,due_date,driver_nomination_deadline,
   defense_deadline,points,responsibility,status,paid_on,notes,created_by,updated_by
  ) values (
   cid,p_vehicle,p_driver,trim(p_number),trim(p_authority),nullif(trim(coalesce(p_code,'')),''),
   trim(p_description),p_infraction_date,p_notice_date,
   nullif(trim(coalesce(p_location,'')),''),p_amount,p_due,p_nomination_due,
   p_defense_due,p_points,p_responsibility,p_status,p_paid,
   nullif(trim(coalesce(p_notes,'')),''),actor,actor
  ) returning * into newer;
 else
  if p_expected_revision is null or old.revision<>p_expected_revision then
   raise exception 'Registro atualizado por outra pessoa. Recarregue a lista.' using errcode='40001';end if;
  if length(trim(coalesce(p_reason,''))) not between 3 and 500 then
   raise exception 'Informe motivo da edição (3 a 500 caracteres).' using errcode='22023';end if;
  if old.status='paid' and p_status<>'paid' then
   raise exception 'Multa paga não pode ser reaberta diretamente. Solicite uma correção financeira auditada.' using errcode='22023';end if;
  if old.expense_id is not null and p_vehicle<>old.vehicle_id then
   raise exception 'Multa já contabilizada: o veículo não pode ser alterado após pagamento.' using errcode='22023';end if;
  update xrmovi.traffic_fines set
   vehicle_id=p_vehicle,driver_id=p_driver,notice_number=trim(p_number),authority=trim(p_authority),
   infraction_code=nullif(trim(coalesce(p_code,'')),''),description=trim(p_description),
   infraction_date=p_infraction_date,notice_date=p_notice_date,
   location=nullif(trim(coalesce(p_location,'')),''),amount=p_amount,due_date=p_due,
   driver_nomination_deadline=p_nomination_due,defense_deadline=p_defense_due,
   points=p_points,responsibility=p_responsibility,status=p_status,paid_on=p_paid,
   notes=nullif(trim(coalesce(p_notes,'')),''),revision=old.revision+1,
   updated_by=actor,updated_at=now()
   where id=old.id and company_id=cid returning * into newer;
 end if;
 -- Only a paid fine becomes a financial expense; one fine maps to one expense_id.
 -- This keeps pending/disputed amounts out of paid-cost totals.
 if newer.status='paid' then
  if newer.expense_id is null then
   insert into xrmovi.vehicle_expenses(company_id,vehicle_id,category,description,expense_date,
     due_date,amount,paid_on,notes)
   values(cid,newer.vehicle_id,'multa',left('Multa '||newer.notice_number||' — '||newer.description,180),
    newer.infraction_date,newer.due_date,newer.amount,newer.paid_on,
    'Vinculada ao módulo Multas e Infrações. Atualizar no cadastro da multa.')
   returning id into expense;
   update xrmovi.traffic_fines set expense_id=expense where id=newer.id returning * into newer;
  else
   update xrmovi.vehicle_expenses set
    description=left('Multa '||newer.notice_number||' — '||newer.description,180),
    expense_date=newer.infraction_date,due_date=newer.due_date,
    amount=newer.amount,paid_on=newer.paid_on,revision=revision+1,updated_at=now()
   where id=newer.expense_id and company_id=cid and category='multa'
   returning id into expense;
   if expense is null then raise exception 'Despesa vinculada inválida.' using errcode='23514';end if;
  end if;
 end if;
 insert into xrmovi.traffic_fine_changes(company_id,fine_id,actor_id,reason,before_data,after_data)
 values(cid,newer.id,actor,case when p_id is null then 'Cadastro da infração' else trim(p_reason) end,
 case when p_id is null then null else to_jsonb(old) end,to_jsonb(newer));
 return newer.id;
end $$;
revoke all on function public.xrmovi_traffic_fine_save(
 uuid,uuid,uuid,uuid,text,text,text,text,date,date,text,numeric,date,date,date,integer,text,text,date,text,integer,text
) from public,anon,authenticated,service_role;
grant execute on function public.xrmovi_traffic_fine_save(
 uuid,uuid,uuid,uuid,text,text,text,text,date,date,text,numeric,date,date,date,integer,text,text,date,text,integer,text
) to authenticated;
