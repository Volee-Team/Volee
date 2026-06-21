-- Regression probe for 2026_06_19_report_match_result_authz_guard.sql
-- (Critical #2: report_match_result authorization lockdown).
--
-- EXPECT: zero rows. Any row = the rating-tampering surface re-opened.
--
-- Guarantees pinned:
--   1. report_match_result is NOT executable by anon or PUBLIC.
--   2. report_match_result_impl is service_role only (no anon/authenticated/PUBLIC).
--   3. report_match_result_impl exists (the cron path's target).
--   4. auto_accept_stale_scores is not anon/authenticated/PUBLIC callable.
--
-- Behavior (verified live 2026-06-19, all rolled back):
--   anon REST -> 42501 permission denied; authenticated non-participant ->
--   'not a participant'; participant + bogus winner -> 'winner is not a
--   participant'; participant + valid winner -> success; cron no-op -> 0.
-- An aclitem text of '=X/owner' means PUBLIC has EXECUTE.

-- 1. report_match_result: no anon / no PUBLIC execute.
select 'VIOLATION: report_match_result anon/PUBLIC execute' as issue,
       p.proname, coalesce(array_to_string(p.proacl::text[], ' | '), '(default PUBLIC)') as acl
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.proname = 'report_match_result'
  and (p.proacl is null
       or exists (select 1 from unnest(p.proacl) a
                   where a::text like 'anon=%' or a::text like '=X%'))

union all

-- 2. report_match_result_impl: service_role only.
select 'VIOLATION: report_match_result_impl over-granted',
       p.proname, coalesce(array_to_string(p.proacl::text[], ' | '), '(default PUBLIC)')
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.proname = 'report_match_result_impl'
  and (p.proacl is null
       or exists (select 1 from unnest(p.proacl) a
                   where a::text like 'anon=%' or a::text like 'authenticated=%'
                      or a::text like '=X%'))

union all

-- 3. report_match_result_impl must exist.
select 'VIOLATION: report_match_result_impl missing', '(none)', ''
where not exists (
  select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = 'report_match_result_impl')

union all

-- 4. auto_accept_stale_scores: cron/service_role only.
select 'VIOLATION: auto_accept_stale_scores over-granted',
       p.proname, coalesce(array_to_string(p.proacl::text[], ' | '), '(default PUBLIC)')
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.proname = 'auto_accept_stale_scores'
  and (p.proacl is null
       or exists (select 1 from unnest(p.proacl) a
                   where a::text like 'anon=%' or a::text like 'authenticated=%'
                      or a::text like '=X%'));
