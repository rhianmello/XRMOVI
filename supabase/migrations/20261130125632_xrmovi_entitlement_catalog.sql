-- Entitlements describe product access. xrmovi.plans remains the catalog used
-- to price and settle existing and future payment obligations.
create table if not exists xrmovi.entitlement_tiers (
  code text primary key,
  company_limit integer check (company_limit > 0),
  active_vehicle_limit integer check (active_vehicle_limit > 0),
  active_driver_limit integer check (active_driver_limit > 0),
  employee_limit integer check (employee_limit >= 0),
  owner_limit integer not null check (owner_limit > 0) default 1
);

comment on table xrmovi.entitlement_tiers is
  'Product tiers. A null limit delegates capacity to the subscription or means no tier-level cap.';

create table if not exists xrmovi.entitlement_features (
  code text primary key
);

create table if not exists xrmovi.entitlement_tier_features (
  tier_code text not null references xrmovi.entitlement_tiers (code),
  feature_code text not null references xrmovi.entitlement_features (code),
  primary key (tier_code, feature_code)
);

alter table xrmovi.entitlement_tiers enable row level security;
alter table xrmovi.entitlement_features enable row level security;
alter table xrmovi.entitlement_tier_features enable row level security;

revoke all on table xrmovi.entitlement_tiers, xrmovi.entitlement_features,
  xrmovi.entitlement_tier_features from public, anon, authenticated;

insert into xrmovi.entitlement_tiers
  (code, company_limit, active_vehicle_limit, active_driver_limit, employee_limit)
values
  ('free', 1, 3, 3, 0),
  ('pro', null, null, null, null)
on conflict (code) do nothing;

with feature_matrix (feature_code, available_on_free) as (
  values
    ('companies', true),
    ('vehicles', true),
    ('drivers', true),
    ('owner_account', true),
    ('odometer_manual', true),
    ('fuel_manual', true),
    ('maintenance_manual', true),
    ('oil_manual', true),
    ('expenses_manual', true),
    ('fines_basic', true),
    ('history', true),
    ('basic_filters', true),
    ('dashboard_basic', true),
    ('basic_export', true),
    ('pwa', true),
    ('account_management', true),
    ('account_security', true),
    ('data_recovery', true),
    ('privacy', true),
    ('employees', false),
    ('additional_admins', false),
    ('custom_permissions', false),
    ('employee_presence', false),
    ('contracts', false),
    ('advanced_filters', false),
    ('dashboard_management', false),
    ('advanced_indicators', false),
    ('vehicle_ranking', false),
    ('cost_per_km', false),
    ('qr', false),
    ('driver_submissions', false),
    ('submission_approval', false),
    ('attachments', false),
    ('documents', false),
    ('maintenance_alerts', false),
    ('expiry_alerts', false),
    ('operational_notifications', false),
    ('pdf_reports', false),
    ('pdf_with_photos', false),
    ('excel_management', false),
    ('financial_reports', false),
    ('audit_history', false),
    ('bulk_operations', false),
    ('work_orders', false),
    ('operational_automations', false),
    ('company_branding', false),
    ('fuel_quality', false),
    ('fleet_assistant', false)
), inserted_features as (
  insert into xrmovi.entitlement_features (code)
  select feature_code from feature_matrix
  on conflict (code) do nothing
  returning code
), available_features as (
  select code from inserted_features
  union all
  select code from xrmovi.entitlement_features
)
insert into xrmovi.entitlement_tier_features (tier_code, feature_code)
select tiers.code, matrix.feature_code
from feature_matrix matrix
join available_features features on features.code = matrix.feature_code
cross join (values ('free'), ('pro')) tiers (code)
where tiers.code = 'pro' or matrix.available_on_free
on conflict (tier_code, feature_code) do nothing;

create or replace function xrmovi.tier_entitles(p_tier text, p_feature text)
returns boolean
language sql
stable
security invoker
set search_path = ''
as $function$
  select exists (
    select 1 from xrmovi.entitlement_tier_features
    where tier_code = p_tier and feature_code = p_feature
  );
$function$;

revoke all on function xrmovi.tier_entitles(text, text) from public, anon, authenticated;
