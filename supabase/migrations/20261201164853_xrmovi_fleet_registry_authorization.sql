create or replace function xrmovi.assert_registry_operation(
  cid uuid, p_module text, p_operation text, p_record uuid default null, p_activate boolean default false
)
returns void language plpgsql security invoker set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  billing_id uuid;
  commercial record;
  selection xrmovi.free_capacity_selections%rowtype;
  active_vehicles bigint;
  active_drivers bigint;
  selected_record boolean;
begin
  if p_module not in ('vehicles','drivers') or not xrmovi.staff_actor_has_permission(cid,actor,p_module,p_operation) then
    raise exception 'Operação não autorizada para este vínculo.' using errcode = '42501';
  end if;
  if p_operation = 'view' then return; end if;

  billing_id := xrmovi.lock_company_account(cid);
  if not xrmovi.staff_actor_has_permission(cid,actor,p_module,p_operation) then
    raise exception 'O acesso a esta operação foi alterado.' using errcode = '42501';
  end if;
  select * into strict commercial from xrmovi.billing_account_commercial_access(billing_id);
  if commercial.tier_code <> 'free' then return; end if;

  select * into selection from xrmovi.free_capacity_selections s where s.account_id = billing_id;
  if found then
    if selection.company_id <> cid then
      raise exception 'A empresa está disponível somente para consulta.' using errcode = '42501';
    end if;
    if p_record is null then return; end if;
    if p_module = 'vehicles' then
      select p_record = any(selection.vehicle_ids) or (p_activate and v.status = 'Inativo') into selected_record
        from xrmovi.vehicles v where v.id = p_record and v.company_id = cid;
    else
      select p_record = any(selection.driver_ids) or (p_activate and not d.active) into selected_record
        from xrmovi.drivers d where d.id = p_record and d.company_id = cid;
    end if;
    if selected_record is distinct from true then
      raise exception 'O registro está disponível somente para consulta.' using errcode = '42501';
    end if;
    return;
  end if;

  if (select count(*) from xrmovi.account_companies ac where ac.account_id = billing_id) > commercial.company_limit then
    raise exception 'Selecione a empresa e os registros que continuarão ativos.' using errcode = '23514';
  end if;
  select count(*) into active_vehicles from xrmovi.vehicles v where v.company_id = cid and v.status <> 'Inativo';
  select count(*) into active_drivers from xrmovi.drivers d where d.company_id = cid and d.active;
  if active_vehicles > commercial.active_vehicle_limit or active_drivers > commercial.active_driver_limit then
    raise exception 'Selecione os veículos e motoristas que continuarão ativos.' using errcode = '23514';
  end if;
end;
$function$;

revoke all on function xrmovi.assert_registry_operation(uuid,text,text,uuid,boolean)
  from public, anon, authenticated, service_role;

create or replace function public.xrmovi_app_access_context()
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  businesses jsonb;
begin
  if actor is null or auth.jwt()->>'is_anonymous' = 'true' then
    raise exception 'Entre na sua conta.' using errcode = '42501';
  end if;
  if not xrmovi.staff_credentials_ready(actor) then
    return jsonb_build_object('credentials',public.xrmovi_staff_credentials_status(),'companies','[]'::jsonb);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',c.id,'name',c.name,'role',xrmovi.staff_access_role(m.role),'staff_name',s.full_name,
    'tier',commercial.tier_code,'status',
      case when commercial.access_state = 'blocked' or s.status = 'blocked' then 'blocked'
        when m.role <> 'owner' and not xrmovi.tier_entitles(commercial.tier_code,'employees') then 'suspended'
        else 'active' end,
    'permissions',coalesce(permitted.entries,'[]'::jsonb)) order by c.name,c.id),'[]'::jsonb) into businesses
  from xrmovi.memberships m
  join xrmovi.companies c on c.id = m.company_id
  join xrmovi.account_companies ac on ac.company_id = c.id
  cross join lateral xrmovi.billing_account_commercial_access(ac.account_id) commercial
  left join xrmovi.staff_members s on (s.company_id,s.user_id) = (m.company_id,m.user_id)
  cross join lateral (
    select jsonb_agg(jsonb_build_object('module',p.module,'operation',p.operation) order by p.module,p.operation) entries
    from xrmovi.staff_permission_catalog p
    where xrmovi.staff_permission_is_granted(m.company_id,actor,p.module,p.operation)
  ) permitted
  where m.user_id = actor;
  return jsonb_build_object('credentials',public.xrmovi_staff_credentials_status(),'companies',businesses);
end;
$function$;

revoke all on function public.xrmovi_app_access_context() from public, anon, authenticated, service_role;
grant execute on function public.xrmovi_app_access_context() to authenticated;

create or replace function public.xrmovi_my_vehicles(cid uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare see_drivers boolean; see_contracts boolean;
begin
  perform xrmovi.assert_registry_operation(cid,'vehicles','view');
  see_drivers := xrmovi.staff_actor_has_permission(cid,auth.uid(),'drivers','view');
  see_contracts := xrmovi.staff_actor_has_permission(cid,auth.uid(),'contracts','view');
  return (select coalesce(jsonb_agg(jsonb_build_object('id',v.id,'plate',v.plate,'model',v.model,'brand',v.brand,
    'category',v.category,'manufacture_year',v.manufacture_year,'model_year',v.model_year,'odometer_value',v.odometer_value,
    'unit_name',v.unit_name,'notes',v.notes,'status',v.status,'contract_id',case when see_contracts then v.contract_id end,
    'driver_id',case when see_drivers then v.driver_id end,'driver_name',case when see_drivers then d.name end)
    order by v.created_at desc),'[]'::jsonb)
    from xrmovi.vehicles v left join xrmovi.drivers d on d.id = v.driver_id and d.company_id = v.company_id where v.company_id = cid);
end;
$function$;

create or replace function public.xrmovi_drivers_list(cid uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare show_sensitive boolean;
begin
  perform xrmovi.assert_registry_operation(cid,'drivers','view');
  show_sensitive := exists (select from xrmovi.memberships m where m.company_id = cid and m.user_id = auth.uid()
    and m.role in ('owner','manager','administrator')) or xrmovi.staff_actor_has_permission(cid,auth.uid(),'drivers','edit');
  return (select coalesce(jsonb_agg(jsonb_build_object('id',d.id,'name',d.name,
    'phone',case when show_sensitive then d.phone end,'cnh_number',case when show_sensitive then d.cnh_number end,
    'cnh_category',d.cnh_category,'cnh_expires_on',d.cnh_expires_on,'active',d.active,
    'notes',case when show_sensitive then d.notes end,'revision',d.revision)
    order by d.active desc,d.name),'[]'::jsonb) from xrmovi.drivers d where d.company_id = cid);
end;
$function$;

-- Preserve the original input validation, revisions and return shapes.
CREATE OR REPLACE FUNCTION public.xrmovi_add_vehicle(cid uuid, p_plate text, p_model text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare vid uuid;
begin
 perform xrmovi.assert_registry_operation(cid,'vehicles','create');
 if upper(trim(coalesce(p_plate,''))) !~ '^[A-Z0-9]{6,9}$' or length(trim(coalesce(p_model,''))) not between 2 and 100 then raise exception 'Invalid vehicle';end if;
 insert into xrmovi.vehicles(company_id,plate,model) values(cid,upper(trim(p_plate)),trim(p_model)) returning id into vid;
 return vid;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_save_vehicle(cid uuid, p_id uuid, p_plate text, p_brand text, p_model text, p_category text, p_manufacture_year integer, p_model_year integer, p_odometer numeric, p_unit text, p_notes text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare vid uuid;
begin
 perform xrmovi.assert_registry_operation(cid,'vehicles',case when p_id is null then 'create' else 'edit' end,p_id);
if length(trim(coalesce(p_plate,''))) not between 3 and 30 or length(trim(coalesce(p_model,''))) not between 2 and 100 or length(trim(coalesce(p_brand,''))) not between 2 and 100 then raise exception 'Invalid identification, brand or model';end if;
if p_category not in ('Leve','Utilitário','Caminhão','Trator','Máquina','Ônibus','Moto','Implemento','Outro','Van','Equipamento') then raise exception 'Invalid category';end if;
if p_manufacture_year is not null and p_manufacture_year not between 1950 and 2100 then raise exception 'Invalid year';end if;
if p_model_year is not null and p_model_year not between 1950 and 2100 then raise exception 'Invalid year';end if;
if p_odometer is null or p_odometer<0 then raise exception 'Invalid odometer';end if;
if p_id is null then
insert into xrmovi.vehicles(company_id,plate,brand,model,category,manufacture_year,model_year,odometer_value,unit_name,notes)
values(cid,upper(trim(p_plate)),trim(p_brand),trim(p_model),p_category,p_manufacture_year,p_model_year,p_odometer,left(coalesce(p_unit,''),150),left(coalesce(p_notes,''),1000)) returning id into vid;
else
update xrmovi.vehicles set plate=upper(trim(p_plate)),brand=trim(p_brand),model=trim(p_model),category=p_category,manufacture_year=p_manufacture_year,model_year=p_model_year,odometer_value=p_odometer,unit_name=left(coalesce(p_unit,''),150),notes=left(coalesce(p_notes,''),1000)
where id=p_id and company_id=cid returning id into vid;
if vid is null then raise exception 'Vehicle not found';end if;
end if;
return vid;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_vehicle_save_with_driver(cid uuid, p_id uuid, p_plate text, p_brand text, p_model text, p_category text, p_manufacture_year integer, p_model_year integer, p_odometer numeric, p_unit text, p_notes text, p_driver uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare vid uuid; previous_driver uuid;is_active boolean;
begin
 perform xrmovi.assert_registry_operation(cid,'vehicles',case when p_id is null then 'create' else 'edit' end,p_id);
 if p_driver is not null then
  perform xrmovi.assert_registry_operation(cid,'drivers','view');
 end if;
 if p_id is not null then select driver_id into previous_driver from xrmovi.vehicles where id=p_id and company_id=cid for update;if not found then raise exception 'Vehicle not found';end if;end if;
 if p_driver is not null then
  if previous_driver is distinct from p_driver and exists (
    select from xrmovi.account_companies ac join xrmovi.free_capacity_selections s on s.account_id = ac.account_id
    cross join lateral xrmovi.billing_account_commercial_access(ac.account_id) c
    where ac.company_id = cid and c.tier_code = 'free' and not (p_driver = any(s.driver_ids))
  ) then raise exception 'O motorista está disponível somente para consulta.' using errcode = '42501'; end if;
  select active into is_active from xrmovi.drivers where company_id=cid and id=p_driver for share;
  if not found or (not is_active and previous_driver is distinct from p_driver) then raise exception 'Selecione um motorista ativo da empresa.' using errcode='22023';end if;
 end if;
 if p_odometer::text in ('NaN','Infinity','-Infinity') then raise exception 'Invalid odometer';end if;
 -- For edits, do not overwrite a confirmed odometer with stale form data.
 if p_id is not null then
   select odometer_value into p_odometer from xrmovi.vehicles
   where id=p_id and company_id=cid for update;
 end if;
 vid:=public.xrmovi_save_vehicle(cid,p_id,p_plate,p_brand,p_model,p_category,p_manufacture_year,p_model_year,p_odometer,p_unit,p_notes);
 update xrmovi.vehicles set driver_id=p_driver where company_id=cid and id=vid;
 return vid;
end $function$;

create or replace function public.xrmovi_my_companies()
returns jsonb language sql stable security definer set search_path = ''
as $function$
  select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'role',m.role,
    'plan',case when m.role = 'owner' then s.plan_code end,
    'status',case when m.role = 'owner' then s.status else commercial.access_state end,
    'trial_end',case when m.role = 'owner' then s.trial_end end,
    'vehicle_limit',case when m.role = 'owner' then p.vehicle_limit end,
    'seat_limit',case when m.role = 'owner' then p.seat_limit end,
    'logo_path',c.logo_path,'logo_url',c.logo_url) order by c.name,c.id),'[]'::jsonb)
  from xrmovi.memberships m join xrmovi.companies c on c.id = m.company_id
  join xrmovi.subscriptions s on s.company_id = c.id
  join xrmovi.plans p on p.code = s.plan_code
  join xrmovi.account_companies ac on ac.company_id = c.id
  cross join lateral xrmovi.billing_account_commercial_access(ac.account_id) commercial
  left join xrmovi.staff_members staff on (staff.company_id,staff.user_id) = (m.company_id,m.user_id)
  where m.user_id = auth.uid() and xrmovi.staff_credentials_ready(m.user_id)
    and (m.role = 'owner' or (staff.status = 'active' and xrmovi.tier_entitles(commercial.tier_code,'employees')));
$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_vehicle_status_update(cid uuid, vid uuid, p_status text, p_expected_status text DEFAULT NULL::text, p_reason text DEFAULT 'Alteração pelo cadastro'::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare old_status text; operator_id uuid;
begin
 operator_id := auth.uid();
 if operator_id is null then
   raise exception 'Autenticação necessária.' using errcode='42501';
 end if;
 if p_status is null or p_status not in ('Ativo','Manutenção','Inativo') then
  raise exception 'Situação inválida. Escolha Ativo, Manutenção ou Inativo.' using errcode='22023';
 end if;
 perform xrmovi.assert_registry_operation(cid,'vehicles','edit',vid,p_status <> 'Inativo');
 select v.status into old_status from xrmovi.vehicles v
 where v.company_id=cid and v.id=vid for update;
 if not found then raise exception 'Veículo não encontrado nesta empresa.' using errcode='22023';end if;
 if p_expected_status is not null and old_status is distinct from p_expected_status then
  raise exception 'O status foi atualizado em outra sessão. Atualize os dados antes de salvar.' using errcode='40001';
 end if;
 if old_status is distinct from p_status then
  update xrmovi.vehicles set status=p_status where company_id=cid and id=vid;
  insert into xrmovi.vehicle_status_history(company_id,vehicle_id,changed_by,old_status,new_status,reason)
  values(cid,vid,operator_id,old_status,p_status,left(coalesce(nullif(trim(p_reason),''),'Alteração pelo cadastro'),240));
 end if;
 return p_status;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_driver_save(cid uuid, p_id uuid, p_name text, p_phone text, p_cnh text, p_category text, p_expires date, p_active boolean, p_notes text, expected_revision integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare target xrmovi.drivers;did uuid;
begin
 if length(trim(coalesce(p_name,''))) not between 2 and 160 or length(coalesce(p_phone,''))>40 or length(coalesce(p_cnh,''))>30 or length(coalesce(p_notes,''))>1000 or coalesce(p_category,'') not in ('','A','B','AB','C','AC','D','AD','E','AE') or p_active is null then raise exception 'Dados do motorista inválidos.' using errcode='22023';end if;
 perform xrmovi.assert_registry_operation(cid,'drivers',case when p_id is null then 'create' else 'edit' end,p_id,p_active);
 if p_id is null then
  insert into xrmovi.drivers(company_id,name,phone,cnh_number,cnh_category,cnh_expires_on,active,notes) values(cid,trim(p_name),nullif(trim(p_phone),''),nullif(trim(p_cnh),''),nullif(p_category,''),p_expires,p_active,nullif(trim(p_notes),'')) returning id into did;
 else
  select * into target from xrmovi.drivers where company_id=cid and id=p_id for update;
  if not found then raise exception 'Motorista não encontrado.' using errcode='22023';end if;
  if expected_revision is null or expected_revision<>target.revision then raise exception 'Motorista alterado por outro usuário. Atualize os dados.' using errcode='40001';end if;
  update xrmovi.drivers set name=trim(p_name),phone=nullif(trim(p_phone),''),cnh_number=nullif(trim(p_cnh),''),cnh_category=nullif(p_category,''),cnh_expires_on=p_expires,active=p_active,notes=nullif(trim(p_notes),'') where id=p_id and company_id=cid returning id into did;
 end if;return did;
exception when unique_violation then raise exception 'Já existe um motorista com essa CNH nesta empresa.' using errcode='23505';
end $function$;
