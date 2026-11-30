-- Minimal disposable PostgreSQL fixture for the Freemium pricing migration.
create role anon nologin;
create role authenticated nologin;
create role service_role nologin;

create schema auth;
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid;
$$;
set request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';

create schema xrmovi;
create table xrmovi.plans (
  code text primary key,
  title text not null,
  vehicle_limit integer,
  seat_limit integer,
  monthly_brl numeric(10, 2),
  active boolean not null default true,
  company_limit integer,
  contract_limit integer,
  check ((vehicle_limit is null or vehicle_limit > 0)
     and (seat_limit is null or seat_limit > 0))
);
alter table xrmovi.plans enable row level security;
grant usage on schema xrmovi to anon, authenticated, service_role;
revoke all on table xrmovi.plans from public, anon, authenticated, service_role;

insert into xrmovi.plans
  (code, title, vehicle_limit, seat_limit, monthly_brl, company_limit, contract_limit)
values
  ('start', 'Start', 5, 1, 19.90, 1, 1),
  ('pro', 'Pro', 15, 3, 39.90, 3, 15),
  ('fleet_5', 'XRMOVI · 5 veículos', 5, 1000000, 19.90, 1000000, 1000000);
