-- Regression probe for 2026_06_20_challenges_open_select_bracket_lockdown.sql
--
-- EXPECT: zero rows. Any row = the open-challenge read leak re-opened
-- (anon-readable open posts, or cross-bracket open posts, or the legacy
-- open_challenges table re-exposed to the world).
--
-- Config audit only (run as superuser via the management API / execute_sql).
-- Behavior verified live 2026-06-20 with impersonated anon + minor + adult
-- seats: anon -> 0 challenges, minor -> 0 open (cross-bracket closed),
-- same-bracket adult -> open visible, poster -> own visible, direct-challenge
-- participants -> still readable (no regression).

-- 1. No SELECT policy on challenges may expose open posts without an auth
--    check. The fingerprint of the old hole is `challenge_type = 'open'`
--    in a USING clause that does NOT also constrain by same_bracket_as_me.
select 'VIOLATION: challenges open posts exposed without bracket gate' as issue,
       policyname, roles::text as roles, coalesce(qual,'') as using_qual
from pg_policies
where schemaname = 'public'
  and tablename = 'challenges'
  and cmd = 'SELECT'
  and coalesce(qual, '') like '%challenge_type%'
  and coalesce(qual, '') not like '%same_bracket_as_me%'

union all

-- 2. No challenges SELECT policy may target anon/public AND expose open
--    posts. (The replacement is scoped to `authenticated`.)
select 'VIOLATION: challenges open SELECT exposed to anon/public',
       policyname, roles::text, coalesce(qual,'')
from pg_policies
where schemaname = 'public'
  and tablename = 'challenges'
  and cmd = 'SELECT'
  and roles::text ~ '(anon|public)'
  and coalesce(qual, '') like '%challenge_type%'

union all

-- 3. The replacement same-bracket open policy must exist.
select 'VIOLATION: challenges_select_open_same_bracket missing', '(none)', '', ''
where not exists (
  select 1 from pg_policies
  where schemaname = 'public' and tablename = 'challenges'
    and policyname = 'challenges_select_open_same_bracket'
)

union all

-- 4. The legacy open_challenges table must not have a USING(true) SELECT
--    policy (was anon-readable; table is empty/unused but stays locked).
select 'VIOLATION: open_challenges has USING(true) SELECT policy',
       policyname, roles::text, coalesce(qual,'')
from pg_policies
where schemaname = 'public'
  and tablename = 'open_challenges'
  and cmd = 'SELECT'
  and coalesce(qual, '') = 'true';
