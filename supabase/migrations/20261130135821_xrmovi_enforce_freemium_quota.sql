create or replace function xrmovi.lock_company_account(p_company uuid)
returns uuid
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  billing_id uuid;
begin
  select a.id into billing_id from xrmovi.billing_accounts a
    join xrmovi.account_companies ac on ac.account_id = a.id
  where ac.company_id = p_company for update of a;
  if not found then
    raise exception 'Conta de assinatura não localizada.' using errcode = '23514';
  end if;
  return billing_id;
end;
$function$;

revoke all on function xrmovi.lock_company_account(uuid) from public, anon, authenticated, service_role;

-- All additions and activations are serialized by billing account. The hosted
-- Data API and application transactions use READ COMMITTED.
create or replace function xrmovi.enforce_account_quota()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  billing_id uuid;
  owner_id uuid;
  limits record;
  is_free boolean;
  selection xrmovi.free_capacity_selections%rowtype;
  has_selection boolean := false;
  used bigint;
  cap integer;
  resource text;
begin
  if tg_op = 'UPDATE' and old.company_id is distinct from new.company_id then
    raise exception 'A empresa vinculada ao registro não pode ser alterada.' using errcode = '23514';
  end if;
  if tg_op = 'UPDATE' then
    case tg_table_name
      when 'account_companies' then
        if old.account_id is distinct from new.account_id then
          raise exception 'A conta vinculada à empresa não pode ser alterada.' using errcode = '23514';
        end if;
        return new;
      when 'memberships' then
        if old.user_id is distinct from new.user_id then
          raise exception 'O usuário vinculado não pode ser alterado.' using errcode = '23514';
        end if;
      when 'contracts' then return new;
      else null;
    end case;
  end if;

  if tg_table_name = 'account_companies' then
    billing_id := new.account_id;
    perform 1 from xrmovi.billing_accounts a where a.id = billing_id for update;
  else
    billing_id := xrmovi.lock_company_account(new.company_id);
  end if;

  select * into strict limits from xrmovi.billing_account_commercial_access(billing_id);
  if limits.access_state = 'blocked' or limits.tier_code is null then
    raise exception 'Acesso empresarial bloqueado.' using errcode = '42501';
  end if;
  is_free := limits.tier_code = 'free';

  if is_free and tg_table_name in ('vehicles', 'drivers') then
    select * into selection from xrmovi.free_capacity_selections s where s.account_id = billing_id;
    has_selection := found;
    if (has_selection and selection.company_id <> new.company_id)
      or (not has_selection and (select count(*) from xrmovi.account_companies ac
        where ac.account_id = billing_id) > limits.company_limit) then
      raise exception 'Selecione a empresa ativa antes de alterar a frota no plano Free.' using errcode = '23514';
    end if;
  end if;

  case tg_table_name
    when 'account_companies' then
      resource := 'empresas';
      cap := limits.company_limit;
      select count(*) into used from xrmovi.account_companies ac where ac.account_id = billing_id;

    when 'memberships' then
      if is_free then
        select a.owner_id into strict owner_id from xrmovi.billing_accounts a where a.id = billing_id;
        if new.user_id <> owner_id or new.role is distinct from 'owner' then
          raise exception 'Usuários adicionais exigem o plano Pro.' using errcode = '42501';
        end if;
        return new;
      end if;

      resource := 'usuários';
      cap := limits.seat_limit;
      if cap is null or exists (
        select 1 from xrmovi.memberships m join xrmovi.account_companies ac on ac.company_id = m.company_id
        where ac.account_id = billing_id and m.user_id = new.user_id
      ) then
        return new;
      end if;
      select count(distinct m.user_id) into used
        from xrmovi.memberships m join xrmovi.account_companies ac on ac.company_id = m.company_id
        where ac.account_id = billing_id;

    when 'contracts' then
      if not xrmovi.tier_entitles(limits.tier_code, 'contracts') then
        raise exception 'Contratos exigem o plano Pro.' using errcode = '42501';
      end if;
      resource := 'contratos';
      cap := limits.contract_limit;
      select count(*) into used from xrmovi.contracts c
        join xrmovi.account_companies ac on ac.company_id = c.company_id where ac.account_id = billing_id;

    when 'vehicles' then
      resource := 'veículos';
      cap := limits.active_vehicle_limit;
      if is_free then
        if tg_op = 'UPDATE' and old.status <> 'Inativo' and has_selection then
          if not (new.id = any(selection.vehicle_ids)) then
            raise exception 'Este veículo está disponível somente para consulta.' using errcode = '42501';
          end if;
          if new.status = 'Inativo' then
            update xrmovi.free_capacity_selections s set vehicle_ids = array_remove(s.vehicle_ids, new.id)
              where s.account_id = billing_id;
          end if;
        end if;
        if new.status = 'Inativo' or (tg_op = 'UPDATE' and old.status <> 'Inativo') then
          return new;
        end if;
        select count(*) into used from xrmovi.vehicles v
          join xrmovi.account_companies ac on ac.company_id = v.company_id
          where ac.account_id = billing_id and v.status <> 'Inativo'
            and (not has_selection or v.id = any(selection.vehicle_ids));
      else
        if tg_op = 'UPDATE' or cap is null then return new; end if;
        -- Existing Pro obligations counted every stored vehicle.
        select count(*) into used from xrmovi.vehicles v
          join xrmovi.account_companies ac on ac.company_id = v.company_id where ac.account_id = billing_id;
      end if;

    when 'drivers' then
      resource := 'motoristas';
      cap := limits.active_driver_limit;
      if tg_op = 'UPDATE' and old.active and has_selection then
        if not (new.id = any(selection.driver_ids)) then
          raise exception 'Este motorista está disponível somente para consulta.' using errcode = '42501';
        end if;
        if not new.active then
          update xrmovi.free_capacity_selections s set driver_ids = array_remove(s.driver_ids, new.id)
            where s.account_id = billing_id;
        end if;
      end if;
      if not new.active or (tg_op = 'UPDATE' and old.active) or cap is null then
        return new;
      end if;
      select count(*) into used from xrmovi.drivers d
        join xrmovi.account_companies ac on ac.company_id = d.company_id
        where ac.account_id = billing_id and d.active
          and (not has_selection or d.id = any(selection.driver_ids));

    else
      raise exception 'Recurso sem regra de capacidade.' using errcode = '23514';
  end case;

  if cap is not null and used >= cap then
    raise exception 'Limite de % atingido (%). Amplie o plano ou libere uma vaga.', resource, cap
      using errcode = '23514';
  end if;

  if has_selection and tg_table_name = 'vehicles' then
    update xrmovi.free_capacity_selections s set vehicle_ids = array(
      select v.id from xrmovi.vehicles v
        where v.company_id = new.company_id and v.status <> 'Inativo' and v.id = any(selection.vehicle_ids)
      union select new.id order by id
    ) where s.account_id = billing_id;
  elsif has_selection and tg_table_name = 'drivers' then
    update xrmovi.free_capacity_selections s set driver_ids = array(
      select d.id from xrmovi.drivers d
        where d.company_id = new.company_id and d.active and d.id = any(selection.driver_ids)
      union select new.id order by id
    ) where s.account_id = billing_id;
  end if;

  return new;
end;
$function$;

drop trigger if exists xrmovi_quota_companies on xrmovi.account_companies;
create trigger xrmovi_quota_companies before insert or update of account_id, company_id on xrmovi.account_companies
  for each row execute function xrmovi.enforce_account_quota();

drop trigger if exists xrmovi_quota_members on xrmovi.memberships;
create trigger xrmovi_quota_members before insert or update of company_id, user_id, role on xrmovi.memberships
  for each row execute function xrmovi.enforce_account_quota();

drop trigger if exists xrmovi_quota_contracts on xrmovi.contracts;
create trigger xrmovi_quota_contracts before insert or update of company_id on xrmovi.contracts
  for each row execute function xrmovi.enforce_account_quota();

drop trigger if exists xrmovi_quota_vehicles on xrmovi.vehicles;
create trigger xrmovi_quota_vehicles before insert or update of status, company_id on xrmovi.vehicles
  for each row execute function xrmovi.enforce_account_quota();

drop trigger if exists xrmovi_quota_drivers on xrmovi.drivers;
create trigger xrmovi_quota_drivers before insert or update of active, company_id on xrmovi.drivers
  for each row execute function xrmovi.enforce_account_quota();

-- Use the billing-account lock before operational row locks on every registry write.
CREATE OR REPLACE FUNCTION public.xrmovi_add_vehicle(cid uuid, p_plate text, p_model text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare vid uuid;
begin
 if not exists(select 1 from xrmovi.memberships where company_id=cid and user_id=(select auth.uid()) and role in ('owner','manager')) then raise exception 'Not authorized';end if;
 perform xrmovi.lock_company_account(cid);
 perform public.xrmovi_assert_company_access(cid);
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
if not exists(select 1 from xrmovi.memberships where company_id=cid and user_id=(select auth.uid()) and role in ('owner','manager')) then raise exception 'Not authorized'; end if;
 perform xrmovi.lock_company_account(cid);
 perform public.xrmovi_assert_company_access(cid);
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
 if not exists(select 1 from xrmovi.memberships where company_id=cid and user_id=(select auth.uid()) and role in ('owner','manager')) then raise exception 'Not authorized' using errcode='42501';end if;
 perform xrmovi.lock_company_account(cid);
 perform public.xrmovi_assert_company_access(cid);
 if p_id is not null then select driver_id into previous_driver from xrmovi.vehicles where id=p_id and company_id=cid for update;if not found then raise exception 'Vehicle not found';end if;end if;
 if p_driver is not null then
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
 if not exists (
  select 1 from xrmovi.memberships
  where company_id=cid and user_id=operator_id and role in ('owner','manager')
 ) then raise exception 'Somente proprietários e gestores podem alterar o status.' using errcode='42501';end if;
 if p_status is null or p_status not in ('Ativo','Manutenção','Inativo') then
  raise exception 'Situação inválida. Escolha Ativo, Manutenção ou Inativo.' using errcode='22023';
 end if;
 perform xrmovi.lock_company_account(cid);
 perform public.xrmovi_assert_company_access(cid);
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
 if not exists(select 1 from xrmovi.memberships where company_id=cid and user_id=(select auth.uid()) and role in ('owner','manager')) then raise exception 'Not authorized' using errcode='42501';end if;
 if length(trim(coalesce(p_name,''))) not between 2 and 160 or length(coalesce(p_phone,''))>40 or length(coalesce(p_cnh,''))>30 or length(coalesce(p_notes,''))>1000 or coalesce(p_category,'') not in ('','A','B','AB','C','AC','D','AD','E','AE') or p_active is null then raise exception 'Dados do motorista inválidos.' using errcode='22023';end if;
 perform xrmovi.lock_company_account(cid);
 perform public.xrmovi_assert_company_access(cid);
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
