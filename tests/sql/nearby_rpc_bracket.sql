-- Regression probe for 2026_06_19_nearby_rpc_definer_fix.sql
--
-- EXPECT: zero rows. Guards the discovery RPCs against two failure modes:
--   (a) reverting to SECURITY INVOKER — under the self-only player_locations
--       RLS that returns ZERO neighbours (the regression this fixed), and
--   (b) dropping the cross-bracket wall — which would surface an adult to a
--       junior (or vice-versa) in nearby/nearest discovery.
--
-- Verified live 2026-06-19: nearby_players returns a same-bracket neighbour;
-- nearest_player for an adult returns a distant ADULT, never the junior
-- sharing its coordinates; anon -> permission denied.

-- 1. Must be SECURITY DEFINER (else locked player_locations RLS -> no rows).
select 'VIOLATION: ' || p.proname || ' is not SECURITY DEFINER (discovery breaks)' as issue
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.proname in ('nearby_players','nearest_player')
  and not p.prosecdef

union all

-- 2. Cross-bracket wall must be present in the body.
select 'VIOLATION: ' || p.proname || ' missing cross-bracket wall'
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.proname in ('nearby_players','nearest_player')
  and position('= me.is_adult' in pg_get_functiondef(p.oid)) = 0

union all

-- 3. Pinned search_path.
select 'VIOLATION: ' || p.proname || ' has mutable search_path'
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.proname in ('nearby_players','nearest_player')
  and (p.proconfig is null
       or not exists (select 1 from unnest(p.proconfig) c where c like 'search_path=%'))

union all

-- 4. Not anon-executable.
select 'VIOLATION: ' || fn || ' is anon-executable'
from (values
  ('public.nearby_players(double precision,double precision,double precision)'),
  ('public.nearest_player(double precision,double precision)')
) v(fn)
where has_function_privilege('anon', fn::regprocedure, 'EXECUTE');
