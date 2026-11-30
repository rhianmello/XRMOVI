begin;

do $test$
declare
  free_features constant text[] := array[
    'companies', 'vehicles', 'drivers', 'owner_account', 'odometer_manual',
    'fuel_manual', 'maintenance_manual', 'oil_manual', 'expenses_manual',
    'fines_basic', 'history', 'basic_filters', 'dashboard_basic', 'basic_export',
    'pwa', 'account_management', 'account_security', 'data_recovery', 'privacy'
  ];
  pro_features constant text[] := array[
    'employees', 'additional_admins', 'custom_permissions', 'employee_presence',
    'contracts', 'advanced_filters', 'dashboard_management', 'advanced_indicators',
    'vehicle_ranking', 'cost_per_km', 'qr', 'driver_submissions',
    'submission_approval', 'attachments', 'documents', 'maintenance_alerts',
    'expiry_alerts', 'operational_notifications', 'pdf_reports', 'pdf_with_photos',
    'excel_management', 'financial_reports', 'audit_history', 'bulk_operations',
    'work_orders', 'operational_automations', 'company_branding',
    'fuel_quality', 'fleet_assistant'
  ];
  feature text;
  relation regclass;
  public_role text;
begin
  if not exists (
    select from xrmovi.entitlement_tiers
    where code = 'free' and company_limit = 1 and active_vehicle_limit = 3
      and active_driver_limit = 3 and employee_limit = 0 and owner_limit = 1
  ) then
    raise exception 'Free defaults do not match the specification';
  end if;

  if not exists (select from xrmovi.entitlement_tiers where code = 'pro') then
    raise exception 'Pro tier is missing';
  end if;

  foreach feature in array free_features loop
    if not xrmovi.tier_entitles('free', feature) or not xrmovi.tier_entitles('pro', feature) then
      raise exception 'Basic feature % is missing from Free or Pro', feature;
    end if;
  end loop;

  foreach feature in array pro_features loop
    if xrmovi.tier_entitles('free', feature) or not xrmovi.tier_entitles('pro', feature) then
      raise exception 'Professional feature % has the wrong entitlement', feature;
    end if;
  end loop;

  if xrmovi.tier_entitles('free', null) or xrmovi.tier_entitles(null, 'vehicles')
    or xrmovi.tier_entitles('unknown', 'vehicles') or xrmovi.tier_entitles('pro', 'unknown') then
    raise exception 'Null and unknown entitlements must be denied';
  end if;

  insert into xrmovi.entitlement_tiers (code, company_limit, active_vehicle_limit)
    values ('test_tier', 1, 20);
  insert into xrmovi.entitlement_features (code) values ('test_feature');
  insert into xrmovi.entitlement_tier_features (tier_code, feature_code)
    values ('test_tier', 'test_feature');

  if not xrmovi.tier_entitles('test_tier', 'test_feature') or
    xrmovi.tier_entitles('test_tier', 'vehicles') then
    raise exception 'New tiers must be configurable without implicit entitlements';
  end if;

  foreach relation in array array[
    'xrmovi.entitlement_tiers'::regclass,
    'xrmovi.entitlement_features'::regclass,
    'xrmovi.entitlement_tier_features'::regclass
  ] loop
    if not exists (select from pg_catalog.pg_class where oid = relation and relrowsecurity) then
      raise exception 'RLS is disabled on %', relation;
    end if;
    foreach public_role in array array['anon', 'authenticated'] loop
      if has_table_privilege(public_role, relation, 'select, insert, update, delete') then
        raise exception 'Unexpected browser role privilege on %', relation;
      end if;
    end loop;
  end loop;

  foreach public_role in array array['anon', 'authenticated'] loop
    if has_function_privilege(public_role, 'xrmovi.tier_entitles(text,text)', 'execute') then
      raise exception 'Unexpected browser role execution grant';
    end if;
  end loop;
end;
$test$;

rollback;
