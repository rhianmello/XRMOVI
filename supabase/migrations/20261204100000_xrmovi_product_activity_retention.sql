create or replace function xrmovi.prune_freemium_activity()
returns void language plpgsql security invoker set search_path = ''
as $function$
declare
  first_retained_day date := (now() at time zone 'America/Sao_Paulo')::date - 89;
begin
  delete from xrmovi.product_activity_daily where activity_day < first_retained_day;
  delete from xrmovi.free_upgrade_demand_daily where activity_day < first_retained_day;
end;
$function$;

revoke all on function xrmovi.prune_freemium_activity() from public,anon,authenticated,service_role;

do $schedule$
begin
  if exists(select from pg_extension where extname='pg_cron') then
    perform cron.schedule('xrmovi-freemium-activity-retention','11 5 * * *',
      'select xrmovi.prune_freemium_activity()');
  end if;
end;
$schedule$;
