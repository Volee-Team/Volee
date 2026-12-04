-- Regression probe for 2026_06_19_privileged_rpc_lockdown.sql
--
-- EXPECT: zero rows. Any row = a privileged RPC re-opened to the wrong role
-- or a guard removed.
--
-- has_function_privilege('anon', fn, 'EXECUTE') is true if anon can run it
-- via a direct grant OR via PUBLIC, so it catches both.
--
-- Behavior verified live 2026-06-19 (all writes rolled back):
--   perform_season_reset()  -> no-op in Season 1 (ratings hash unchanged);
--   anon denied on season_reset/decay/no_show/accept; accept_open
--   impersonation -> 'cannot accept on behalf of another user'; self-accept
--   passes auth; increment_no_show non-participant -> 'not a participant';
--   double report -> +1 only (idempotent); get_email anon -> still returns.

-- 1. Must NOT be anon-executable.
select 'VIOLATION: anon can execute ' || fn as issue
from (values
  ('public.perform_season_reset()'),
  ('public.apply_activity_decay()'),
  ('public.accept_open_challenge(uuid,uuid,timestamptz,timestamptz)'),
  ('public.increment_no_show(uuid)')
) v(fn)
where has_function_privilege('anon', fn::regprocedure, 'EXECUTE')

union all

-- 2. apply_activity_decay is cron/service_role only — not even authenticated.
select 'VIOLATION: authenticated can execute apply_activity_decay'
where has_function_privilege('authenticated', 'public.apply_activity_decay()'::regprocedure, 'EXECUTE')

union all

-- 3. get_email_for_username MUST stay anon-executable (username login is pre-auth).
select 'VIOLATION: get_email_for_username lost anon execute (login broken)'
where not has_function_privilege('anon', 'public.get_email_for_username(citext)'::regprocedure, 'EXECUTE')

union all

-- 4. All five must pin search_path (no mutable search_path).
select 'VIOLATION: mutable search_path on ' || p.proname
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in ('perform_season_reset','apply_activity_decay',
                    'accept_open_challenge','increment_no_show','get_email_for_username')
  and (p.proconfig is null
       or not exists (select 1 from unnest(p.proconfig) c where c like 'search_path=%'))

union all

-- 5. Idempotency ledger column must exist.
select 'VIOLATION: challenges.no_show_counted missing'
where not exists (
  select 1 from information_schema.columns
  where table_schema = 'public' and table_name = 'challenges'
    and column_name = 'no_show_counted');
