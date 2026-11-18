-- Security audit 2026-11-18: three privilege fixes, no behaviour change for the app.
--
-- 1. doubles_notify / doubles_notify_team / doubles_run_season_drip were
--    still EXECUTE-able by authenticated (and _team by anon), so anyone could
--    send forged in-app notifications + APNs pushes to any player.
--    They are only called from triggers, cron and admin_* definer functions,
--    which run as the owner and keep working.
-- 2. auto_accept_stale_scores() (cron) was never revoked, so anon could run
--    the guard-free score finalizer on demand.
-- 3. doubles_standings lost security_invoker when 2026_09_08 / 2026_09_10
--    re-created it with CREATE OR REPLACE VIEW, so it ran as the owner and
--    skipped the bracket RLS on the doubles tables (18+/U18 wall).

begin;

revoke all on function public.doubles_notify(uuid, text, text, text, jsonb, boolean) from public, anon, authenticated;
revoke all on function public.doubles_notify_team(uuid, text, text, text, jsonb, uuid) from public, anon, authenticated;
revoke all on function public.doubles_run_season_drip() from public, anon, authenticated;
grant execute on function public.doubles_notify(uuid, text, text, text, jsonb, boolean) to service_role;
grant execute on function public.doubles_notify_team(uuid, text, text, text, jsonb, uuid) to service_role;
grant execute on function public.doubles_run_season_drip() to service_role;

revoke all on function public.auto_accept_stale_scores() from public, anon, authenticated;
grant execute on function public.auto_accept_stale_scores() to service_role;

alter view public.doubles_standings set (security_invoker = on);
revoke all on public.doubles_standings from public, anon;
grant select on public.doubles_standings to authenticated;

commit;
