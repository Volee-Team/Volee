-- Regression probe for 2026_06_19_lock_down_profiles_locations_rls.sql
-- (the minor-PII / anon-harvest lockdown).
--
-- EXPECT: zero rows. Any row = a permissive RLS regression that re-opens
-- profile/location reads to anon or cross-bracket. Run via execute_sql.
--
-- NOTE: run as a superuser this only audits the POLICY CONFIG (RLS itself
-- is bypassed for the postgres role). The behavioral guarantees
-- (anon -> 0 rows, adult cannot read a minor, family parent CAN read kid)
-- were verified live on 2026-06-19 with anon + authenticated tokens.

-- 1. No anon/public-facing SELECT policy on either table.
select 'VIOLATION: anon/public SELECT policy' as issue,
       tablename, policyname, roles::text as roles
from pg_policies
where schemaname = 'public'
  and tablename in ('profiles', 'player_locations')
  and cmd = 'SELECT'
  and roles::text ~ '(anon|public)'

union all

-- 2. No unrestricted authenticated SELECT (USING true) on either table.
select 'VIOLATION: USING(true) SELECT policy',
       tablename, policyname, coalesce(qual, '')
from pg_policies
where schemaname = 'public'
  and tablename in ('profiles', 'player_locations')
  and cmd = 'SELECT'
  and coalesce(qual, '') = 'true'

union all

-- 3. The scoped profiles policy must exist.
select 'VIOLATION: profiles_select_scoped missing', 'profiles', '(none)', ''
where not exists (
  select 1 from pg_policies
  where schemaname = 'public' and tablename = 'profiles'
    and policyname = 'profiles_select_scoped'
)

union all

-- 4. The self-only locations policy must exist.
select 'VIOLATION: locations_select_self missing', 'player_locations', '(none)', ''
where not exists (
  select 1 from pg_policies
  where schemaname = 'public' and tablename = 'player_locations'
    and policyname = 'locations_select_self'
);
