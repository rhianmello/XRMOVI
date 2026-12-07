-- Synthetic schema fixture for the disposable Supabase runtime. No production rows or secrets.

create schema xrmovi;

revoke all on schema xrmovi from public,anon,authenticated,service_role;

-- Fixture isolado. PostgreSQL 17.6 em produção, catálogo XRMOVI de 30/11/2026.
-- Executar somente em instância descartável após 00-auth-fixture.sql.

CREATE TABLE "public"."xrmovi_billing_launch_control" (
  id smallint DEFAULT 1 NOT NULL,
  public_enabled boolean DEFAULT false NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."account_commercial_label_audit" (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  account_id uuid NOT NULL,
  previous_classification text NOT NULL,
  classification text NOT NULL,
  reason text NOT NULL,
  actor_id uuid NOT NULL,
  changed_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."account_commercial_labels" (
  account_id uuid NOT NULL,
  classification text NOT NULL,
  reason text NOT NULL,
  classified_by uuid NOT NULL,
  changed_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."account_companies" (
  account_id uuid NOT NULL,
  company_id uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."admin_audit" (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  actor_id uuid NOT NULL,
  company_id uuid,
  action text NOT NULL,
  details jsonb DEFAULT '{}'::jsonb NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."billing_accounts" (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  owner_id uuid NOT NULL,
  plan_code text NOT NULL,
  status text DEFAULT 'trial'::text NOT NULL,
  trial_end timestamp with time zone,
  paid_through timestamp with time zone,
  provider text,
  provider_subscription_id text,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  trial_started_at timestamp with time zone,
  trial_used_at timestamp with time zone
);

CREATE TABLE "xrmovi"."billing_cancellations" (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  account_id uuid NOT NULL,
  provider_subscription_id text NOT NULL,
  canceled_by uuid NOT NULL,
  channel text NOT NULL,
  reason text NOT NULL,
  canceled_at timestamp with time zone DEFAULT now() NOT NULL,
  paid_through timestamp with time zone,
  provider_status text DEFAULT 'canceled'::text NOT NULL
);

CREATE TABLE "xrmovi"."billing_checkout_intents" (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  account_id uuid NOT NULL,
  plan_code text NOT NULL,
  requested_by uuid NOT NULL,
  amount_brl numeric(10,2) NOT NULL,
  provider text DEFAULT 'mercadopago'::text NOT NULL,
  provider_subscription_id text,
  status text DEFAULT 'created'::text NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."billing_ledger" (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  account_id uuid NOT NULL,
  checkout_id uuid NOT NULL,
  provider text NOT NULL,
  event_id text NOT NULL,
  provider_payment_id text,
  amount_brl numeric(10,2) NOT NULL,
  confirmed_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."billing_pilot_testers" (
  user_id uuid NOT NULL,
  added_at timestamp with time zone DEFAULT now() NOT NULL,
  purpose text DEFAULT 'Initial billing validation'::text NOT NULL
);

CREATE TABLE "xrmovi"."ceo_admins" (
  user_id uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."client_access" (
  account_id uuid NOT NULL,
  blocked boolean DEFAULT false NOT NULL,
  reason text,
  changed_by uuid,
  changed_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."companies" (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  name text NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  logo_path text,
  trade_name text,
  legal_name text,
  cnpj text,
  contact_email text,
  phone text,
  address text,
  report_color text DEFAULT '#123E53'::text,
  logo_url text
);

CREATE TABLE "xrmovi"."contracts" (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  company_id uuid NOT NULL,
  name text NOT NULL,
  client_name text,
  contract_code text,
  active boolean DEFAULT true NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."drivers" (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  company_id uuid NOT NULL,
  name text NOT NULL,
  phone text,
  cnh_number text,
  cnh_category text,
  cnh_expires_on date,
  active boolean DEFAULT true NOT NULL,
  notes text,
  revision integer DEFAULT 0 NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."manual_access_grants" (
  account_id uuid NOT NULL,
  valid_until timestamp with time zone NOT NULL,
  reason text NOT NULL,
  granted_by uuid NOT NULL,
  granted_at timestamp with time zone DEFAULT now() NOT NULL,
  revoked_at timestamp with time zone,
  revoked_by uuid
);

CREATE TABLE "xrmovi"."memberships" (
  company_id uuid NOT NULL,
  user_id uuid NOT NULL,
  role text NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."payment_events" (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  company_id uuid NOT NULL,
  provider text NOT NULL,
  event_id text NOT NULL,
  payment_id text,
  status text NOT NULL,
  amount_brl numeric(12,2),
  created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."pix_payment_intents" (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  account_id uuid NOT NULL,
  company_id uuid NOT NULL,
  plan_code text NOT NULL,
  amount_brl numeric(12,2) NOT NULL,
  status text DEFAULT 'created'::text NOT NULL,
  provider_payment_id text,
  expires_at timestamp with time zone DEFAULT now() + '00:30:00'::interval NOT NULL,
  paid_at timestamp with time zone,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."plan_requests" (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  company_id uuid NOT NULL,
  requested_plan text NOT NULL,
  status text DEFAULT 'awaiting_checkout'::text NOT NULL,
  requested_by uuid NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."plans" (
  code text NOT NULL,
  title text NOT NULL,
  vehicle_limit integer,
  seat_limit integer,
  monthly_brl numeric(10,2),
  active boolean DEFAULT true NOT NULL,
  company_limit integer,
  contract_limit integer
);

CREATE TABLE "xrmovi"."platform_admins" (
  user_id uuid NOT NULL,
  granted_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."registry_changes" (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  company_id uuid NOT NULL,
  entity text NOT NULL,
  record_id uuid NOT NULL,
  actor_id uuid,
  changed_at timestamp with time zone DEFAULT now() NOT NULL,
  before_data jsonb,
  after_data jsonb NOT NULL
);

CREATE TABLE "xrmovi"."subscriptions" (
  company_id uuid NOT NULL,
  plan_code text NOT NULL,
  status text DEFAULT 'pending'::text NOT NULL,
  trial_end timestamp with time zone,
  paid_through timestamp with time zone,
  provider_subscription_id text,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."user_presence" (
  user_id uuid NOT NULL,
  last_seen_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."vehicle_mileage_rules" (
  company_id uuid NOT NULL,
  vehicle_id uuid NOT NULL,
  oil_interval_km numeric(12,1),
  oil_next_due_km numeric(12,1),
  oil_last_change_km numeric(12,1),
  oil_type text,
  warn_before_km numeric(12,1) DEFAULT 500 NOT NULL,
  weekly_max_km numeric(12,1) DEFAULT 2500 NOT NULL,
  qr_token uuid DEFAULT gen_random_uuid() NOT NULL,
  last_meter_at timestamp with time zone,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."vehicle_status_history" (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  company_id uuid NOT NULL,
  vehicle_id uuid NOT NULL,
  changed_by uuid NOT NULL,
  old_status text NOT NULL,
  new_status text NOT NULL,
  reason text DEFAULT 'Alteração pelo cadastro'::text NOT NULL,
  changed_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE "xrmovi"."vehicles" (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  company_id uuid NOT NULL,
  plate text NOT NULL,
  model text NOT NULL,
  status text DEFAULT 'Ativo'::text NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  brand text,
  category text DEFAULT 'Leve'::text NOT NULL,
  manufacture_year integer,
  model_year integer,
  odometer_value numeric(14,1) DEFAULT 0 NOT NULL,
  unit_name text,
  notes text,
  contract_id uuid,
  driver_id uuid
);

ALTER TABLE "public"."xrmovi_billing_launch_control" ADD CONSTRAINT "xrmovi_billing_launch_control_id_check" CHECK (id = 1);
ALTER TABLE "public"."xrmovi_billing_launch_control" ADD CONSTRAINT "xrmovi_billing_launch_control_pkey" PRIMARY KEY (id);
ALTER TABLE "xrmovi"."account_commercial_label_audit" ADD CONSTRAINT "account_commercial_label_audit_classification_check" CHECK (classification = ANY (ARRAY['external'::text, 'internal'::text, 'homologation'::text, 'unclassified'::text]));
ALTER TABLE "xrmovi"."account_commercial_label_audit" ADD CONSTRAINT "account_commercial_label_audit_pkey" PRIMARY KEY (id);
ALTER TABLE "xrmovi"."account_commercial_labels" ADD CONSTRAINT "account_commercial_labels_classification_check" CHECK (classification = ANY (ARRAY['external'::text, 'internal'::text, 'homologation'::text, 'unclassified'::text]));
ALTER TABLE "xrmovi"."account_commercial_labels" ADD CONSTRAINT "account_commercial_labels_pkey" PRIMARY KEY (account_id);
ALTER TABLE "xrmovi"."account_commercial_labels" ADD CONSTRAINT "account_commercial_labels_reason_check" CHECK (char_length(btrim(reason)) >= 10 AND char_length(btrim(reason)) <= 500);
ALTER TABLE "xrmovi"."account_companies" ADD CONSTRAINT "account_companies_company_id_key" UNIQUE (company_id);
ALTER TABLE "xrmovi"."account_companies" ADD CONSTRAINT "account_companies_pkey" PRIMARY KEY (account_id, company_id);
ALTER TABLE "xrmovi"."admin_audit" ADD CONSTRAINT "admin_audit_pkey" PRIMARY KEY (id);
ALTER TABLE "xrmovi"."billing_accounts" ADD CONSTRAINT "billing_accounts_pkey" PRIMARY KEY (id);
ALTER TABLE "xrmovi"."billing_accounts" ADD CONSTRAINT "billing_accounts_status_check" CHECK (status = ANY (ARRAY['trial'::text, 'pending'::text, 'active'::text, 'past_due'::text, 'paused'::text, 'canceled'::text]));
ALTER TABLE "xrmovi"."billing_cancellations" ADD CONSTRAINT "billing_cancellations_channel_check" CHECK (channel = ANY (ARRAY['customer'::text, 'administrator'::text]));
ALTER TABLE "xrmovi"."billing_cancellations" ADD CONSTRAINT "billing_cancellations_pkey" PRIMARY KEY (id);
ALTER TABLE "xrmovi"."billing_cancellations" ADD CONSTRAINT "billing_cancellations_provider_subscription_id_key" UNIQUE (provider_subscription_id);
ALTER TABLE "xrmovi"."billing_checkout_intents" ADD CONSTRAINT "billing_checkout_intents_amount_brl_check" CHECK (amount_brl > 0::numeric);
ALTER TABLE "xrmovi"."billing_checkout_intents" ADD CONSTRAINT "billing_checkout_intents_pkey" PRIMARY KEY (id);
ALTER TABLE "xrmovi"."billing_checkout_intents" ADD CONSTRAINT "billing_checkout_intents_provider_subscription_id_key" UNIQUE (provider_subscription_id);
ALTER TABLE "xrmovi"."billing_checkout_intents" ADD CONSTRAINT "billing_checkout_intents_status_check" CHECK (status = ANY (ARRAY['created'::text, 'pending'::text, 'paid'::text, 'failed'::text, 'canceled'::text]));
ALTER TABLE "xrmovi"."billing_ledger" ADD CONSTRAINT "billing_ledger_pkey" PRIMARY KEY (id);
ALTER TABLE "xrmovi"."billing_ledger" ADD CONSTRAINT "billing_ledger_provider_event_id_key" UNIQUE (provider, event_id);
ALTER TABLE "xrmovi"."billing_pilot_testers" ADD CONSTRAINT "billing_pilot_testers_pkey" PRIMARY KEY (user_id);
ALTER TABLE "xrmovi"."ceo_admins" ADD CONSTRAINT "ceo_admins_pkey" PRIMARY KEY (user_id);
ALTER TABLE "xrmovi"."client_access" ADD CONSTRAINT "client_access_pkey" PRIMARY KEY (account_id);
ALTER TABLE "xrmovi"."companies" ADD CONSTRAINT "companies_name_check" CHECK (length(TRIM(BOTH FROM name)) >= 2 AND length(TRIM(BOTH FROM name)) <= 160);
ALTER TABLE "xrmovi"."companies" ADD CONSTRAINT "companies_pkey" PRIMARY KEY (id);
ALTER TABLE "xrmovi"."contracts" ADD CONSTRAINT "contracts_company_id_name_key" UNIQUE (company_id, name);
ALTER TABLE "xrmovi"."contracts" ADD CONSTRAINT "contracts_name_check" CHECK (length(TRIM(BOTH FROM name)) >= 2 AND length(TRIM(BOTH FROM name)) <= 160);
ALTER TABLE "xrmovi"."contracts" ADD CONSTRAINT "contracts_pkey" PRIMARY KEY (id);
ALTER TABLE "xrmovi"."drivers" ADD CONSTRAINT "drivers_company_id_id_key" UNIQUE (company_id, id);
ALTER TABLE "xrmovi"."drivers" ADD CONSTRAINT "drivers_name_check" CHECK (length(TRIM(BOTH FROM name)) >= 2 AND length(TRIM(BOTH FROM name)) <= 160);
ALTER TABLE "xrmovi"."drivers" ADD CONSTRAINT "drivers_pkey" PRIMARY KEY (id);
ALTER TABLE "xrmovi"."manual_access_grants" ADD CONSTRAINT "manual_access_grants_pkey" PRIMARY KEY (account_id);
ALTER TABLE "xrmovi"."manual_access_grants" ADD CONSTRAINT "manual_access_grants_reason_check" CHECK (char_length(btrim(reason)) >= 10 AND char_length(btrim(reason)) <= 500);
ALTER TABLE "xrmovi"."memberships" ADD CONSTRAINT "memberships_pkey" PRIMARY KEY (company_id, user_id);
ALTER TABLE "xrmovi"."memberships" ADD CONSTRAINT "memberships_role_check" CHECK (role = ANY (ARRAY['owner'::text, 'manager'::text, 'driver'::text]));
ALTER TABLE "xrmovi"."payment_events" ADD CONSTRAINT "payment_events_pkey" PRIMARY KEY (id);
ALTER TABLE "xrmovi"."payment_events" ADD CONSTRAINT "payment_events_provider_event_id_key" UNIQUE (provider, event_id);
ALTER TABLE "xrmovi"."pix_payment_intents" ADD CONSTRAINT "pix_payment_intents_amount_brl_check" CHECK (amount_brl > 0::numeric);
ALTER TABLE "xrmovi"."pix_payment_intents" ADD CONSTRAINT "pix_payment_intents_pkey" PRIMARY KEY (id);
ALTER TABLE "xrmovi"."pix_payment_intents" ADD CONSTRAINT "pix_payment_intents_provider_payment_id_key" UNIQUE (provider_payment_id);
ALTER TABLE "xrmovi"."pix_payment_intents" ADD CONSTRAINT "pix_payment_intents_status_check" CHECK (status = ANY (ARRAY['created'::text, 'pending'::text, 'paid'::text, 'expired'::text, 'failed'::text, 'refunded'::text, 'charged_back'::text]));
ALTER TABLE "xrmovi"."plan_requests" ADD CONSTRAINT "plan_requests_pkey" PRIMARY KEY (id);
ALTER TABLE "xrmovi"."plan_requests" ADD CONSTRAINT "plan_requests_status_check" CHECK (status = ANY (ARRAY['awaiting_checkout'::text, 'paid'::text, 'canceled'::text]));
ALTER TABLE "xrmovi"."plans" ADD CONSTRAINT "plans_pkey" PRIMARY KEY (code);
ALTER TABLE "xrmovi"."plans" ADD CONSTRAINT "valid_limits" CHECK ((vehicle_limit IS NULL OR vehicle_limit > 0) AND (seat_limit IS NULL OR seat_limit > 0));
ALTER TABLE "xrmovi"."platform_admins" ADD CONSTRAINT "platform_admins_pkey" PRIMARY KEY (user_id);
ALTER TABLE "xrmovi"."registry_changes" ADD CONSTRAINT "registry_changes_pkey" PRIMARY KEY (id);
ALTER TABLE "xrmovi"."subscriptions" ADD CONSTRAINT "subscriptions_pkey" PRIMARY KEY (company_id);
ALTER TABLE "xrmovi"."subscriptions" ADD CONSTRAINT "subscriptions_status_check" CHECK (status = ANY (ARRAY['trial'::text, 'pending'::text, 'active'::text, 'past_due'::text, 'paused'::text, 'canceled'::text]));
ALTER TABLE "xrmovi"."user_presence" ADD CONSTRAINT "user_presence_pkey" PRIMARY KEY (user_id);
ALTER TABLE "xrmovi"."vehicle_mileage_rules" ADD CONSTRAINT "vehicle_mileage_rules_oil_interval_km_check" CHECK (oil_interval_km > 0::numeric AND oil_interval_km <= 1000000::numeric);
ALTER TABLE "xrmovi"."vehicle_mileage_rules" ADD CONSTRAINT "vehicle_mileage_rules_oil_last_change_km_check" CHECK (oil_last_change_km >= 0::numeric);
ALTER TABLE "xrmovi"."vehicle_mileage_rules" ADD CONSTRAINT "vehicle_mileage_rules_oil_next_due_km_check" CHECK (oil_next_due_km >= 0::numeric);
ALTER TABLE "xrmovi"."vehicle_mileage_rules" ADD CONSTRAINT "vehicle_mileage_rules_pkey" PRIMARY KEY (vehicle_id);
ALTER TABLE "xrmovi"."vehicle_mileage_rules" ADD CONSTRAINT "vehicle_mileage_rules_qr_token_key" UNIQUE (qr_token);
ALTER TABLE "xrmovi"."vehicle_mileage_rules" ADD CONSTRAINT "vehicle_mileage_rules_warn_before_km_check" CHECK (warn_before_km >= 0::numeric AND warn_before_km <= 100000::numeric);
ALTER TABLE "xrmovi"."vehicle_mileage_rules" ADD CONSTRAINT "vehicle_mileage_rules_weekly_max_km_check" CHECK (weekly_max_km >= 100::numeric AND weekly_max_km <= 100000::numeric);
ALTER TABLE "xrmovi"."vehicle_status_history" ADD CONSTRAINT "vehicle_status_history_pkey" PRIMARY KEY (id);
ALTER TABLE "xrmovi"."vehicles" ADD CONSTRAINT "vehicles_company_id_plate_key" UNIQUE (company_id, plate);
ALTER TABLE "xrmovi"."vehicles" ADD CONSTRAINT "vehicles_pkey" PRIMARY KEY (id);
ALTER TABLE "xrmovi"."vehicles" ADD CONSTRAINT "xrmovi_years_valid" CHECK ((manufacture_year IS NULL OR manufacture_year >= 1950 AND manufacture_year <= 2100) AND (model_year IS NULL OR model_year >= 1950 AND model_year <= 2100) AND odometer_value >= 0::numeric);

ALTER TABLE "xrmovi"."account_commercial_label_audit" ADD CONSTRAINT "account_commercial_label_audit_account_id_fkey" FOREIGN KEY (account_id) REFERENCES xrmovi.billing_accounts(id) ON DELETE RESTRICT;
ALTER TABLE "xrmovi"."account_commercial_label_audit" ADD CONSTRAINT "account_commercial_label_audit_actor_id_fkey" FOREIGN KEY (actor_id) REFERENCES auth.users(id) ON DELETE RESTRICT;
ALTER TABLE "xrmovi"."account_commercial_labels" ADD CONSTRAINT "account_commercial_labels_account_id_fkey" FOREIGN KEY (account_id) REFERENCES xrmovi.billing_accounts(id) ON DELETE RESTRICT;
ALTER TABLE "xrmovi"."account_commercial_labels" ADD CONSTRAINT "account_commercial_labels_classified_by_fkey" FOREIGN KEY (classified_by) REFERENCES auth.users(id) ON DELETE RESTRICT;
ALTER TABLE "xrmovi"."account_companies" ADD CONSTRAINT "account_companies_account_id_fkey" FOREIGN KEY (account_id) REFERENCES xrmovi.billing_accounts(id);
ALTER TABLE "xrmovi"."account_companies" ADD CONSTRAINT "account_companies_company_id_fkey" FOREIGN KEY (company_id) REFERENCES xrmovi.companies(id);
ALTER TABLE "xrmovi"."admin_audit" ADD CONSTRAINT "admin_audit_actor_id_fkey" FOREIGN KEY (actor_id) REFERENCES auth.users(id);
ALTER TABLE "xrmovi"."admin_audit" ADD CONSTRAINT "admin_audit_company_id_fkey" FOREIGN KEY (company_id) REFERENCES xrmovi.companies(id);
ALTER TABLE "xrmovi"."billing_accounts" ADD CONSTRAINT "billing_accounts_owner_id_fkey" FOREIGN KEY (owner_id) REFERENCES auth.users(id);
ALTER TABLE "xrmovi"."billing_accounts" ADD CONSTRAINT "billing_accounts_plan_code_fkey" FOREIGN KEY (plan_code) REFERENCES xrmovi.plans(code);
ALTER TABLE "xrmovi"."billing_cancellations" ADD CONSTRAINT "billing_cancellations_account_id_fkey" FOREIGN KEY (account_id) REFERENCES xrmovi.billing_accounts(id);
ALTER TABLE "xrmovi"."billing_checkout_intents" ADD CONSTRAINT "billing_checkout_intents_account_id_fkey" FOREIGN KEY (account_id) REFERENCES xrmovi.billing_accounts(id);
ALTER TABLE "xrmovi"."billing_checkout_intents" ADD CONSTRAINT "billing_checkout_intents_plan_code_fkey" FOREIGN KEY (plan_code) REFERENCES xrmovi.plans(code);
ALTER TABLE "xrmovi"."billing_checkout_intents" ADD CONSTRAINT "billing_checkout_intents_requested_by_fkey" FOREIGN KEY (requested_by) REFERENCES auth.users(id);
ALTER TABLE "xrmovi"."billing_ledger" ADD CONSTRAINT "billing_ledger_account_id_fkey" FOREIGN KEY (account_id) REFERENCES xrmovi.billing_accounts(id);
ALTER TABLE "xrmovi"."billing_ledger" ADD CONSTRAINT "billing_ledger_checkout_id_fkey" FOREIGN KEY (checkout_id) REFERENCES xrmovi.billing_checkout_intents(id);
ALTER TABLE "xrmovi"."billing_pilot_testers" ADD CONSTRAINT "billing_pilot_testers_user_id_fkey" FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE "xrmovi"."ceo_admins" ADD CONSTRAINT "ceo_admins_user_id_fkey" FOREIGN KEY (user_id) REFERENCES auth.users(id);
ALTER TABLE "xrmovi"."client_access" ADD CONSTRAINT "client_access_account_id_fkey" FOREIGN KEY (account_id) REFERENCES xrmovi.billing_accounts(id) ON DELETE CASCADE;
ALTER TABLE "xrmovi"."client_access" ADD CONSTRAINT "client_access_changed_by_fkey" FOREIGN KEY (changed_by) REFERENCES auth.users(id);
ALTER TABLE "xrmovi"."contracts" ADD CONSTRAINT "contracts_company_id_fkey" FOREIGN KEY (company_id) REFERENCES xrmovi.companies(id);
ALTER TABLE "xrmovi"."drivers" ADD CONSTRAINT "drivers_company_id_fkey" FOREIGN KEY (company_id) REFERENCES xrmovi.companies(id);
ALTER TABLE "xrmovi"."manual_access_grants" ADD CONSTRAINT "manual_access_grants_account_id_fkey" FOREIGN KEY (account_id) REFERENCES xrmovi.billing_accounts(id) ON DELETE CASCADE;
ALTER TABLE "xrmovi"."manual_access_grants" ADD CONSTRAINT "manual_access_grants_granted_by_fkey" FOREIGN KEY (granted_by) REFERENCES auth.users(id);
ALTER TABLE "xrmovi"."manual_access_grants" ADD CONSTRAINT "manual_access_grants_revoked_by_fkey" FOREIGN KEY (revoked_by) REFERENCES auth.users(id);
ALTER TABLE "xrmovi"."memberships" ADD CONSTRAINT "memberships_company_id_fkey" FOREIGN KEY (company_id) REFERENCES xrmovi.companies(id);
ALTER TABLE "xrmovi"."memberships" ADD CONSTRAINT "memberships_user_id_fkey" FOREIGN KEY (user_id) REFERENCES auth.users(id);
ALTER TABLE "xrmovi"."payment_events" ADD CONSTRAINT "payment_events_company_id_fkey" FOREIGN KEY (company_id) REFERENCES xrmovi.companies(id);
ALTER TABLE "xrmovi"."pix_payment_intents" ADD CONSTRAINT "pix_payment_intents_account_id_fkey" FOREIGN KEY (account_id) REFERENCES xrmovi.billing_accounts(id);
ALTER TABLE "xrmovi"."pix_payment_intents" ADD CONSTRAINT "pix_payment_intents_company_id_fkey" FOREIGN KEY (company_id) REFERENCES xrmovi.companies(id);
ALTER TABLE "xrmovi"."pix_payment_intents" ADD CONSTRAINT "pix_payment_intents_plan_code_fkey" FOREIGN KEY (plan_code) REFERENCES xrmovi.plans(code);
ALTER TABLE "xrmovi"."plan_requests" ADD CONSTRAINT "plan_requests_company_id_fkey" FOREIGN KEY (company_id) REFERENCES xrmovi.companies(id);
ALTER TABLE "xrmovi"."plan_requests" ADD CONSTRAINT "plan_requests_requested_by_fkey" FOREIGN KEY (requested_by) REFERENCES auth.users(id);
ALTER TABLE "xrmovi"."plan_requests" ADD CONSTRAINT "plan_requests_requested_plan_fkey" FOREIGN KEY (requested_plan) REFERENCES xrmovi.plans(code);
ALTER TABLE "xrmovi"."platform_admins" ADD CONSTRAINT "platform_admins_user_id_fkey" FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE "xrmovi"."registry_changes" ADD CONSTRAINT "registry_changes_actor_id_fkey" FOREIGN KEY (actor_id) REFERENCES auth.users(id);
ALTER TABLE "xrmovi"."registry_changes" ADD CONSTRAINT "registry_changes_company_id_fkey" FOREIGN KEY (company_id) REFERENCES xrmovi.companies(id);
ALTER TABLE "xrmovi"."subscriptions" ADD CONSTRAINT "subscriptions_company_id_fkey" FOREIGN KEY (company_id) REFERENCES xrmovi.companies(id);
ALTER TABLE "xrmovi"."subscriptions" ADD CONSTRAINT "subscriptions_plan_code_fkey" FOREIGN KEY (plan_code) REFERENCES xrmovi.plans(code);
ALTER TABLE "xrmovi"."user_presence" ADD CONSTRAINT "user_presence_user_id_fkey" FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE "xrmovi"."vehicle_mileage_rules" ADD CONSTRAINT "vehicle_mileage_rules_company_id_fkey" FOREIGN KEY (company_id) REFERENCES xrmovi.companies(id) ON DELETE CASCADE;
ALTER TABLE "xrmovi"."vehicle_mileage_rules" ADD CONSTRAINT "vehicle_mileage_rules_vehicle_id_fkey" FOREIGN KEY (vehicle_id) REFERENCES xrmovi.vehicles(id) ON DELETE CASCADE;
ALTER TABLE "xrmovi"."vehicle_status_history" ADD CONSTRAINT "vehicle_status_history_company_id_fkey" FOREIGN KEY (company_id) REFERENCES xrmovi.companies(id) ON DELETE CASCADE;
ALTER TABLE "xrmovi"."vehicle_status_history" ADD CONSTRAINT "vehicle_status_history_vehicle_id_fkey" FOREIGN KEY (vehicle_id) REFERENCES xrmovi.vehicles(id) ON DELETE CASCADE;
ALTER TABLE "xrmovi"."vehicles" ADD CONSTRAINT "vehicles_company_driver_fk" FOREIGN KEY (company_id, driver_id) REFERENCES xrmovi.drivers(company_id, id);
ALTER TABLE "xrmovi"."vehicles" ADD CONSTRAINT "vehicles_company_id_fkey" FOREIGN KEY (company_id) REFERENCES xrmovi.companies(id);
ALTER TABLE "xrmovi"."vehicles" ADD CONSTRAINT "vehicles_contract_id_fkey" FOREIGN KEY (contract_id) REFERENCES xrmovi.contracts(id);

CREATE INDEX xrmovi_account_companies_account_idx ON xrmovi.account_companies USING btree (account_id);
CREATE INDEX xrmovi_billing_accounts_owner_idx ON xrmovi.billing_accounts USING btree (owner_id);
CREATE UNIQUE INDEX xrmovi_billing_provider_id_unique ON xrmovi.billing_accounts USING btree (provider, provider_subscription_id) WHERE (provider_subscription_id IS NOT NULL);
CREATE INDEX billing_cancellations_account_id_idx ON xrmovi.billing_cancellations USING btree (account_id);
CREATE INDEX billing_checkout_account_idx ON xrmovi.billing_checkout_intents USING btree (account_id, created_at DESC);
CREATE INDEX drivers_company_name ON xrmovi.drivers USING btree (company_id, active, name);
CREATE UNIQUE INDEX drivers_company_cnh ON xrmovi.drivers USING btree (company_id, lower(cnh_number)) WHERE (cnh_number IS NOT NULL);
CREATE INDEX memberships_user_idx ON xrmovi.memberships USING btree (user_id);
CREATE INDEX pix_payment_account_recent ON xrmovi.pix_payment_intents USING btree (account_id, created_at DESC);
CREATE INDEX registry_changes_record ON xrmovi.registry_changes USING btree (company_id, entity, record_id, changed_at DESC);
CREATE INDEX registry_changes_actor ON xrmovi.registry_changes USING btree (actor_id);
CREATE INDEX xrmovi_vehicle_status_history_vehicle_date ON xrmovi.vehicle_status_history USING btree (company_id, vehicle_id, changed_at DESC);
CREATE INDEX vehicles_company_driver ON xrmovi.vehicles USING btree (company_id, driver_id);

ALTER TABLE "public"."xrmovi_billing_launch_control" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."account_commercial_label_audit" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."account_commercial_labels" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."account_companies" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."admin_audit" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."billing_accounts" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."billing_cancellations" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."billing_checkout_intents" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."billing_ledger" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."billing_pilot_testers" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."ceo_admins" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."client_access" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."companies" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."contracts" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."drivers" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."manual_access_grants" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."memberships" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."payment_events" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."pix_payment_intents" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."plan_requests" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."plans" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."platform_admins" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."registry_changes" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."subscriptions" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."user_presence" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."vehicle_mileage_rules" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."vehicle_status_history" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "xrmovi"."vehicles" ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE "public"."xrmovi_billing_launch_control" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."account_commercial_label_audit" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."account_commercial_labels" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."account_companies" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."admin_audit" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."billing_accounts" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."billing_cancellations" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."billing_checkout_intents" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."billing_ledger" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."billing_pilot_testers" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."ceo_admins" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."client_access" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."companies" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."contracts" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."drivers" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."manual_access_grants" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."memberships" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."payment_events" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."pix_payment_intents" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."plan_requests" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."plans" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."platform_admins" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."registry_changes" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."subscriptions" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."user_presence" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."vehicle_mileage_rules" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."vehicle_status_history" FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE "xrmovi"."vehicles" FROM PUBLIC, anon, authenticated, service_role;
GRANT DELETE ON TABLE "public"."xrmovi_billing_launch_control" TO "service_role";
GRANT INSERT ON TABLE "public"."xrmovi_billing_launch_control" TO "service_role";
GRANT MAINTAIN ON TABLE "public"."xrmovi_billing_launch_control" TO "service_role";
GRANT REFERENCES ON TABLE "public"."xrmovi_billing_launch_control" TO "service_role";
GRANT SELECT ON TABLE "public"."xrmovi_billing_launch_control" TO "service_role";
GRANT TRIGGER ON TABLE "public"."xrmovi_billing_launch_control" TO "service_role";
GRANT TRUNCATE ON TABLE "public"."xrmovi_billing_launch_control" TO "service_role";
GRANT UPDATE ON TABLE "public"."xrmovi_billing_launch_control" TO "service_role";

-- Definições selecionadas do catálogo de produção. PostgreSQL 17.6, 30/11/2026.
-- As funções de Storage/QR são referência e dependem de módulos ausentes neste recorte.

SET check_function_bodies = off;

CREATE OR REPLACE FUNCTION public.xrmovi_access_status(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare admin_user boolean; a xrmovi.billing_accounts%rowtype; allowed boolean;
begin
 if auth.uid() is null or not exists(
 select 1 from xrmovi.memberships m where m.company_id=cid and m.user_id=auth.uid()
 ) then
 raise exception 'Conta não autorizada' using errcode='42501';
 end if;
 admin_user:=exists(select 1 from xrmovi.platform_admins pa where pa.user_id=auth.uid());
 select ba.* into a from xrmovi.billing_accounts ba
 join xrmovi.account_companies ac on ac.account_id=ba.id
 where ac.company_id=cid;
 allowed:=admin_user or xrmovi.company_is_paid(cid);
 return jsonb_build_object(
 'allowed',allowed,
 'admin',admin_user,
 'status',coalesce(a.status,'pending'),
 'plan',a.plan_code,
 'paid_through',a.paid_through,
 'trial_end',a.trial_end,
 'server_now',now(),
 'billing_required',not allowed,
 'message',case when allowed then 'Acesso liberado.' when a.status='trial' then 'Seu teste de 7 dias terminou. Selecione cartão ou Pix para continuar.' else 'Aguardando pagamento. Escolha uma forma de contratação para liberar a frota.' end
 );
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_account_add_company(cid uuid, company_name text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a xrmovi.billing_accounts%rowtype; new_cid uuid;
begin
 perform public.xrmovi_assert_company_access(cid);
 if auth.uid() is null or length(trim(coalesce(company_name,''))) not between 2 and 160
 then raise exception 'Informe um nome de empresa válido.' using errcode='22023'; end if;
 select b.* into a from xrmovi.billing_accounts b
 join xrmovi.account_companies ac on ac.account_id=b.id
 where ac.company_id=cid and b.owner_id=auth.uid() for update of b;
 if not found then raise exception 'Apenas o titular pode adicionar empresas.' using errcode='42501'; end if;
 insert into xrmovi.companies(name) values(trim(company_name)) returning id into new_cid;
 insert into xrmovi.account_companies(account_id,company_id) values(a.id,new_cid);
 insert into xrmovi.memberships(company_id,user_id,role) values(new_cid,auth.uid(),'owner');
 insert into xrmovi.subscriptions(company_id,plan_code,status,trial_end,paid_through,provider_subscription_id)
 values(new_cid,a.plan_code,a.status,a.trial_end,a.paid_through,a.provider_subscription_id);
 return new_cid;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_account_add_member(cid uuid, member_email text, member_role text DEFAULT 'manager'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid; u uuid;
begin
 perform public.xrmovi_assert_company_access(cid);
 if member_role not in ('manager','driver') or length(trim(coalesce(member_email,''))) not between 5 and 250
 then raise exception 'E-mail ou permissão inválidos.' using errcode='22023';end if;
 select ba.id into a from xrmovi.account_companies ac join xrmovi.billing_accounts ba on ba.id=ac.account_id
 where ac.company_id=cid and ba.owner_id=auth.uid();
 if a is null then raise exception 'Apenas o titular pode adicionar usuários.' using errcode='42501';end if;
 select id into u from auth.users where lower(email)=lower(trim(member_email)) and email_confirmed_at is not null;
 if u is null then raise exception 'O convidado precisa criar e confirmar sua conta XRMOVI antes de ser vinculado.' using errcode='22023';end if;
 insert into xrmovi.memberships(company_id,user_id,role) values(cid,u,member_role)
 on conflict (company_id,user_id) do nothing;
 return jsonb_build_object('status','linked','company_id',cid);
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_account_overview(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare aid uuid; o jsonb;
begin
 if auth.uid() is null then raise exception 'Autenticação necessária' using errcode='42501'; end if;
 select a.id into aid from xrmovi.billing_accounts a
 join xrmovi.account_companies ac on ac.account_id=a.id
 where ac.company_id=cid and a.owner_id=auth.uid();
 if aid is null then raise exception 'Somente o titular da assinatura pode gerenciar o plano.' using errcode='42501'; end if;
 select jsonb_build_object(
 'account_id',a.id,'plan_code',a.plan_code,'plan',p.title,'status',a.status,'provider',a.provider,'owner',true,'trial_end',a.trial_end,
 'paid_through',a.paid_through,'price_brl',p.monthly_brl,'company_limit',p.company_limit,
 'contract_limit',p.contract_limit,'vehicle_limit',p.vehicle_limit,'seat_limit',p.seat_limit,
 'companies_used',(select count(*) from xrmovi.account_companies ac where ac.account_id=a.id),
 'vehicles_used',(select count(*) from xrmovi.vehicles v join xrmovi.account_companies ac on ac.company_id=v.company_id where ac.account_id=a.id),
 'contracts_used',(select count(*) from xrmovi.contracts c join xrmovi.account_companies ac on ac.company_id=c.company_id where ac.account_id=a.id),
 'seats_used',(select count(distinct m.user_id) from xrmovi.memberships m join xrmovi.account_companies ac on ac.company_id=m.company_id where ac.account_id=a.id),
 'companies', (select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,
     'vehicles',(select count(*) from xrmovi.vehicles v where v.company_id=c.id),
     'contracts',(select count(*) from xrmovi.contracts k where k.company_id=c.id),
     'users',(select count(*) from xrmovi.memberships m where m.company_id=c.id)
   ) order by c.name),'[]'::jsonb)
   from xrmovi.account_companies ac join xrmovi.companies c on c.id=ac.company_id where ac.account_id=a.id)
 ) into o from xrmovi.billing_accounts a join xrmovi.plans p on p.code=a.plan_code where a.id=aid;
 return o;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_account_request_plan(cid uuid, chosen_plan text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare aid uuid; current_plan text; rid uuid;
begin

 select a.id,a.plan_code into aid,current_plan from xrmovi.billing_accounts a
 join xrmovi.account_companies ac on ac.account_id=a.id where ac.company_id=cid and a.owner_id=auth.uid() for update of a;
 if aid is null then raise exception 'Apenas o titular pode solicitar planos.' using errcode='42501';end if;
 if current_plan=chosen_plan or chosen_plan='enterprise' or
 not exists(select 1 from xrmovi.plans where code=chosen_plan and active)
 then raise exception 'Selecione um plano disponível diferente do atual.' using errcode='22023';end if;
 update xrmovi.plan_requests set status='canceled' where company_id=cid and status='awaiting_checkout';
 insert into xrmovi.plan_requests(company_id,requested_plan,requested_by) values(cid,chosen_plan,auth.uid())
 returning id into rid;
 return jsonb_build_object('status','awaiting_checkout','request_id',rid,'message','Solicitação registrada. A mudança depende da confirmação comercial e de pagamento.');
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_add_vehicle(cid uuid, p_plate text, p_model text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare lim integer; state text; deadline timestamptz; vid uuid;
begin
 perform public.xrmovi_assert_company_access(cid);
 if not exists(select 1 from xrmovi.memberships where company_id=cid and user_id=(select auth.uid()) and role in ('owner','manager')) then raise exception 'Not authorized';end if;
 select p.vehicle_limit,s.status,s.trial_end into lim,state,deadline from xrmovi.subscriptions s join xrmovi.plans p on p.code=s.plan_code where s.company_id=cid for update of s;
 -- Entitlement enforced by xrmovi_assert_company_access.
 if lim is not null and (select count(*) from xrmovi.vehicles where company_id=cid)>=lim then raise exception 'Vehicle limit exceeded';end if;
 if upper(trim(coalesce(p_plate,''))) !~ '^[A-Z0-9]{6,9}$' or length(trim(coalesce(p_model,''))) not between 2 and 100 then raise exception 'Invalid vehicle';end if;
 insert into xrmovi.vehicles(company_id,plate,model) values(cid,upper(trim(p_plate)),trim(p_model)) returning id into vid;
 return vid;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_admin_commercial_label_set(p_account uuid, p_classification text, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  actor uuid := (select auth.uid());
  previous text;
  changed timestamptz := clock_timestamp();
  owner uuid;
begin
  if actor is null or not exists (
    select 1 from xrmovi.platform_admins a where a.user_id=actor
  ) then
    raise exception 'Acesso restrito ao administrador' using errcode='42501';
  end if;
  if p_account is null
     or p_classification is null
     or p_classification not in ('external','internal','homologation','unclassified')
     or p_reason is null
     or char_length(btrim(p_reason)) not between 10 and 500
  then
    raise exception 'Classificação ou justificativa inválida' using errcode='22023';
  end if;
  select a.owner_id into owner
  from xrmovi.billing_accounts a where a.id=p_account for key share;
  if not found then
    raise exception 'Conta não encontrada' using errcode='22023';
  end if;
  if exists (select 1 from xrmovi.platform_admins x where x.user_id=owner) then
    raise exception 'A conta proprietária não pode virar cliente comercial'
      using errcode='42501';
  end if;
  -- A row lock serializes subsequent changes so audit always captures the old value.
  select classification into previous from xrmovi.account_commercial_labels
  where account_id=p_account for update;
  previous := coalesce(previous,'unclassified');
  if previous=p_classification then
    return jsonb_build_object('account_id',p_account,'classification',previous,
      'changed',false);
  end if;
  insert into xrmovi.account_commercial_labels
    (account_id,classification,reason,classified_by,changed_at)
  values(p_account,p_classification,btrim(p_reason),actor,changed)
  on conflict(account_id) do update set
    classification=excluded.classification,
    reason=excluded.reason,
    classified_by=excluded.classified_by,
    changed_at=excluded.changed_at;

  insert into xrmovi.account_commercial_label_audit
    (account_id,previous_classification,classification,reason,actor_id,changed_at)
  values(p_account,previous,p_classification,btrim(p_reason),actor,changed);

  return jsonb_build_object('account_id',p_account,'classification',p_classification,
    'previous',previous,'changed',true,'changed_at',changed);
end;
$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_assert_company_access(cid uuid)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  caller uuid := (select auth.uid());
begin
  if caller is null or cid is null then
    raise exception 'Conta não autorizada' using errcode = '42501';
  end if;

  if exists (
    select 1 from xrmovi.platform_admins pa where pa.user_id = caller
  ) then
    return;
  end if;

  if not exists (
    select 1 from xrmovi.memberships m
    where m.company_id = cid and m.user_id = caller
  ) then
    raise exception 'Empresa não autorizada' using errcode = '42501';
  end if;

  if not xrmovi.company_is_paid(cid) then
    raise exception
      'Assinatura ainda não paga ou acesso suspenso. Escolha um plano e conclua o pagamento em Minha assinatura.'
      using errcode = '42501';
  end if;
end;
$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_attachment_access(p_path text, p_write boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare parts text[]; cid uuid; rid uuid; kind text;
begin
 parts:=string_to_array(p_path,'/');
 if array_length(parts,1)<>4 or parts[1]!~'^[0-9a-f-]{36}$' or parts[3]!~'^[0-9a-f-]{36}$' or parts[4]!~'^[0-9a-f-]{36}[.](pdf|jpg|png|webp)$' then return false;end if;
 cid:=parts[1]::uuid;
 if not (xrmovi.company_is_paid(cid) or exists(select 1 from xrmovi.platform_admins pa where pa.user_id=auth.uid())) then return false;end if; kind:=parts[2];rid:=parts[3]::uuid;
 if kind not in ('driver','vehicle','maintenance','fuel','expense','fine') then return false;end if;
 if not exists(select 1 from xrmovi.memberships m where m.company_id=cid and m.user_id=(select auth.uid()) and (not p_write or m.role in ('owner','manager'))) then return false;end if;
 if not p_write and kind='driver' and not exists(select 1 from xrmovi.memberships m where m.company_id=cid and m.user_id=(select auth.uid()) and m.role in ('owner','manager')) then return false;end if;
 return case kind
 when 'driver' then exists(select 1 from xrmovi.drivers r where r.company_id=cid and r.id=rid)
 when 'vehicle' then exists(select 1 from xrmovi.vehicles r where r.company_id=cid and r.id=rid)
 when 'maintenance' then exists(select 1 from xrmovi.maintenance_tasks r where r.company_id=cid and r.id=rid)
 when 'fuel' then exists(select 1 from xrmovi.fuel_entries r where r.company_id=cid and r.id=rid)
 when 'expense' then exists(select 1 from xrmovi.vehicle_expenses r where r.company_id=cid and r.id=rid) when 'fine' then exists(select 1 from xrmovi.traffic_fines r where r.company_id=cid and r.id=rid)
 else false end;
exception when others then return false;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_billing_cancel_record(p_actor uuid, p_account uuid, p_preapproval text, p_channel text, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a xrmovi.billing_accounts%rowtype; c uuid; is_admin boolean;
begin
 if (auth.jwt()->>'role') is distinct from 'service_role' then
  raise exception 'Acesso exclusivo do serviço de cobrança.' using errcode='42501';
 end if;
 if p_channel not in ('administrator','customer') or p_actor is null
 or length(trim(coalesce(p_reason,'')))<10 or length(p_reason)>500 then
  raise exception 'Dados de cancelamento inválidos.' using errcode='22023';
 end if;
 is_admin:=exists(select 1 from xrmovi.platform_admins where user_id=p_actor);
 select * into a from xrmovi.billing_accounts where id=p_account for update;
 if a.id is null or a.provider is distinct from 'mercadopago'
 or a.provider_subscription_id is distinct from p_preapproval then
  raise exception 'Assinatura não corresponde ao cliente.' using errcode='23514';
 end if;
 if (p_channel='administrator' and not is_admin)
 or (p_channel='customer' and a.owner_id is distinct from p_actor) then
  raise exception 'Ação não autorizada.' using errcode='42501';
 end if;
 -- The Edge Function has already confirmed canceled status with Mercado Pago.
 update xrmovi.billing_accounts
 set status='canceled',updated_at=now() where id=a.id and status<>'canceled';
 update xrmovi.subscriptions
 set status='canceled',updated_at=now()
 where company_id in (select ac.company_id from xrmovi.account_companies ac where ac.account_id=a.id)
 and status<>'canceled';
 insert into xrmovi.billing_cancellations(account_id,provider_subscription_id,canceled_by,channel,reason,paid_through)
 values(a.id,p_preapproval,p_actor,p_channel,trim(p_reason),a.paid_through)
 on conflict(provider_subscription_id) do nothing;
 if found then
  for c in select company_id from xrmovi.account_companies where account_id=a.id loop
   insert into xrmovi.admin_audit(actor_id,company_id,action,details)
   values(p_actor,c,'subscription_cancelled',
    jsonb_build_object('account_id',a.id,'channel',p_channel,'reason',left(trim(p_reason),500),'paid_through',a.paid_through));
  end loop;
 end if;
 return jsonb_build_object('status','canceled','paid_through',a.paid_through,
 'retains_access',a.paid_through>now(),'message','Renovação cancelada no Mercado Pago.');
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_billing_cancel_target(p_actor uuid, p_account uuid DEFAULT NULL::uuid, p_company uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a xrmovi.billing_accounts%rowtype; i xrmovi.billing_checkout_intents%rowtype; is_admin boolean;
begin
 if (auth.jwt()->>'role') is distinct from 'service_role' then
  raise exception 'Acesso exclusivo do serviço de cobrança.' using errcode='42501';
 end if;
 if p_actor is null or ((p_account is null) = (p_company is null)) then
  raise exception 'Informe apenas uma referência válida.' using errcode='22023';
 end if;
 is_admin:=exists(select 1 from xrmovi.platform_admins where user_id=p_actor);
 if p_account is not null then
  if not is_admin then raise exception 'Somente o administrador pode cancelar outra conta.' using errcode='42501'; end if;
  select * into a from xrmovi.billing_accounts where id=p_account;
 else
  select ba.* into a from xrmovi.billing_accounts ba
  join xrmovi.account_companies ac on ac.account_id=ba.id
  where ac.company_id=p_company and ba.owner_id=p_actor;
 end if;
 if a.id is null then raise exception 'Assinatura não encontrada ou sem autorização.' using errcode='42501'; end if;
 if a.provider is distinct from 'mercadopago' or nullif(a.provider_subscription_id,'') is null then
  raise exception 'Esta conta não possui renovação por cartão no Mercado Pago. Pix não possui cobrança recorrente.' using errcode='22023';
 end if;
 if a.status not in ('active','canceled','paused','pending') then
  raise exception 'A assinatura não pode ser cancelada neste estado.' using errcode='22023';
 end if;
 select * into i from xrmovi.billing_checkout_intents
 where account_id=a.id and provider='mercadopago' and provider_subscription_id=a.provider_subscription_id
 order by created_at desc limit 1;
 if i.id is null then raise exception 'Não foi possível confirmar a assinatura original.' using errcode='23514';end if;
 return jsonb_build_object('account_id',a.id,'preapproval_id',a.provider_subscription_id,
 'reference_id',i.id,'actor_id',p_actor,
 'channel',case when p_account is not null then 'administrator' else 'customer' end,
 'financial_status',a.status,'paid_through',a.paid_through,'amount_brl',i.amount_brl);
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_billing_pending_for_worker(p_limit integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if (auth.jwt()->>'role') is distinct from 'service_role' then
  raise exception 'Acesso exclusivo ao serviço de cobrança.' using errcode='42501';
 end if;
 return coalesce((
  select jsonb_agg(jsonb_build_object(
   'intent_id',x.intent_id,'provider_id',x.provider_id,'amount',x.amount
  )) from (
   select i.id as intent_id,i.provider_subscription_id as provider_id,i.amount_brl as amount
   from xrmovi.billing_checkout_intents i
   join xrmovi.billing_accounts a on a.id=i.account_id
   where i.provider='mercadopago' and i.status in ('created','pending','paid')
     and i.provider_subscription_id is not null
     and (a.status<>'active' or a.paid_through is null or a.paid_through < now()+ interval '2 days')
   order by i.updated_at desc
   limit greatest(1,least(coalesce(p_limit,20),30))
  ) x
 ),'[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_billing_pilot_allowed()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select auth.uid() is not null and exists (
 select 1 from xrmovi.billing_pilot_testers p where p.user_id=auth.uid()
 );
$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_can_access_doc_path(path text, write_access boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cid uuid; vid uuid;
begin
if path !~ '^[0-9a-f-]{36}/[0-9a-f-]{36}/[0-9a-f-]{36}[.](pdf|jpg|png|webp)$' then return false;end if;
cid:=split_part(path,'/',1)::uuid;
 if not (xrmovi.company_is_paid(cid) or exists(select 1 from xrmovi.platform_admins pa where pa.user_id=auth.uid())) then return false;end if;vid:=split_part(path,'/',2)::uuid;
return exists(select 1 from xrmovi.memberships m join xrmovi.vehicles v on v.company_id=m.company_id and v.id=vid where m.company_id=cid and m.user_id=(select auth.uid()) and (not write_access or m.role in ('owner','manager')));
exception when invalid_text_representation then return false;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_can_access_odometer_photo(p_path text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
select auth.uid() is not null and exists (
  select 1
  from (
    select company_id from xrmovi.odometer_reports where photo_path = p_path
    union all
    select company_id from xrmovi.driver_service_submissions where photo_path = p_path
  ) as proof
  join xrmovi.memberships m on m.company_id = proof.company_id
    and m.user_id = auth.uid() and m.role in ('owner', 'manager')
  where xrmovi.company_is_paid(proof.company_id)
     or exists (select 1 from xrmovi.platform_admins pa where pa.user_id = auth.uid())
)
$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_ceo_set_status(cid uuid, new_status text, reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not exists(select 1 from xrmovi.ceo_admins where user_id=(select auth.uid())) then raise exception 'CEO not authorized';end if;
 if new_status not in ('paused','canceled','pending','trial') or length(trim(coalesce(reason,'')))<3 then raise exception 'Invalid action';end if;
 update xrmovi.subscriptions set status=new_status,updated_at=now() where company_id=cid;
 if not found then raise exception 'Company not found';end if;
 insert into xrmovi.admin_audit(actor_id,company_id,action,details) values((select auth.uid()),cid,'change_status',jsonb_build_object('status',new_status,'reason',left(reason,400)));
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_checkout_attach(intent_id uuid, preapproval_id text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if (auth.jwt() ->> 'role') is distinct from 'service_role' then
  raise exception 'Acesso exclusivo do serviço de pagamento.' using errcode='42501';
 end if;
 if preapproval_id is null or length(preapproval_id) not between 4 and 120 then raise exception 'Referência inválida.';end if;
 update xrmovi.billing_checkout_intents
 set provider_subscription_id=preapproval_id,status='pending',updated_at=now()
 where id=intent_id and status in ('created','pending') and (provider_subscription_id is null or provider_subscription_id=preapproval_id);
 if not found then raise exception 'Checkout inválido ou já vinculado.' using errcode='23514';end if;
 return true;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_checkout_prepare(cid uuid, chosen_plan text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 aid uuid; current_provider text; current_plan text; amount numeric; intent_id uuid; payer_email text;
 capacity xrmovi.plans%rowtype; previous xrmovi.billing_checkout_intents%rowtype;
 ncompanies bigint; nvehicles bigint; ncontracts bigint; nusers bigint;
begin
 if auth.uid() is null then raise exception 'Autenticação necessária.' using errcode='42501';end if;
 select a.id,a.provider_subscription_id,a.plan_code into aid,current_provider,current_plan
 from xrmovi.billing_accounts a join xrmovi.account_companies ac on ac.account_id=a.id
 where ac.company_id=cid and a.owner_id=auth.uid() for update of a;
 if aid is null then raise exception 'Somente o titular pode contratar.' using errcode='42501';end if;
 if current_plan ~ '^fleet_' and chosen_plan is distinct from current_plan then
  raise exception 'O valor selecionado difere da capacidade confirmada.' using errcode='23514';
 end if;
 if current_provider is not null then
  raise exception 'Já existe assinatura recorrente vinculada. Verifique o pagamento em Minha assinatura antes de comprar novamente.' using errcode='23514';
 end if;
 select * into capacity from xrmovi.plans where code=chosen_plan and active and monthly_brl is not null;
 if not found then raise exception 'Plano indisponível para checkout.' using errcode='22023';end if;
 amount:=capacity.monthly_brl;
 select count(*) into ncompanies from xrmovi.account_companies where account_id=aid;
 select count(*) into nvehicles from xrmovi.vehicles v join xrmovi.account_companies ac on ac.company_id=v.company_id where ac.account_id=aid;
 select count(*) into ncontracts from xrmovi.contracts c join xrmovi.account_companies ac on ac.company_id=c.company_id where ac.account_id=aid;
 select count(distinct m.user_id) into nusers from xrmovi.memberships m join xrmovi.account_companies ac on ac.company_id=m.company_id where ac.account_id=aid;
 if (capacity.company_limit is not null and ncompanies>capacity.company_limit)
 or (capacity.vehicle_limit is not null and nvehicles>capacity.vehicle_limit)
 or (capacity.contract_limit is not null and ncontracts>capacity.contract_limit)
 or (capacity.seat_limit is not null and nusers>capacity.seat_limit) then
  raise exception 'O plano escolhido não comporta os cadastros atuais. Escolha um plano maior antes de pagar.' using errcode='23514';
 end if;
 select email into payer_email from auth.users where id=auth.uid();
 if coalesce(payer_email,'')='' then raise exception 'E-mail do titular indisponível.';end if;
 -- Never open a second intent while an earlier one may have created a real subscription.
 select * into previous from xrmovi.billing_checkout_intents
 where account_id=aid and status in ('created','pending')
 order by created_at desc limit 1;
 if found then
  if previous.plan_code<>chosen_plan or abs(previous.amount_brl-amount)>0.009 then
   raise exception 'Há uma tentativa de pagamento do plano % em andamento. Retome ou verifique essa cobrança antes de mudar de plano.',previous.plan_code using errcode='23514';
  end if;
  return jsonb_build_object(
   'intent_id',previous.id,'amount_brl',previous.amount_brl,'plan',previous.plan_code,
   'payer_email',payer_email,'existing',true,
   'provider_subscription_id',previous.provider_subscription_id,'intent_status',previous.status
  );
 end if;
 insert into xrmovi.billing_checkout_intents(account_id,plan_code,requested_by,amount_brl)
 values(aid,chosen_plan,auth.uid(),amount) returning id into intent_id;
 return jsonb_build_object(
  'intent_id',intent_id,'amount_brl',amount,'plan',chosen_plan,'payer_email',payer_email,
  'existing',false,'provider_subscription_id',null,'intent_status','created'
 );
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_checkout_provider_status(preapproval_id text, new_status text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare aid uuid; mapped text;
begin
 if (auth.jwt() ->> 'role') is distinct from 'service_role' then
  raise exception 'Acesso exclusivo do serviço de pagamento.' using errcode='42501';end if;
 if new_status not in ('paused','canceled') then raise exception 'Estado não permitido.';end if;
 select a.id,a.provider_subscription_id into aid,mapped from xrmovi.billing_accounts a
 where a.provider='mercadopago' and a.provider_subscription_id=preapproval_id for update;
 if aid is null or mapped is distinct from preapproval_id then return false;end if;
 update xrmovi.billing_accounts set status=new_status,updated_at=now() where id=aid;
 update xrmovi.subscriptions set status=new_status,updated_at=now() where company_id in
  (select company_id from xrmovi.account_companies where account_id=aid);
 return true;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_checkout_reconcile_lookup(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare aid uuid; a xrmovi.billing_accounts%rowtype; i xrmovi.billing_checkout_intents%rowtype;
begin
 if auth.uid() is null then raise exception 'Autenticação necessária' using errcode='42501';end if;
 select ba.* into a from xrmovi.billing_accounts ba
 join xrmovi.account_companies ac on ac.account_id=ba.id
 where ac.company_id=cid and ba.owner_id=auth.uid();
 if not found then raise exception 'Somente o titular pode verificar cobranças.' using errcode='42501';end if;
 select * into i from xrmovi.billing_checkout_intents
 where account_id=a.id and status in('pending','created','paid')
 order by created_at desc limit 1;
 return jsonb_build_object('account_id',a.id,'status',a.status,'plan',a.plan_code,
 'trial_end',a.trial_end,'paid_through',a.paid_through,
 'intent_id',i.id,'intent_status',i.status,
 'provider_subscription_id',i.provider_subscription_id,
 'expected_amount',i.amount_brl,'requested_plan',i.plan_code);
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_checkout_settle(intent_id uuid, preapproval_id text, invoice_id text, payment_id text, paid_amount numeric, payment_date timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare i xrmovi.billing_checkout_intents%rowtype; a xrmovi.billing_accounts%rowtype; p xrmovi.plans%rowtype;
old_vehicle_count integer;old_contract_count integer;old_company_count integer;old_user_count integer;
next_due timestamptz;
begin
 if (auth.jwt() ->> 'role') is distinct from 'service_role' then
  raise exception 'Acesso exclusivo do serviço de pagamento.' using errcode='42501';end if;
 if coalesce(invoice_id,'')='' or coalesce(payment_id,'')='' or payment_date is null or payment_date>now()+interval '10 minutes'
 then raise exception 'Pagamento inválido.' using errcode='22023';end if;
 select * into i from xrmovi.billing_checkout_intents where id=intent_id for update;
 if not found or i.provider_subscription_id is distinct from preapproval_id or i.provider<>'mercadopago'
 then raise exception 'Pagamento não corresponde ao checkout.' using errcode='23514';end if;
 select * into a from xrmovi.billing_accounts where id=i.account_id for update;
 select * into p from xrmovi.plans where code=i.plan_code;
 if paid_amount is distinct from i.amount_brl or paid_amount is distinct from p.monthly_brl then
  raise exception 'Valor de pagamento divergente.' using errcode='23514';end if;
 if a.provider_subscription_id is not null and a.provider_subscription_id<>preapproval_id then
  raise exception 'Assinatura vinculada a outro provedor.' using errcode='23514';end if;
 select count(*) into old_vehicle_count from xrmovi.vehicles v join xrmovi.account_companies ac on ac.company_id=v.company_id where ac.account_id=a.id;
 select count(*) into old_contract_count from xrmovi.contracts c join xrmovi.account_companies ac on ac.company_id=c.company_id where ac.account_id=a.id;
 select count(*) into old_company_count from xrmovi.account_companies ac where ac.account_id=a.id;
 select count(distinct m.user_id) into old_user_count from xrmovi.memberships m join xrmovi.account_companies ac on ac.company_id=m.company_id where ac.account_id=a.id;
 if (p.vehicle_limit is not null and old_vehicle_count>p.vehicle_limit) or
    (p.contract_limit is not null and old_contract_count>p.contract_limit) or
    (p.company_limit is not null and old_company_count>p.company_limit) or
    (p.seat_limit is not null and old_user_count>p.seat_limit)
 then raise exception 'O plano pago não comporta a operação atual; exige ajuste manual.' using errcode='23514';end if;
 insert into xrmovi.billing_ledger(account_id,checkout_id,provider,event_id,provider_payment_id,amount_brl)
 values(a.id,i.id,'mercadopago',invoice_id,payment_id,paid_amount)
 on conflict(provider,event_id) do nothing;
 if not found then return jsonb_build_object('status','duplicate','account_id',a.id);end if;
 next_due:=greatest(coalesce(a.paid_through,now()),payment_date,now())+interval '1 month';
 update xrmovi.billing_accounts set plan_code=i.plan_code,status='active',paid_through=next_due,
  provider='mercadopago',provider_subscription_id=preapproval_id,updated_at=now() where id=a.id;
 update xrmovi.subscriptions s set plan_code=i.plan_code,status='active',paid_through=next_due,
  provider_subscription_id=preapproval_id,updated_at=now()
 where s.company_id in (select company_id from xrmovi.account_companies where account_id=a.id);
 update xrmovi.billing_checkout_intents set status='paid',updated_at=now() where id=i.id;
 update xrmovi.plan_requests pr set status='paid'
 where pr.status='awaiting_checkout' and pr.requested_plan=i.plan_code and pr.company_id in
 (select company_id from xrmovi.account_companies where account_id=a.id);
 return jsonb_build_object('status','paid','account_id',a.id,'plan',i.plan_code,'paid_through',next_due);
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_client_account_allowed(cid uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select (select auth.uid()) is not null
    and (
      exists(
        select 1 from xrmovi.platform_admins pa
        where pa.user_id = (select auth.uid())
      )
      or (
        exists(
          select 1 from xrmovi.memberships m
          where m.company_id = cid and m.user_id = (select auth.uid())
        )
        and xrmovi.company_is_paid(cid)
      )
    );
$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_create_company(company_name text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cid uuid; aid uuid; uid uuid:=auth.uid(); trial_until timestamptz:=now()+interval '14 days';
begin
 if uid is null then raise exception 'Autenticação necessária.' using errcode='42501';end if;
 if length(trim(coalesce(company_name,''))) not between 2 and 160 then
   raise exception 'Nome de empresa inválido.' using errcode='22023';end if;
 perform pg_advisory_xact_lock(hashtext(uid::text));
 if exists(select 1 from xrmovi.billing_accounts where owner_id=uid) then
   raise exception 'Adicione novas empresas pelo painel Minha assinatura, respeitando seu plano.' using errcode='23514';
 end if;
 insert into xrmovi.companies(name) values(trim(company_name)) returning id into cid;
 insert into xrmovi.subscriptions(company_id,plan_code,status,trial_end) values(cid,'start','pending',null);
 insert into xrmovi.billing_accounts(owner_id,plan_code,status,trial_end)
 values(uid,'start','pending',null) returning id into aid;
 insert into xrmovi.account_companies(account_id,company_id) values(aid,cid);
 insert into xrmovi.memberships(company_id,user_id,role) values(cid,uid,'owner');
 return cid;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_driver_save(cid uuid, p_id uuid, p_name text, p_phone text, p_cnh text, p_category text, p_expires date, p_active boolean, p_notes text, expected_revision integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare target xrmovi.drivers;did uuid;
begin
 perform public.xrmovi_assert_company_access(cid);
 if not exists(select 1 from xrmovi.memberships where company_id=cid and user_id=(select auth.uid()) and role in ('owner','manager')) then raise exception 'Not authorized' using errcode='42501';end if;
 if length(trim(coalesce(p_name,''))) not between 2 and 160 or length(coalesce(p_phone,''))>40 or length(coalesce(p_cnh,''))>30 or length(coalesce(p_notes,''))>1000 or coalesce(p_category,'') not in ('','A','B','AB','C','AC','D','AD','E','AE') or p_active is null then raise exception 'Dados do motorista inválidos.' using errcode='22023';end if;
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

CREATE OR REPLACE FUNCTION public.xrmovi_driver_service_review(cid uuid, submission_id uuid, decision text, reason text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s xrmovi.driver_service_submissions%rowtype;
begin
 perform public.xrmovi_assert_company_access(cid);
 if auth.uid() is null or not exists(select 1 from xrmovi.memberships where company_id=cid and user_id=auth.uid() and role in ('owner','manager')) then raise exception 'Acesso não autorizado';end if;
 if decision not in ('approve','reject') or length(trim(coalesce(reason,'')))<4 then raise exception 'Informe a decisão e uma justificativa com pelo menos 4 caracteres';end if;
 select * into s from xrmovi.driver_service_submissions where id=submission_id and company_id=cid and status='pending' for update;
 if not found then raise exception 'Registro pendente não encontrado';end if;
 if decision='approve' then
  if s.kind='fuel' then
   perform public.xrmovi_fuel_save_v2(cid,s.vehicle_id,s.event_date,s.liters,s.total_cost,s.meter,s.station,concat('Motorista: ',s.driver_name,'. ',coalesce(s.notes,''),' | Comprovante: ',s.photo_path),false);
  else
   perform public.xrmovi_oil_complete(cid,s.vehicle_id,s.meter,s.event_date,s.oil_type,s.total_cost,concat('Motorista: ',s.driver_name,'. ',coalesce(s.notes,''),' | Comprovante: ',s.photo_path));
  end if;
 end if;
 update xrmovi.driver_service_submissions set status=case when decision='approve' then 'approved' else 'rejected' end,reviewed_at=now(),reviewed_by=auth.uid(),review_reason=left(trim(reason),500) where id=s.id;
 return true;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_drivers_list(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare member_role text;
begin
 perform public.xrmovi_assert_company_access(cid);
 select role into member_role from xrmovi.memberships where company_id=cid and user_id=(select auth.uid());
 if member_role is null then raise exception 'Not authorized' using errcode='42501';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'name',d.name,'phone',case when member_role in ('owner','manager') then d.phone end,'cnh_number',case when member_role in ('owner','manager') then d.cnh_number end,'cnh_category',d.cnh_category,'cnh_expires_on',d.cnh_expires_on,'active',d.active,'notes',case when member_role in ('owner','manager') then d.notes end,'revision',d.revision) order by d.active desc,d.name) from xrmovi.drivers d where d.company_id=cid),'[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_fuel_file_access(object_name text, need_write boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cid uuid; fid uuid;
begin
if object_name !~ '^[0-9a-f-]{36}/[0-9a-f-]{36}/[0-9a-f-]{36}[.](pdf|jpg|png|webp)$' then return false;end if;
cid:=split_part(object_name,'/',1)::uuid;
 if not (xrmovi.company_is_paid(cid) or exists(select 1 from xrmovi.platform_admins pa where pa.user_id=auth.uid())) then return false;end if;fid:=split_part(object_name,'/',2)::uuid;
return exists(select 1 from xrmovi.fuel_entries f join xrmovi.memberships m on m.company_id=f.company_id where f.id=fid and f.company_id=cid and m.user_id=auth.uid() and (not need_write or m.role in ('owner','manager')));
exception when invalid_text_representation then return false;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_list_plans()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
select coalesce(jsonb_agg(jsonb_build_object(
 'code',p.code,'title',p.title,
 'company_limit',p.company_limit,'contract_limit',p.contract_limit,
 'vehicle_limit',p.vehicle_limit,'seat_limit',p.seat_limit,
 'monthly_brl',p.monthly_brl
) order by p.monthly_brl nulls last),'[]'::jsonb)
from xrmovi.plans p where p.active and p.code !~ '^fleet_[0-9]+$'
$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_logo_access(object_name text, need_write boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cid uuid;
begin
if object_name !~ '^[0-9a-f-]{36}/[0-9a-f-]{36}[.](png|jpg|webp)$' then return false;end if;
cid:=split_part(object_name,'/',1)::uuid;
 if not (xrmovi.company_is_paid(cid) or exists(select 1 from xrmovi.platform_admins pa where pa.user_id=auth.uid())) then return false;end if;
return exists(select 1 from xrmovi.memberships m where m.company_id=cid and m.user_id=(select auth.uid()) and (not need_write or m.role in ('owner','manager')));
exception when invalid_text_representation then return false;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_maintenance_file_access(object_name text, need_write boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cid uuid;tid uuid;
begin
 if object_name !~ '^[0-9a-f-]{36}/[0-9a-f-]{36}/[0-9a-f-]{36}[.](pdf|jpg|png|webp)$' then return false;end if;
 cid:=split_part(object_name,'/',1)::uuid;
 if not (xrmovi.company_is_paid(cid) or exists(select 1 from xrmovi.platform_admins pa where pa.user_id=auth.uid())) then return false;end if;tid:=split_part(object_name,'/',2)::uuid;
 return exists(select 1 from xrmovi.maintenance_tasks t join xrmovi.memberships m on m.company_id=t.company_id where t.id=tid and t.company_id=cid and m.user_id=(select auth.uid()) and (not need_write or m.role in ('owner','manager')));
exception when invalid_text_representation then return false;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_mileage_qr_rotate(cid uuid, vid uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare token uuid;
begin
 perform public.xrmovi_assert_company_access(cid);
 if auth.uid() is null or not exists(select 1 from xrmovi.memberships where company_id=cid and user_id=auth.uid() and role in ('owner','manager')) then
 raise exception 'Acesso não autorizado' using errcode='42501';end if;
 update xrmovi.vehicle_mileage_rules set qr_token=gen_random_uuid(),updated_at=now()
 where company_id=cid and vehicle_id=vid returning qr_token into token;
 if token is null then raise exception 'Configure o veículo antes de gerar o QR Code';end if;
 return token;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_my_companies()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id', c.id, 'name', c.name, 'role', m.role,
    'plan', s.plan_code, 'status', s.status, 'trial_end', s.trial_end,
    'vehicle_limit', p.vehicle_limit, 'seat_limit', p.seat_limit,
    'logo_path', c.logo_path, 'logo_url', c.logo_url
  )), '[]'::jsonb)
  FROM xrmovi.memberships m
  JOIN xrmovi.companies c ON c.id = m.company_id
  JOIN xrmovi.subscriptions s ON s.company_id = c.id
  JOIN xrmovi.plans p ON p.code = s.plan_code
  WHERE m.user_id = (SELECT auth.uid())
$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_my_vehicles(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ begin perform public.xrmovi_assert_company_access(cid); return (
select coalesce(jsonb_agg(jsonb_build_object('id',v.id,'plate',v.plate,'model',v.model,'brand',v.brand,'category',v.category,'manufacture_year',v.manufacture_year,'model_year',v.model_year,'odometer_value',v.odometer_value,'unit_name',v.unit_name,'notes',v.notes,'status',v.status,'contract_id',v.contract_id,'driver_id',v.driver_id,'driver_name',d.name) order by v.created_at desc),'[]'::jsonb)
from xrmovi.vehicles v left join xrmovi.drivers d on d.id=v.driver_id and d.company_id=v.company_id where v.company_id=cid and exists(select 1 from xrmovi.memberships m where m.company_id=cid and m.user_id=(select auth.uid()))
); end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_onboarding_complete(company_name text, contract_name text, chosen_plan text, contract_client text DEFAULT ''::text, contract_code text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 uid uuid:=auth.uid();
 c uuid; aid uuid; plan xrmovi.plans%rowtype; contract_id uuid;
 existing_account xrmovi.billing_accounts%rowtype;
begin
 if uid is null then raise exception 'Você precisa entrar na sua conta.' using errcode='42501';end if;
 if chosen_plan !~ '^fleet_([5-9]|[1-9][0-9]|100)$' then
  raise exception 'Novo cadastro requer o valor atualizado por veículo.' using errcode='22023';
 end if;
 if length(trim(coalesce(company_name,''))) not between 2 and 160
 or (contract_name is not null and length(trim(contract_name)) not between 2 and 160)
 or length(coalesce(contract_client,''))>160 or length(coalesce(contract_code,''))>60
 then raise exception 'Verifique os dados da empresa e do contrato.' using errcode='22023';end if;
 select * into plan from xrmovi.plans p where p.code=chosen_plan and p.active and p.monthly_brl is not null and p.company_limit>=1 and p.contract_limit>=1;
 if not found then raise exception 'Plano comercial indisponível.' using errcode='22023';end if;
 perform pg_advisory_xact_lock(hashtext(uid::text));
 select * into existing_account from xrmovi.billing_accounts a where a.owner_id=uid for update;
 if found then
  if existing_account.status <> 'pending' or existing_account.provider_subscription_id is not null
     or existing_account.paid_through is not null or existing_account.trial_end is not null
     or exists(select 1 from xrmovi.account_companies ac where ac.account_id=existing_account.id)
     or exists(select 1 from xrmovi.billing_checkout_intents i where i.account_id=existing_account.id) then
   raise exception 'Sua conta já possui cadastro. Entre em Minha assinatura para conferir o pagamento.' using errcode='23514';
  end if;
  aid:=existing_account.id;
 else
  insert into xrmovi.billing_accounts(owner_id,plan_code,status,trial_end)
  values(uid,chosen_plan,'pending',null) returning id into aid;
 end if;
 -- An empty pending account may preexist the signup. Preserve its identifier
 -- while using the freshly quoted fleet capacity instead of its legacy default.
 if existing_account.id is not null then
  update xrmovi.billing_accounts set plan_code=chosen_plan, updated_at=now() where id=aid;
 end if;
 insert into xrmovi.companies(name) values(trim(company_name)) returning id into c;
 insert into xrmovi.subscriptions(company_id,plan_code,status,trial_end)
 values(c,chosen_plan,'pending',null);
 insert into xrmovi.account_companies(account_id,company_id) values(aid,c);
 insert into xrmovi.memberships(company_id,user_id,role) values(c,uid,'owner');
 if existing_account.id is not null then
  return jsonb_build_object('company_id',c,'contract_id',null,'account_id',aid,
   'selected_plan',chosen_plan,'status','pending','recovered',true);
 end if;
 if contract_name is not null then
  insert into xrmovi.contracts(company_id,name,client_name,contract_code)
  values(c,trim(contract_name),nullif(trim(contract_client),''),nullif(trim(contract_code),''))
  returning id into contract_id;
 end if;
 return jsonb_build_object('company_id',c,'contract_id',contract_id,'account_id',aid,'selected_plan',chosen_plan,'status','pending');
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_onboarding_snapshot(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a xrmovi.billing_accounts%rowtype; c xrmovi.companies%rowtype; k xrmovi.contracts%rowtype;
begin
 select a2.* into a from xrmovi.billing_accounts a2 join xrmovi.account_companies ac on ac.account_id=a2.id
 where ac.company_id=cid and a2.owner_id=auth.uid();
 if not found then raise exception 'Somente o titular pode gerenciar este cadastro.' using errcode='42501';end if;
 select * into c from xrmovi.companies where id=cid;
 select * into k from xrmovi.contracts where company_id=cid order by created_at limit 1;
 return jsonb_build_object('company_id',c.id,'company_name',c.name,'contract_id',k.id,'contract_name',k.name,'contract_client',k.client_name,'contract_code',k.contract_code,'plan',a.plan_code,'status',a.status);
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_onboarding_update(cid uuid, company_name text, contract_name text, chosen_plan text, contract_client text DEFAULT ''::text, contract_code text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_account_id uuid; contract_id uuid;
begin
 if auth.uid() is null then raise exception 'Autenticação necessária.' using errcode='42501';end if;
 if length(trim(coalesce(company_name,''))) not between 2 and 160
 or (contract_name is not null and length(trim(contract_name)) not between 2 and 160)
 or length(coalesce(contract_client,''))>160 or length(coalesce(contract_code,''))>60 then
 raise exception 'Verifique os dados de cadastro.' using errcode='22023';end if;
 if not exists(select 1 from xrmovi.plans where code=chosen_plan and active and monthly_brl is not null)
 then raise exception 'Plano indisponível.' using errcode='22023';end if;
 select a.id into v_account_id from xrmovi.billing_accounts a
 join xrmovi.account_companies ac on ac.account_id=a.id where ac.company_id=cid
 and a.owner_id=auth.uid() and a.status='pending'
 and a.provider_subscription_id is null
 for update of a;
 if v_account_id is null then raise exception 'Cadastro já contratado, indisponível para alterações iniciais.' using errcode='42501';end if;
 if exists(select 1 from xrmovi.billing_checkout_intents i where i.account_id=v_account_id and i.status='paid')
 then raise exception 'Existe pagamento confirmado; atualize a assinatura em vez de refazer o cadastro.' using errcode='23514';end if;
 if exists(select 1 from xrmovi.billing_checkout_intents i where i.account_id=v_account_id and i.status in ('created','pending') and i.plan_code is distinct from chosen_plan)
 then raise exception 'Há um pagamento iniciado em outro plano. Retome esse pagamento antes de alterar a assinatura.' using errcode='23514';end if;
 if exists(select 1 from xrmovi.billing_accounts a where a.id=v_account_id
  and a.plan_code ~ '^fleet_' and chosen_plan !~ '^fleet_([5-9]|[1-9][0-9]|100)$')
 then raise exception 'Planos anteriores não são oferecidos para novas contratações.' using errcode='23514'; end if;
 update xrmovi.companies set name=trim(company_name) where id=cid;
 update xrmovi.billing_accounts set plan_code=chosen_plan,updated_at=now() where id=v_account_id;
 update xrmovi.subscriptions set plan_code=chosen_plan,updated_at=now() where company_id=cid;
 select id into contract_id from xrmovi.contracts where company_id=cid order by created_at limit 1 for update;
 if contract_name is not null then
  if contract_id is null then
   insert into xrmovi.contracts(company_id,name,client_name,contract_code)
   values(cid,trim(contract_name),nullif(trim(contract_client),''),nullif(trim($6),''))
   returning id into contract_id;
  else
   update xrmovi.contracts set name=trim(contract_name),client_name=nullif(trim(contract_client),''),contract_code=nullif(trim($6),'') where id=contract_id;
  end if;
 end if;
 return jsonb_build_object('company_id',cid,'contract_id',contract_id,'account_id',v_account_id,'selected_plan',chosen_plan,'status','pending');
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_pix_lookup(p_company uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE i xrmovi.pix_payment_intents%rowtype; aid uuid;
BEGIN
 SELECT a.id INTO aid FROM xrmovi.billing_accounts a JOIN xrmovi.account_companies ac ON ac.account_id=a.id
 WHERE ac.company_id=p_company AND a.owner_id=auth.uid();
 IF aid IS NULL THEN RAISE EXCEPTION 'Não autorizado.' USING ERRCODE='42501'; END IF;
 SELECT * INTO i FROM xrmovi.pix_payment_intents WHERE account_id=aid ORDER BY created_at DESC LIMIT 1;
 IF NOT FOUND THEN RETURN NULL; END IF;
 RETURN jsonb_build_object('id',i.id,'status',i.status,'payment_id',i.provider_payment_id,
 'plan',i.plan_code,'amount',i.amount_brl,'expires_at',i.expires_at);
END $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_pix_prepare(p_company uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a xrmovi.billing_accounts%rowtype; p xrmovi.plans%rowtype; i xrmovi.pix_payment_intents%rowtype;
DECLARE nvehicles bigint; ncompanies bigint; ncontracts bigint; nseats bigint;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Faça login.' USING ERRCODE='42501'; END IF;
 SELECT ba.* INTO a FROM xrmovi.billing_accounts ba
 JOIN xrmovi.account_companies ac ON ac.account_id=ba.id
 WHERE ac.company_id=p_company AND ba.owner_id=auth.uid() FOR UPDATE OF ba;
 IF NOT FOUND THEN RAISE EXCEPTION 'Somente o titular pode pagar.' USING ERRCODE='42501'; END IF;
 IF a.status='active' AND a.paid_through>now()
  AND ((a.paid_through at time zone 'America/Sao_Paulo')::date - (now() at time zone 'America/Sao_Paulo')::date)>7 THEN
  RAISE EXCEPTION 'A renovação Pix antecipada fica disponível nos últimos 7 dias da assinatura.' USING ERRCODE='23514';
 END IF;
 IF a.provider_subscription_id IS NOT NULL AND a.provider IS DISTINCT FROM 'mercadopago_pix' THEN
  RAISE EXCEPTION 'Há assinatura por cartão ativa. Não é possível emitir Pix.' USING ERRCODE='23514';
 END IF;
 IF EXISTS(SELECT 1 FROM xrmovi.billing_checkout_intents c WHERE c.account_id=a.id AND c.status IN('pending','created')) THEN
  RAISE EXCEPTION 'É necessário encerrar a tentativa de cartão antes de emitir Pix.' USING ERRCODE='23514';
 END IF;
 SELECT * INTO p FROM xrmovi.plans WHERE code=a.plan_code AND active AND monthly_brl>0;
 IF NOT FOUND THEN RAISE EXCEPTION 'Plano indisponível.'; END IF;
 SELECT count(*) INTO ncompanies FROM xrmovi.account_companies WHERE account_id=a.id;
 SELECT count(*) INTO ncontracts FROM xrmovi.contracts c JOIN xrmovi.account_companies ac ON ac.company_id=c.company_id WHERE ac.account_id=a.id;
 SELECT count(*) INTO nvehicles FROM xrmovi.vehicles v JOIN xrmovi.account_companies ac ON ac.company_id=v.company_id WHERE ac.account_id=a.id;
 SELECT count(DISTINCT m.user_id) INTO nseats FROM xrmovi.memberships m JOIN xrmovi.account_companies ac ON ac.company_id=m.company_id WHERE ac.account_id=a.id;
 IF (p.company_limit IS NOT NULL AND ncompanies>p.company_limit) OR
 (p.contract_limit IS NOT NULL AND ncontracts>p.contract_limit) OR
 (p.vehicle_limit IS NOT NULL AND nvehicles>p.vehicle_limit) OR
 (p.seat_limit IS NOT NULL AND nseats>p.seat_limit) THEN
 RAISE EXCEPTION 'A frota excede os limites do plano.' USING ERRCODE='23514'; END IF;
 SELECT * INTO i FROM xrmovi.pix_payment_intents
 WHERE account_id=a.id AND status IN('created','pending') AND expires_at>now()
 ORDER BY created_at DESC LIMIT 1 FOR UPDATE;
 IF FOUND THEN RETURN jsonb_build_object('id',i.id,'payment_id',i.provider_payment_id,'amount',i.amount_brl,'plan',i.plan_code,'expires_at',i.expires_at,'reused',true); END IF;
 INSERT INTO xrmovi.pix_payment_intents(account_id,company_id,plan_code,amount_brl)
 VALUES(a.id,p_company,p.code,p.monthly_brl) RETURNING * INTO i;
 RETURN jsonb_build_object('id',i.id,'payment_id',null,'amount',i.amount_brl,'plan',i.plan_code,'expires_at',i.expires_at,'reused',false);
END $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_pix_revoke(p_id uuid, p_payment text, p_status text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE i xrmovi.pix_payment_intents%rowtype;
BEGIN
 IF (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501';END IF;
 IF p_status NOT IN ('refunded','charged_back') THEN RAISE EXCEPTION 'Status inválido.';END IF;
 SELECT * INTO i FROM xrmovi.pix_payment_intents WHERE id=p_id FOR UPDATE;
 IF NOT FOUND OR i.provider_payment_id IS DISTINCT FROM p_payment THEN RAISE EXCEPTION 'Pagamento divergente.';END IF;
 IF i.status=p_status THEN RETURN true; END IF;
 IF i.status<>'paid' THEN RETURN false; END IF;
 UPDATE xrmovi.pix_payment_intents SET status=p_status,updated_at=now() WHERE id=i.id;
 UPDATE xrmovi.billing_accounts SET status='past_due',paid_through=least(coalesce(paid_through,now()),now()),updated_at=now()
 WHERE id=i.account_id AND provider='mercadopago_pix' AND provider_subscription_id='pix:'||p_payment;
 UPDATE xrmovi.subscriptions s SET status='past_due',paid_through=least(coalesce(paid_through,now()),now()),updated_at=now()
 WHERE s.company_id IN(SELECT company_id FROM xrmovi.account_companies WHERE account_id=i.account_id)
 AND s.provider_subscription_id='pix:'||p_payment;
 RETURN true;
END $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_pix_settle(p_id uuid, p_payment text, p_amount numeric, p_approved timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE i xrmovi.pix_payment_intents%rowtype; a xrmovi.billing_accounts%rowtype; due timestamptz;
BEGIN
 IF (auth.jwt()->>'role') IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
 IF p_approved IS NULL OR p_approved>now()+interval '10 minutes' OR p_approved<now()-interval '60 days' THEN RAISE EXCEPTION 'Data inválida.'; END IF;
 SELECT * INTO i FROM xrmovi.pix_payment_intents WHERE id=p_id FOR UPDATE;
 IF NOT FOUND OR i.provider_payment_id IS DISTINCT FROM p_payment OR i.amount_brl IS DISTINCT FROM p_amount THEN
  RAISE EXCEPTION 'Pix não corresponde ao pedido.' USING ERRCODE='23514'; END IF;
 IF i.status='paid' THEN RETURN jsonb_build_object('status','duplicate','paid_at',i.paid_at); END IF;
 IF i.status NOT IN('pending','created') THEN RAISE EXCEPTION 'Pedido não pode ser liquidado.'; END IF;
 SELECT * INTO a FROM xrmovi.billing_accounts WHERE id=i.account_id FOR UPDATE;
 IF a.plan_code<>i.plan_code THEN RAISE EXCEPTION 'Plano alterado depois da emissão do Pix.'; END IF;
 IF a.provider_subscription_id IS NOT NULL AND a.provider IS DISTINCT FROM 'mercadopago_pix' THEN RAISE EXCEPTION 'Assinatura de cartão vinculada.'; END IF;
 IF EXISTS(SELECT 1 FROM xrmovi.billing_checkout_intents ci WHERE ci.account_id=a.id AND ci.status IN('created','pending','paid')) THEN
  RAISE EXCEPTION 'Existe cobrança recorrente concorrente.'; END IF;
 due:=greatest(coalesce(a.paid_through,now()),now())+interval '1 month';
 UPDATE xrmovi.billing_accounts SET status='active',provider='mercadopago_pix',
 provider_subscription_id='pix:'||p_payment, paid_through=due,updated_at=now() WHERE id=a.id;
 UPDATE xrmovi.subscriptions SET status='active',provider_subscription_id='pix:'||p_payment,paid_through=due,updated_at=now()
 WHERE company_id IN(SELECT company_id FROM xrmovi.account_companies WHERE account_id=a.id);
 UPDATE xrmovi.pix_payment_intents SET status='paid',paid_at=p_approved,updated_at=now() WHERE id=i.id;
 RETURN jsonb_build_object('status','paid','paid_through',due);
END $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_platform_is_admin()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select auth.uid() is not null and exists (
    select 1 from xrmovi.platform_admins p where p.user_id = auth.uid()
  )
$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_presence_ping()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception 'Autenticação necessária' using errcode='42501';
  end if;
  insert into xrmovi.user_presence (user_id, last_seen_at)
  values (v_user, now())
  on conflict (user_id) do update set last_seen_at = excluded.last_seen_at
    where xrmovi.user_presence.last_seen_at < excluded.last_seen_at - interval '30 seconds';
end;
$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_qr_service_submit(token uuid, p_kind text, p_driver text, p_date date, p_meter numeric, p_liters numeric, p_cost numeric, p_station text, p_oil_type text, p_notes text, p_photo text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v record; new_id uuid; recent integer;
begin
 select r.company_id,r.vehicle_id into v from xrmovi.vehicle_mileage_rules r
 where r.qr_token=token and xrmovi.company_is_paid(r.company_id);
 if not found then raise exception 'QR Code inválido ou acesso indisponível'; end if;
 if p_kind not in ('fuel','oil') or length(trim(coalesce(p_driver,''))) not between 2 and 100 or p_date is null or p_date>current_date or p_date<current_date-365 or p_meter is null or p_meter<0 or p_meter>10000000 then raise exception 'Dados inválidos'; end if;
 if p_kind='fuel' and (p_liters is null or p_liters<=0 or p_liters>10000 or p_cost is null or p_cost<0 or p_cost>1000000 or length(trim(coalesce(p_station,'')))<2) then raise exception 'Confira litros, valor e posto';end if;
 if p_kind='oil' and length(trim(coalesce(p_oil_type,'')))<2 then raise exception 'Informe o tipo de óleo';end if;
 -- Match the exact newly uploaded QR proof to the token's vehicle.
 if p_photo is null or p_photo !~ ('^qr-services/' || v.vehicle_id::text ||
   '/[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}[.](jpg|png|webp)$')
   or not exists (
      select 1 from storage.objects o where o.bucket_id='xrmovi-odometer-proof'
        and o.name=p_photo
        and (o.metadata->>'size')::bigint between 100 and 5242880
   ) then raise exception 'Comprovante inválido' using errcode='22023'; end if;
 -- Row lock makes quota atomic under concurrent requests, even across tokens.
 perform 1 from xrmovi.vehicles ve where ve.id=v.vehicle_id and ve.company_id=v.company_id for update;
 if not found then raise exception 'Veículo inválido' using errcode='22023'; end if;
 select count(*) into recent from xrmovi.driver_service_submissions s
    where s.vehicle_id=v.vehicle_id and s.created_at>now()-interval '1 hour';
 if recent>=12 then
   raise exception 'Limite de comprovantes por veículo atingido. Tente mais tarde.' using errcode='22023';
 end if;
 insert into xrmovi.driver_service_submissions(company_id,vehicle_id,kind,driver_name,event_date,meter,liters,total_cost,station,oil_type,notes,photo_path)
 values(v.company_id,v.vehicle_id,p_kind,trim(p_driver),p_date,p_meter,p_liters,p_cost,left(trim(p_station),150),left(trim(p_oil_type),150),left(trim(p_notes),1000),p_photo) returning id into new_id;
 return new_id;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_qr_submit(token uuid, p_meter numeric, p_driver text, p_photo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v xrmovi.vehicles%rowtype; rule xrmovi.vehicle_mileage_rules%rowtype;
 previous timestamptz; days numeric; limit_km numeric;
 reason text; status_ text; recent integer;
begin
 if token is null or p_meter is null or p_meter::text in ('NaN','Infinity','-Infinity')
 or p_meter<0 or p_meter>10000000
 or length(trim(coalesce(p_driver,'')))<2 or length(trim(coalesce(p_driver,'')))>100
 or p_photo is null or length(p_photo)>350 or p_photo !~ '^[-a-z0-9/]+[.](jpg|jpeg|png|webp)$' then
  raise exception 'Dados inválidos para o envio' using errcode='22023';end if;
 select * into rule from xrmovi.vehicle_mileage_rules where qr_token=token;
 if not found then raise exception 'QR Code inválido ou cancelado' using errcode='22023';end if;
 if not xrmovi.company_is_paid(rule.company_id) then raise exception 'QR Code indisponível: assinatura não paga.' using errcode='42501';end if;
 -- Reject filenames from other vehicles or nonexistent files.
 if p_photo !~ ('^qr/' || rule.vehicle_id::text ||
   '/[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}[.](jpg|png|webp)$')
   or not exists(
      select 1 from storage.objects o where o.bucket_id='xrmovi-odometer-proof'
        and o.name=p_photo
        and (o.metadata->>'size')::bigint between 100 and 5242880
   ) then raise exception 'Foto inválida ou inexistente' using errcode='22023';end if;
 -- Lock vehicle before counting, avoiding concurrent 6/hour bypass.
 select * into v from xrmovi.vehicles where id=rule.vehicle_id and company_id=rule.company_id for update;
 if not found then raise exception 'Veículo inválido' using errcode='22023'; end if;
 select count(*) into recent from xrmovi.odometer_reports
 where vehicle_id=rule.vehicle_id and source='qr' and submitted_at>now()-interval '1 hour';
 if recent>=6 then raise exception 'Limite de envios atingido. Tente novamente mais tarde.';end if;
 previous:=coalesce(rule.last_meter_at,v.created_at);
 days:=greatest(1,extract(epoch from(now()-previous))/86400);
 limit_km:=rule.weekly_max_km*greatest(1,days/7);
 reason:=case when p_meter<coalesce(v.odometer_value,0) then 'Leitura inferior à quilometragem confirmada'
  when p_meter-coalesce(v.odometer_value,0)>limit_km then 'Quilometragem acima do limite semanal configurado'
  else null end;
 status_:='pending';
 reason:=coalesce(reason,'Aguardando aprovação do gestor e conferência da foto');
 insert into xrmovi.odometer_reports(
   company_id,vehicle_id,meter,source,driver_name,photo_path,status,alert_reason,
   applied_meter,baseline_meter,submitted_by
 ) values(
   rule.company_id,rule.vehicle_id,p_meter,'qr',left(trim(p_driver),100),p_photo,status_,reason,
   case when reason is null then p_meter else null end,v.odometer_value,null
 );
 -- Leituras do motorista permanecem pendentes até decisão autenticada do gestor.
 return jsonb_build_object('status',status_,'reason',reason);
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_qr_vehicle_info(token uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v jsonb;
begin
 select jsonb_build_object('id',v.id,'plate',v.plate,'model',v.model,'category',v.category) into v
 from xrmovi.vehicle_mileage_rules r join xrmovi.vehicles v on v.id=r.vehicle_id and v.company_id=r.company_id
 where r.qr_token=token and xrmovi.company_is_paid(r.company_id);
 return v;
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_request_plan(cid uuid, chosen_plan text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare current_plan text; request_id uuid;
begin

if not exists(select 1 from xrmovi.memberships where company_id=cid and user_id=(select auth.uid()) and role='owner') then raise exception 'Not authorized';end if;
if not exists(select 1 from xrmovi.plans where code=chosen_plan and active) then raise exception 'Invalid plan';end if;
select plan_code into current_plan from xrmovi.subscriptions where company_id=cid for update;
if current_plan=chosen_plan then raise exception 'This is already your plan';end if;
update xrmovi.plan_requests set status='canceled' where company_id=cid and status='awaiting_checkout';
insert into xrmovi.plan_requests(company_id,requested_plan,requested_by) values(cid,chosen_plan,(select auth.uid())) returning id into request_id;
return jsonb_build_object('request_id',request_id,'status','awaiting_checkout','message','Plano selecionado. A ativação requer pagamento confirmado.');
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_save_vehicle(cid uuid, p_id uuid, p_plate text, p_brand text, p_model text, p_category text, p_manufacture_year integer, p_model_year integer, p_odometer numeric, p_unit text, p_notes text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare lim integer; state text; deadline timestamptz; vid uuid;
begin
 perform public.xrmovi_assert_company_access(cid);
if not exists(select 1 from xrmovi.memberships where company_id=cid and user_id=(select auth.uid()) and role in ('owner','manager')) then raise exception 'Not authorized'; end if;
select p.vehicle_limit,s.status,s.trial_end into lim,state,deadline from xrmovi.subscriptions s join xrmovi.plans p on p.code=s.plan_code where s.company_id=cid for update of s;
-- Entitlement enforced by xrmovi_assert_company_access.
if p_id is null and lim is not null and (select count(*) from xrmovi.vehicles where company_id=cid)>=lim then raise exception 'Vehicle limit exceeded';end if;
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

CREATE OR REPLACE FUNCTION public.xrmovi_set_checkout_capacity(cid uuid, p_count integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a xrmovi.billing_accounts%rowtype; q jsonb; existing_vehicles bigint; pending_plan text;
begin
 if auth.uid() is null then
  raise exception 'Faça login para alterar sua assinatura.' using errcode='42501';
 end if;
 select ba.* into a from xrmovi.billing_accounts ba
 join xrmovi.account_companies ac on ac.account_id=ba.id
 where ac.company_id=cid and ba.owner_id=auth.uid()
 for update of ba;
 if not found then
  raise exception 'Somente o titular pode alterar a capacidade.' using errcode='42501';
 end if;
 if a.status not in ('pending','trial') or a.provider_subscription_id is not null
  or a.paid_through is not null
  or exists(select 1 from xrmovi.billing_ledger l where l.account_id=a.id)
  or exists(select 1 from xrmovi.pix_payment_intents pi where pi.account_id=a.id and pi.status='paid')
 then raise exception 'Para alterar assinatura paga, solicite uma atualização comercial.' using errcode='23514'; end if;
 q:=public.xrmovi_vehicle_quote(p_count);
 select count(*) into existing_vehicles from xrmovi.vehicles v
 join xrmovi.account_companies ac on ac.company_id=v.company_id
 where ac.account_id=a.id;
 if existing_vehicles>(q->>'vehicle_limit')::integer then
  raise exception 'Quantidade contratada insuficiente para os veículos já cadastrados.' using errcode='23514'; end if;
 select i.plan_code into pending_plan from xrmovi.billing_checkout_intents i
 where i.account_id=a.id and i.status in ('created','pending')
 order by i.created_at desc limit 1;
 if pending_plan is not null and pending_plan is distinct from q->>'code' then
  raise exception 'Já existe uma tentativa de cartão iniciada. Retome a cobrança original antes de alterar o valor.' using errcode='23514'; end if;
 if exists(select 1 from xrmovi.pix_payment_intents pi
  where pi.account_id=a.id and pi.status in ('created','pending') and pi.expires_at>now()
  and pi.plan_code is distinct from q->>'code') then
  raise exception 'Já existe um Pix pendente de outro valor. Conclua ou aguarde a expiração antes de alterar.' using errcode='23514';
 end if;
 update xrmovi.billing_accounts set plan_code=q->>'code',updated_at=now()
 where id=a.id;
 update xrmovi.subscriptions set plan_code=q->>'code',updated_at=now()
 where company_id in(select company_id from xrmovi.account_companies where account_id=a.id);
 return q || jsonb_build_object('status',a.status,'account_id',a.id,'changed',a.plan_code is distinct from q->>'code');
end
$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_start_trial(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a xrmovi.billing_accounts%rowtype; started timestamptz:=now(); expiration timestamptz;
begin
 if auth.uid() is null then raise exception 'Faça login para experimentar o XRMOVI.' using errcode='42501'; end if;
 select ba.* into a from xrmovi.billing_accounts ba
 join xrmovi.account_companies ac on ac.account_id=ba.id
 where ac.company_id=cid and ba.owner_id=auth.uid() for update of ba;
 if not found then raise exception 'Somente o titular da conta pode iniciar o teste.' using errcode='42501'; end if;
 if a.status<>'pending' or a.trial_started_at is not null or a.trial_used_at is not null
  or a.trial_end is not null or a.paid_through is not null or a.provider_subscription_id is not null
  or exists(select 1 from xrmovi.billing_ledger l where l.account_id=a.id)
  or exists(select 1 from xrmovi.billing_checkout_intents i where i.account_id=a.id and i.status in ('created','pending','paid'))
  or exists(select 1 from xrmovi.pix_payment_intents p where p.account_id=a.id and p.status in ('pending','paid'))
 then raise exception 'O teste gratuito já foi utilizado ou existe pagamento iniciado. Verifique a contratação atual.' using errcode='23514'; end if;
 if a.plan_code !~ '^fleet_([5-9]|[1-9][0-9]|100)$' then
  raise exception 'Selecione a capacidade de veículos antes de iniciar o teste.' using errcode='22023';
 end if;
 expiration:=started+interval '7 days';
 update xrmovi.billing_accounts set status='trial',trial_started_at=started,trial_used_at=started,
  trial_end=expiration,updated_at=started where id=a.id;
 update xrmovi.subscriptions set status='trial',trial_end=expiration,updated_at=started
 where company_id in(select company_id from xrmovi.account_companies where account_id=a.id);
 return jsonb_build_object('status','trial','trial_started_at',started,
  'trial_expires_at',expiration,'server_now',started,'vehicle_limit',5,'trial_duration_days',7);
end
$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_subscription_reminder(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a xrmovi.billing_accounts%rowtype; is_owner boolean;
begin
 if auth.uid() is null or not exists(
  select 1 from xrmovi.memberships m where m.company_id=cid and m.user_id=auth.uid()
 ) then
  raise exception 'Acesso não autorizado' using errcode='42501';
 end if;
 select ba.* into a from xrmovi.billing_accounts ba
 join xrmovi.account_companies ac on ac.account_id=ba.id where ac.company_id=cid;
 if not found then return null; end if;
 is_owner:=a.owner_id=auth.uid();
 return jsonb_build_object(
  'status',a.status,'provider',a.provider,'paid_through',a.paid_through,
  'plan',a.plan_code,'owner',is_owner
 );
end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_team_list(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ begin perform public.xrmovi_assert_company_access(cid); return (
select coalesce(jsonb_agg(jsonb_build_object('role',m.role,'email',u.email,'joined_at',m.created_at) order by case when m.role='owner' then 0 else 1 end,m.created_at),'[]'::jsonb)
from xrmovi.memberships m join auth.users u on u.id=m.user_id
where m.company_id=cid and exists(select 1 from xrmovi.memberships current_member where current_member.company_id=cid and current_member.user_id=(select auth.uid()))
); end $function$;

CREATE OR REPLACE FUNCTION public.xrmovi_vehicle_quote(p_count integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_count integer; v_code text; v_cents bigint; v_price numeric(12,2); record_plan xrmovi.plans%rowtype;
begin
 if auth.uid() is null then raise exception 'Entre na sua conta para contratar.' using errcode='42501'; end if;
 if p_count is null or p_count < 1 or p_count > 100
 then raise exception 'Informe uma quantidade válida de veículos (1 a 100).' using errcode='22023'; end if;
 v_count:=greatest(5,p_count);
 v_code:='fleet_'||v_count::text;
 -- One single commercial price curve with exact integer-cent rounding.
 -- 1..5: 19.90; 6..10: +4.00/vehicle;
 -- 11..40: +40.00 distributed over 30 vehicles;
 -- 41..100: +70.00 distributed over 60 vehicles.
 -- Rounding is cumulative, never per-vehicle, so all boundary prices match exactly.
 v_cents:=case
  when v_count<=5 then 1990
  when v_count<=10 then 1990+(v_count-5)*400
  when v_count<=40 then 3990+round((v_count-10)::numeric*4000/30)::bigint
  else 7990+round((v_count-40)::numeric*7000/60)::bigint
 end;
 v_price:=(v_cents::numeric/100)::numeric(12,2);
 insert into xrmovi.plans(code,title,vehicle_limit,seat_limit,company_limit,contract_limit,monthly_brl,active)
 values(v_code,'XRMOVI · '||v_count||' veículos',v_count,1000000,1000000,1000000,v_price,true)
 on conflict (code) do nothing;
 select * into record_plan from xrmovi.plans where code=v_code and active;
 if record_plan.code is null or record_plan.vehicle_limit<>v_count
   or record_plan.monthly_brl<>v_price
 then raise exception 'Tabela de preços inconsistente; a contratação foi interrompida.' using errcode='23514'; end if;
 return jsonb_build_object('code',v_code,'title',record_plan.title,
  'vehicle_limit',v_count,'included_vehicles',5,
  'additional_vehicles',greatest(0,v_count-5),'base_cents',1990,
  'additional_total_cents',v_cents-1990,'monthly_cents',v_cents,
  'pricing_model','tiered_exact_vehicle_v2',
  'monthly_brl',record_plan.monthly_brl,'company_limit',record_plan.company_limit,
  'contract_limit',record_plan.contract_limit,'seat_limit',record_plan.seat_limit);
end
$function$;

CREATE OR REPLACE FUNCTION public.xrmovi_vehicle_save_with_driver(cid uuid, p_id uuid, p_plate text, p_brand text, p_model text, p_category text, p_manufacture_year integer, p_model_year integer, p_odometer numeric, p_unit text, p_notes text, p_driver uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare vid uuid; previous_driver uuid;is_active boolean;
begin
 perform public.xrmovi_assert_company_access(cid);
 if not exists(select 1 from xrmovi.memberships where company_id=cid and user_id=(select auth.uid()) and role in ('owner','manager')) then raise exception 'Not authorized' using errcode='42501';end if;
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
 perform public.xrmovi_assert_company_access(cid);
 if not exists (
  select 1 from xrmovi.memberships
  where company_id=cid and user_id=operator_id and role in ('owner','manager')
 ) then raise exception 'Somente proprietários e gestores podem alterar o status.' using errcode='42501';end if;
 if p_status is null or p_status not in ('Ativo','Manutenção','Inativo') then
  raise exception 'Situação inválida. Escolha Ativo, Manutenção ou Inativo.' using errcode='22023';
 end if;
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

CREATE OR REPLACE FUNCTION xrmovi.company_is_paid(cid uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
select exists(
 select 1
 from xrmovi.account_companies ac
 join xrmovi.billing_accounts a on a.id=ac.account_id
 where ac.company_id=cid
 and not exists(select 1 from xrmovi.client_access ca where ca.account_id=a.id and ca.blocked)
 and (
  (
   a.status in ('active','canceled') and a.paid_through>now()
   and (
    (a.provider='mercadopago' and a.provider_subscription_id is not null
      and exists(select 1 from xrmovi.billing_ledger l where l.account_id=a.id and l.provider='mercadopago'))
    or
    (a.provider='mercadopago_pix' and a.provider_subscription_id like 'pix:%'
      and exists(select 1 from xrmovi.pix_payment_intents i where i.account_id=a.id and i.status='paid'
        and 'pix:'||i.provider_payment_id=a.provider_subscription_id))
   )
  )
  or (a.status='trial' and a.trial_started_at is not null
      and a.trial_end>now())
  or exists (
   select 1 from xrmovi.manual_access_grants g
   where g.account_id=a.id and g.revoked_at is null and g.valid_until>now()
  )
 )
);
$function$;

CREATE OR REPLACE FUNCTION xrmovi.enforce_account_quota()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare aid uuid; cap integer; used_count integer; kind text; status text; trial_end timestamptz;
begin
 if tg_table_name='account_companies' then
   aid:=new.account_id; kind:='company';
 elsif tg_table_name='memberships' then
   select ac.account_id into aid from xrmovi.account_companies ac where ac.company_id=new.company_id;
   kind:='seat';
 elsif tg_table_name='contracts' then
   select ac.account_id into aid from xrmovi.account_companies ac where ac.company_id=new.company_id;
   kind:='contract';
 elsif tg_table_name='vehicles' then
   select ac.account_id into aid from xrmovi.account_companies ac where ac.company_id=new.company_id;
   kind:='vehicle';
 end if;
 if aid is null then
   raise exception 'Conta de assinatura não localizada.' using errcode='23514';
 end if;
 -- Serializa inclusões simultâneas em empresas diferentes da mesma assinatura.
 perform 1 from xrmovi.billing_accounts a where a.id=aid for update;
 select a.status,a.trial_end,
   case kind when 'company' then p.company_limit when 'seat' then p.seat_limit
     when 'contract' then p.contract_limit when 'vehicle' then p.vehicle_limit end
 into status,trial_end,cap from xrmovi.billing_accounts a join xrmovi.plans p on p.code=a.plan_code where a.id=aid;
 if status not in ('pending','trial','active') or (status='trial' and (trial_end is null or trial_end<=now())) then
   raise exception 'Assinatura inativa. Consulte os planos.' using errcode='23514';
 end if;

 -- During the free evaluation, the shared fleet limit is five vehicles,
 -- independently of the customer's eventual paid capacity.
 if status='trial' and kind='vehicle' then cap:=least(coalesce(cap,5),5); end if;
 if status='pending' then
   -- At signup only the first company, its owner and one initial contract are permitted.
   -- This does not grant any fleet operation; access remains gated by paid ledger records.
   if kind='vehicle' then raise exception 'Aguarde a confirmação do pagamento para cadastrar veículos.' using errcode='42501';end if;
   if kind='company' and exists(select 1 from xrmovi.account_companies ac where ac.account_id=aid)
   then raise exception 'Pague a assinatura para adicionar empresas.' using errcode='42501';end if;
   if kind='contract' and exists(select 1 from xrmovi.contracts c join xrmovi.account_companies ac on ac.company_id=c.company_id where ac.account_id=aid)
   then raise exception 'Pague a assinatura para adicionar contratos.' using errcode='42501';end if;
   if kind='seat' and ((to_jsonb(new)->>'role') is distinct from 'owner'
     or not exists(select 1 from xrmovi.billing_accounts a where a.id=aid and a.owner_id=(to_jsonb(new)->>'user_id')::uuid)
     or exists(select 1 from xrmovi.memberships m join xrmovi.account_companies ac on ac.company_id=m.company_id where ac.account_id=aid))
   then raise exception 'Pague a assinatura para adicionar usuários.' using errcode='42501';end if;
 end if;
 if cap is not null then

   if kind='company' then
      select count(*) into used_count from xrmovi.account_companies where account_id=aid;
   elsif kind='seat' then
      if exists(
       select 1 from xrmovi.memberships m join xrmovi.account_companies ac on ac.company_id=m.company_id
       where ac.account_id=aid and m.user_id=new.user_id
      ) then return new; end if;
      select count(distinct m.user_id) into used_count from xrmovi.memberships m
       join xrmovi.account_companies ac on ac.company_id=m.company_id where ac.account_id=aid;
   elsif kind='contract' then
      select count(*) into used_count from xrmovi.contracts c
       join xrmovi.account_companies ac on ac.company_id=c.company_id where ac.account_id=aid;
   else
      select count(*) into used_count from xrmovi.vehicles v
       join xrmovi.account_companies ac on ac.company_id=v.company_id where ac.account_id=aid;
   end if;
   if used_count>=cap then
     raise exception 'Limite de % atingido (%). Amplie o plano.', kind, cap using errcode='23514';
   end if;
 end if;
 return new;
end $function$;

CREATE OR REPLACE FUNCTION xrmovi.registry_capture()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
 if tg_op='INSERT' or to_jsonb(old) is distinct from to_jsonb(new) then
  insert into xrmovi.registry_changes(company_id,entity,record_id,actor_id,before_data,after_data)
  values(new.company_id,tg_table_name,new.id,(select auth.uid()),case when tg_op='INSERT' then null else to_jsonb(old) end,to_jsonb(new));
 end if;return new;
end $function$;

CREATE OR REPLACE FUNCTION xrmovi.registry_revision()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
 if (to_jsonb(new)-'revision'-'updated_at') is distinct from (to_jsonb(old)-'revision'-'updated_at') then new.revision:=old.revision+1;new.updated_at:=now();else new.revision:=old.revision;new.updated_at:=old.updated_at;end if;
 return new;
end $function$;

CREATE OR REPLACE FUNCTION xrmovi.sync_company_logo_url()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  NEW.logo_url := CASE
    WHEN NEW.logo_path IS NULL THEN NULL
    ELSE 'http://127.0.0.1:54321/storage/v1/object/authenticated/xrmovi-company-logos/' || NEW.logo_path
  END;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION xrmovi.vehicle_driver_capture()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
 if old.driver_id is distinct from new.driver_id then
 insert into xrmovi.registry_changes(company_id,entity,record_id,actor_id,before_data,after_data)
 values(new.company_id,'vehicle_driver',new.id,(select auth.uid()),jsonb_build_object('driver_id',old.driver_id),jsonb_build_object('driver_id',new.driver_id));end if;return new;
end $function$;

SET check_function_bodies = on;

REVOKE ALL ON FUNCTION "public"."xrmovi_access_status"(cid uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_access_status"(cid uuid) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_account_add_company"(cid uuid, company_name text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_account_add_company"(cid uuid, company_name text) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_account_add_member"(cid uuid, member_email text, member_role text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_account_add_member"(cid uuid, member_email text, member_role text) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_account_overview"(cid uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_account_overview"(cid uuid) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_account_request_plan"(cid uuid, chosen_plan text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_account_request_plan"(cid uuid, chosen_plan text) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_add_vehicle"(cid uuid, p_plate text, p_model text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_add_vehicle"(cid uuid, p_plate text, p_model text) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_admin_commercial_label_set"(p_account uuid, p_classification text, p_reason text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_admin_commercial_label_set"(p_account uuid, p_classification text, p_reason text) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_assert_company_access"(cid uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_assert_company_access"(cid uuid) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_attachment_access"(p_path text, p_write boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_attachment_access"(p_path text, p_write boolean) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_billing_cancel_record"(p_actor uuid, p_account uuid, p_preapproval text, p_channel text, p_reason text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_billing_cancel_record"(p_actor uuid, p_account uuid, p_preapproval text, p_channel text, p_reason text) TO "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_billing_cancel_target"(p_actor uuid, p_account uuid, p_company uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_billing_cancel_target"(p_actor uuid, p_account uuid, p_company uuid) TO "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_billing_pending_for_worker"(p_limit integer) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_billing_pending_for_worker"(p_limit integer) TO "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_billing_pilot_allowed"() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_billing_pilot_allowed"() TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_can_access_doc_path"(path text, write_access boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_can_access_doc_path"(path text, write_access boolean) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_can_access_odometer_photo"(p_path text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_can_access_odometer_photo"(p_path text) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_ceo_set_status"(cid uuid, new_status text, reason text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_ceo_set_status"(cid uuid, new_status text, reason text) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_checkout_attach"(intent_id uuid, preapproval_id text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_checkout_attach"(intent_id uuid, preapproval_id text) TO "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_checkout_prepare"(cid uuid, chosen_plan text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_checkout_prepare"(cid uuid, chosen_plan text) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_checkout_provider_status"(preapproval_id text, new_status text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_checkout_provider_status"(preapproval_id text, new_status text) TO "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_checkout_reconcile_lookup"(cid uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_checkout_reconcile_lookup"(cid uuid) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_checkout_settle"(intent_id uuid, preapproval_id text, invoice_id text, payment_id text, paid_amount numeric, payment_date timestamp with time zone) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_checkout_settle"(intent_id uuid, preapproval_id text, invoice_id text, payment_id text, paid_amount numeric, payment_date timestamp with time zone) TO "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_client_account_allowed"(cid uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_client_account_allowed"(cid uuid) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_create_company"(company_name text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_create_company"(company_name text) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_driver_save"(cid uuid, p_id uuid, p_name text, p_phone text, p_cnh text, p_category text, p_expires date, p_active boolean, p_notes text, expected_revision integer) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_driver_save"(cid uuid, p_id uuid, p_name text, p_phone text, p_cnh text, p_category text, p_expires date, p_active boolean, p_notes text, expected_revision integer) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_driver_service_review"(cid uuid, submission_id uuid, decision text, reason text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_driver_service_review"(cid uuid, submission_id uuid, decision text, reason text) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_drivers_list"(cid uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_drivers_list"(cid uuid) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_fuel_file_access"(object_name text, need_write boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_fuel_file_access"(object_name text, need_write boolean) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_list_plans"() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_list_plans"() TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_logo_access"(object_name text, need_write boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_logo_access"(object_name text, need_write boolean) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_maintenance_file_access"(object_name text, need_write boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_maintenance_file_access"(object_name text, need_write boolean) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_mileage_qr_rotate"(cid uuid, vid uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_mileage_qr_rotate"(cid uuid, vid uuid) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_my_companies"() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_my_companies"() TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_my_vehicles"(cid uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_my_vehicles"(cid uuid) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_onboarding_complete"(company_name text, contract_name text, chosen_plan text, contract_client text, contract_code text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_onboarding_complete"(company_name text, contract_name text, chosen_plan text, contract_client text, contract_code text) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_onboarding_snapshot"(cid uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_onboarding_snapshot"(cid uuid) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_onboarding_update"(cid uuid, company_name text, contract_name text, chosen_plan text, contract_client text, contract_code text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_onboarding_update"(cid uuid, company_name text, contract_name text, chosen_plan text, contract_client text, contract_code text) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_pix_lookup"(p_company uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_pix_lookup"(p_company uuid) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_pix_prepare"(p_company uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_pix_prepare"(p_company uuid) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_pix_revoke"(p_id uuid, p_payment text, p_status text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_pix_revoke"(p_id uuid, p_payment text, p_status text) TO "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_pix_settle"(p_id uuid, p_payment text, p_amount numeric, p_approved timestamp with time zone) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_pix_settle"(p_id uuid, p_payment text, p_amount numeric, p_approved timestamp with time zone) TO "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_platform_is_admin"() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_platform_is_admin"() TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_presence_ping"() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_presence_ping"() TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_qr_service_submit"(token uuid, p_kind text, p_driver text, p_date date, p_meter numeric, p_liters numeric, p_cost numeric, p_station text, p_oil_type text, p_notes text, p_photo text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_qr_service_submit"(token uuid, p_kind text, p_driver text, p_date date, p_meter numeric, p_liters numeric, p_cost numeric, p_station text, p_oil_type text, p_notes text, p_photo text) TO "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_qr_submit"(token uuid, p_meter numeric, p_driver text, p_photo text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_qr_submit"(token uuid, p_meter numeric, p_driver text, p_photo text) TO "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_qr_vehicle_info"(token uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_qr_vehicle_info"(token uuid) TO "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_request_plan"(cid uuid, chosen_plan text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_request_plan"(cid uuid, chosen_plan text) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_save_vehicle"(cid uuid, p_id uuid, p_plate text, p_brand text, p_model text, p_category text, p_manufacture_year integer, p_model_year integer, p_odometer numeric, p_unit text, p_notes text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_save_vehicle"(cid uuid, p_id uuid, p_plate text, p_brand text, p_model text, p_category text, p_manufacture_year integer, p_model_year integer, p_odometer numeric, p_unit text, p_notes text) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_set_checkout_capacity"(cid uuid, p_count integer) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_set_checkout_capacity"(cid uuid, p_count integer) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_start_trial"(cid uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_start_trial"(cid uuid) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_subscription_reminder"(cid uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_subscription_reminder"(cid uuid) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_team_list"(cid uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_team_list"(cid uuid) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_vehicle_quote"(p_count integer) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_vehicle_quote"(p_count integer) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_vehicle_save_with_driver"(cid uuid, p_id uuid, p_plate text, p_brand text, p_model text, p_category text, p_manufacture_year integer, p_model_year integer, p_odometer numeric, p_unit text, p_notes text, p_driver uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_vehicle_save_with_driver"(cid uuid, p_id uuid, p_plate text, p_brand text, p_model text, p_category text, p_manufacture_year integer, p_model_year integer, p_odometer numeric, p_unit text, p_notes text, p_driver uuid) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "public"."xrmovi_vehicle_status_update"(cid uuid, vid uuid, p_status text, p_expected_status text, p_reason text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION "public"."xrmovi_vehicle_status_update"(cid uuid, vid uuid, p_status text, p_expected_status text, p_reason text) TO "authenticated", "service_role";
REVOKE ALL ON FUNCTION "xrmovi"."company_is_paid"(cid uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION "xrmovi"."enforce_account_quota"() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION "xrmovi"."registry_capture"() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION "xrmovi"."registry_revision"() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION "xrmovi"."sync_company_logo_url"() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION "xrmovi"."vehicle_driver_capture"() FROM PUBLIC, anon, authenticated, service_role;

-- Triggers locais e RLS do recorte catalogado.

CREATE POLICY "drivers_member_read" ON "xrmovi"."drivers" AS PERMISSIVE FOR SELECT TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM xrmovi.memberships m
  WHERE m.company_id = drivers.company_id AND m.user_id = (( SELECT auth.uid() AS uid)))));
CREATE POLICY "registry_changes_member_read" ON "xrmovi"."registry_changes" AS PERMISSIVE FOR SELECT TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM xrmovi.memberships m
  WHERE m.company_id = registry_changes.company_id AND m.user_id = (( SELECT auth.uid() AS uid)))));

CREATE TRIGGER xrmovi_quota_companies BEFORE INSERT ON xrmovi.account_companies FOR EACH ROW EXECUTE FUNCTION xrmovi.enforce_account_quota();
CREATE TRIGGER xrmovi_company_logo_url_sync BEFORE INSERT OR UPDATE OF logo_path ON xrmovi.companies FOR EACH ROW EXECUTE FUNCTION xrmovi.sync_company_logo_url();
CREATE TRIGGER xrmovi_quota_contracts BEFORE INSERT ON xrmovi.contracts FOR EACH ROW EXECUTE FUNCTION xrmovi.enforce_account_quota();
CREATE TRIGGER drivers_capture AFTER INSERT OR UPDATE ON xrmovi.drivers FOR EACH ROW EXECUTE FUNCTION xrmovi.registry_capture();
CREATE TRIGGER drivers_revision BEFORE UPDATE ON xrmovi.drivers FOR EACH ROW EXECUTE FUNCTION xrmovi.registry_revision();
CREATE TRIGGER xrmovi_quota_members BEFORE INSERT ON xrmovi.memberships FOR EACH ROW EXECUTE FUNCTION xrmovi.enforce_account_quota();
CREATE TRIGGER vehicle_driver_capture AFTER UPDATE OF driver_id ON xrmovi.vehicles FOR EACH ROW EXECUTE FUNCTION xrmovi.vehicle_driver_capture();
CREATE TRIGGER xrmovi_quota_vehicles BEFORE INSERT ON xrmovi.vehicles FOR EACH ROW EXECUTE FUNCTION xrmovi.enforce_account_quota();

-- Somente catálogo comercial de referência. Dados empresariais de clientes ausentes.

INSERT INTO xrmovi.plans (code, title, vehicle_limit, seat_limit, monthly_brl, active, company_limit, contract_limit) VALUES
  ('advanced', 'Advanced', 60, 10, '99.90', TRUE, 10, 60),
  ('business', 'Business', 30, 5, '64.90', TRUE, 5, 30),
  ('enterprise', 'Enterprise', NULL, NULL, NULL, TRUE, NULL, NULL),
  ('fleet_5', 'XRMOVI · 5 veículos', 5, 1000000, '19.90', TRUE, 1000000, 1000000),
  ('pro', 'Pro', 15, 3, '39.90', TRUE, 3, 15),
  ('start', 'Start', 5, 1, '19.90', TRUE, 1, 1);

create table xrmovi.fuel_entries (
  id uuid not null default gen_random_uuid(),
  company_id uuid not null,
  vehicle_id uuid not null,
  fueled_on date not null,
  liters numeric(12,3),
  total_cost numeric(12,2) not null,
  odometer numeric(14,1),
  station text,
  notes text,
  created_at timestamp with time zone not null default now(),
  revision integer not null default 0,
  liters_declined boolean not null default false,
  liters_declined_at timestamp with time zone,
  liters_declined_by uuid
);

create table xrmovi.fuel_entry_changes (
  id bigint generated always as identity,
  company_id uuid not null,
  fuel_id uuid not null,
  actor_id uuid not null,
  changed_at timestamp with time zone not null default now(),
  reason text not null,
  before_data jsonb not null,
  after_data jsonb not null
);

create table xrmovi.fuel_liter_omissions (
  id bigint generated always as identity,
  company_id uuid not null,
  fuel_id uuid not null,
  actor_id uuid not null,
  declared_at timestamp with time zone not null default now(),
  acknowledgement text not null default 'Optei por não informar os litros deste abastecimento e reconheço que isso compromete a confiabilidade do indicador de consumo.'::text
);

create table xrmovi.maintenance_tasks (
  id uuid not null default gen_random_uuid(),
  company_id uuid not null,
  vehicle_id uuid not null,
  title text not null,
  due_date date,
  due_meter numeric(14,1),
  status text not null default 'open'::text,
  notes text,
  completed_at timestamp with time zone,
  created_at timestamp with time zone not null default now(),
  estimated_cost numeric(12,2),
  actual_cost numeric(12,2),
  completed_meter numeric(14,1),
  revision integer not null default 0
);

create table xrmovi.record_attachments (
  id uuid not null default gen_random_uuid(),
  company_id uuid not null,
  entity_kind text not null,
  record_id uuid not null,
  vehicle_id uuid,
  original_name text not null,
  object_path text not null,
  content_type text not null,
  size_bytes bigint not null,
  uploaded_by uuid not null,
  created_at timestamp with time zone not null default now()
);

create table xrmovi.traffic_fines (
  id uuid not null default gen_random_uuid(),
  company_id uuid not null,
  vehicle_id uuid not null,
  driver_id uuid,
  notice_number text not null,
  authority text not null,
  infraction_code text,
  description text not null,
  infraction_date date not null,
  notice_date date,
  location text,
  amount numeric(12,2) not null,
  due_date date,
  driver_nomination_deadline date,
  defense_deadline date,
  points integer,
  responsibility text not null default 'undetermined'::text,
  status text not null default 'pending'::text,
  paid_on date,
  notes text,
  expense_id uuid,
  created_by uuid not null,
  updated_by uuid not null,
  revision integer not null default 1,
  created_at timestamp with time zone not null default now(),
  updated_at timestamp with time zone not null default now()
);

create table xrmovi.vehicle_expenses (
  id uuid not null default gen_random_uuid(),
  company_id uuid not null,
  vehicle_id uuid not null,
  category text not null,
  description text not null,
  expense_date date not null,
  due_date date,
  amount numeric(14,2) not null,
  paid_on date,
  notes text,
  revision integer not null default 0,
  created_at timestamp with time zone not null default now(),
  updated_at timestamp with time zone not null default now()
);

create table xrmovi.odometer_reports (
  id uuid not null default gen_random_uuid(),
  company_id uuid not null,
  vehicle_id uuid not null,
  meter numeric(12,1) not null,
  source text not null,
  driver_name text,
  photo_path text,
  status text not null,
  alert_reason text,
  submitted_at timestamp with time zone not null default now(),
  reviewed_at timestamp with time zone,
  reviewed_by uuid,
  review_note text,
  applied_meter numeric(12,1),
  baseline_meter numeric,
  submitted_by uuid,
  review_from_meter numeric
);

create table xrmovi.oil_change_history (
  id uuid not null default gen_random_uuid(),
  company_id uuid not null,
  vehicle_id uuid not null,
  completed_meter numeric(12,1) not null,
  completed_on date not null default CURRENT_DATE,
  interval_km numeric(12,1) not null,
  oil_type text,
  cost numeric(12,2),
  notes text,
  actor_id uuid,
  created_at timestamp with time zone not null default now()
);

create table xrmovi.traffic_fine_changes (
  id bigint generated always as identity primary key,
  company_id uuid not null,
  fine_id uuid not null,
  actor_id uuid not null,
  reason text not null,
  before_data jsonb,
  after_data jsonb not null,
  created_at timestamptz not null default now()
);
alter table xrmovi.traffic_fines enable row level security;
alter table xrmovi.traffic_fine_changes enable row level security;
grant select on xrmovi.traffic_fines,xrmovi.traffic_fine_changes to authenticated;

create table xrmovi.driver_service_submissions (
  id uuid not null default gen_random_uuid(),
  company_id uuid not null,
  vehicle_id uuid not null,
  kind text not null,
  driver_name text not null,
  event_date date not null,
  meter numeric not null,
  liters numeric,
  total_cost numeric,
  station text,
  oil_type text,
  notes text,
  photo_path text not null,
  status text not null,
  created_at timestamptz not null default now(),
  reviewed_at timestamp with time zone,
  reviewed_by uuid,
  review_reason text
);

create table xrmovi.fuel_receipts (
  id uuid not null default gen_random_uuid(),
  company_id uuid not null,
  fuel_id uuid not null,
  object_path text not null,
  original_name text not null,
  uploaded_by uuid not null,
  created_at timestamptz not null default now()
);

create table xrmovi.maintenance_attachments (
  id uuid not null default gen_random_uuid(),
  company_id uuid not null,
  task_id uuid not null,
  object_path text not null,
  original_name text not null,
  uploaded_by uuid not null,
  created_at timestamptz not null default now()
);

create table xrmovi.vehicle_documents (
  id uuid not null default gen_random_uuid(),
  company_id uuid not null,
  vehicle_id uuid not null,
  object_path text not null,
  original_name text not null,
  content_type text not null,
  size_bytes bigint not null,
  uploaded_by uuid not null,
  created_at timestamptz not null default now()
);
alter table storage.objects enable row level security;
grant usage on schema storage to authenticated;
grant select,insert on storage.objects to authenticated;

create table xrmovi.document_deletion_audit (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null,
  source_type text not null,
  attachment_id uuid not null,
  entity_kind text not null,
  record_id uuid not null,
  object_path text not null,
  original_name text not null,
  deleted_by uuid not null,
  deleted_at timestamptz not null default now()
);

create table xrmovi.mileage_settings (
  company_id uuid primary key,
  reminder_weekday integer not null default 1,
  updated_at timestamptz not null default now()
);
alter table xrmovi.driver_service_submissions alter column status set default 'pending';

create table xrmovi.checklist_answers (
  id uuid not null default gen_random_uuid(),
  company_id uuid not null,
  item_id uuid not null,
  order_id uuid,
  result text not null,
  notes text,
  actor uuid not null,
  created_at timestamp with time zone not null default now()
);

create table xrmovi.checklist_items (
  id uuid not null default gen_random_uuid(),
  company_id uuid not null,
  checklist_id uuid not null,
  label text not null,
  sort_order integer not null default 0,
  created_at timestamp with time zone not null default now()
);

create table xrmovi.operations_records (
  id uuid not null default gen_random_uuid(),
  company_id uuid not null,
  module text not null,
  title text not null,
  description text not null default ''::text,
  status text not null default 'aberto'::text,
  code text,
  location text,
  assigned_to text,
  due_date date,
  quantity numeric not null default 0,
  min_quantity numeric not null default 0,
  unit text,
  cost numeric not null default 0,
  linked_order_id uuid,
  created_by uuid not null,
  created_at timestamp with time zone not null default now(),
  updated_at timestamp with time zone not null default now()
);

create table xrmovi.stock_movements (
  id uuid not null default gen_random_uuid(),
  company_id uuid not null,
  material_id uuid not null,
  order_id uuid,
  kind text not null,
  quantity numeric not null,
  notes text,
  actor uuid not null,
  created_at timestamp with time zone not null default now()
);

create table xrmovi.work_orders (
  id uuid not null default gen_random_uuid(),
  company_id uuid not null,
  vehicle_id uuid,
  code text not null,
  title text not null,
  description text not null default ''::text,
  category text not null default 'frota'::text,
  priority text not null default 'media'::text,
  status text not null default 'aberta'::text,
  location text,
  assigned_to text,
  due_date date,
  estimated_cost numeric(14,2) not null default 0,
  actual_cost numeric(14,2) not null default 0,
  created_by uuid not null,
  created_at timestamp with time zone not null default now(),
  updated_at timestamp with time zone not null default now(),
  completed_at timestamp with time zone
);

create table xrmovi.maintenance_changes (
  id bigint generated always as identity primary key,
  company_id uuid not null,
  task_id uuid not null,
  actor_id uuid,
  changed_at timestamptz not null default now(),
  reason text,
  before_data jsonb not null,
  after_data jsonb not null
);
