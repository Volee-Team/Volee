-- runs-in: ci
-- grants_signed_out_and_signed_in.sql
--
-- What anon (signed out) and authenticated (signed in) can actually do in the
-- public schema, checked against the rules, not against the code:
--
-- 1. anon may execute username_available (sign-up checks a name before the
--    account exists) and nothing else. Every other anon privilege on a table,
--    view, sequence or function is a FAIL, except the known debt listed below
--    (same list as scripts/smoke/allow.txt, which checks production). When a
--    migration closes one, delete it from both lists.
-- 2. get_email_for_username returns emails, so only service_role may run it
--    (CLAUDE.md, Auth). apply_activity_decay and perform_season_reset are cron
--    jobs: no client role may run them.
-- 3. Every table a client role can touch has row level security on, and
--    every view it can read runs as the caller (security_invoker), so the
--    view can't hand out rows the tables' policies would hide.
-- 4. Every SECURITY DEFINER function a client role can run pins search_path.
-- 5. Postgres gives PUBLIC execute on every new function, and this project's
--    default privileges grant anon/authenticated on new tables and functions.
--    has_*_privilege() counts grants through PUBLIC too, so 1-4 see both.
--
-- Table privileges here are the four the API can use (SELECT, INSERT,
-- UPDATE, DELETE). Known debt not checked: Supabase's default grants also
-- give anon and authenticated TRUNCATE, REFERENCES and TRIGGER on every
-- table (first CI run, 2026-12-06). PostgREST has no way to issue those, so
-- they are unreachable from the app's key; revoke them in the same migration
-- that closes the anon table grants.
--
-- Expected: every row reads PASS.

with debt_tables(name) as (values
  ('blocks'), ('challenges'), ('doubles_challenges'), ('doubles_flex_challenges'),
  ('doubles_flex_prefs'), ('doubles_flex_requests'), ('doubles_flex_responses'),
  ('doubles_ladders'), ('doubles_match_ratings'), ('doubles_match_sets'),
  ('doubles_matches'), ('doubles_notifications'), ('doubles_seasons'),
  ('doubles_team_members'), ('doubles_teams'), ('family_groups'), ('family_members'),
  ('feedback'), ('friendships'), ('matches'), ('messages'), ('open_challenges'),
  ('player_locations'), ('profiles'), ('promo_code_submissions'), ('push_tokens'),
  ('reports'), ('season_history'), ('singles_seasons'), ('storekit_events')
),
debt_sequences(name) as (values ('storekit_events_id_seq'), ('ml_rating_history_id_seq')),
anon_ok_functions(name) as (values
  ('username_available'),
  -- debt: pure math or auth.uid()-checked; nothing private signed out
  ('accept_counter_challenge'), ('counter_challenge'), ('current_singles_season'),
  ('generate_invite_code'), ('get_conversations'), ('glicko2_f'),
  ('glicko2_glickman_worked_example_test'), ('glicko2_update_after_period'),
  ('is_family_member'), ('ml_glicko_prob'), ('ml_inflate_rd'), ('ml_score_games'),
  ('yellow_age_group')
),
rels as (
  select c.oid, c.relname, c.relkind, c.relrowsecurity,
         coalesce(c.reloptions::text[] && array['security_invoker=on','security_invoker=true'], false) as invoker
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('r','v','m','p','f','S')
    -- extension-owned objects (PostGIS spatial_ref_sys) are not ours
    and not exists (select 1 from pg_depend d where d.objid = c.oid and d.deptype = 'e')
),
fns as (
  select p.oid, p.proname, p.prosecdef, p.proconfig
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.prokind in ('f', 'p')
    and p.prorettype <> 'trigger'::regtype
    and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
),
anon_rel as (
  select r.relname, r.relkind, x.priv
  from rels r cross join (values ('SELECT'),('INSERT'),('UPDATE'),('DELETE')) x(priv)
  where r.relkind <> 'S' and has_table_privilege('anon', r.oid, x.priv)
),
anon_seq as (
  select r.relname from rels r
  where case when r.relkind = 'S' then has_sequence_privilege('anon', r.oid, 'USAGE,SELECT,UPDATE') else false end
),
anon_fn as (
  select f.proname from fns f where has_function_privilege('anon', f.oid, 'EXECUTE')
),
results(check_name, ok, detail) as (
  -- 1. anon
  select 'anon has no table/view privilege beyond the debt list',
         not exists (select 1 from anon_rel a where a.relname not in (select name from debt_tables)),
         (select string_agg(distinct relname || ':' || priv, ', ') from anon_rel
           where relname not in (select name from debt_tables))
  union all
  select 'anon has no sequence privilege beyond the debt list',
         not exists (select 1 from anon_seq where relname not in (select name from debt_sequences)),
         (select string_agg(relname, ', ') from anon_seq where relname not in (select name from debt_sequences))
  union all
  select 'anon executes only username_available (+ debt list)',
         not exists (select 1 from anon_fn where proname not in (select name from anon_ok_functions)),
         (select string_agg(distinct proname, ', ') from anon_fn
           where proname not in (select name from anon_ok_functions))
  union all
  select 'anon can still run username_available (sign-up needs it)',
         exists (select 1 from anon_fn where proname = 'username_available'), null
  -- 2. service-only functions
  union all
  select 'get_email_for_username: no client role can run it',
         not exists (select 1 from fns f where f.proname = 'get_email_for_username'
           and (has_function_privilege('anon', f.oid, 'EXECUTE')
             or has_function_privilege('authenticated', f.oid, 'EXECUTE'))), null
  union all
  select 'cron jobs (apply_activity_decay, perform_season_reset): no client role can run them',
         not exists (select 1 from fns f where f.proname in ('apply_activity_decay','perform_season_reset')
           and (has_function_privilege('anon', f.oid, 'EXECUTE')
             or has_function_privilege('authenticated', f.oid, 'EXECUTE'))),
         (select string_agg(f.proname, ', ') from fns f
           where f.proname in ('apply_activity_decay','perform_season_reset')
             and has_function_privilege('authenticated', f.oid, 'EXECUTE'))
  -- 3. RLS
  union all
  select 'every table a client role can touch has row level security',
         not exists (select 1 from rels r where r.relkind in ('r','p') and not r.relrowsecurity
           and (has_table_privilege('anon', r.oid, 'SELECT,INSERT,UPDATE,DELETE')
             or has_table_privilege('authenticated', r.oid, 'SELECT,INSERT,UPDATE,DELETE'))),
         (select string_agg(r.relname, ', ') from rels r where r.relkind in ('r','p') and not r.relrowsecurity
           and (has_table_privilege('anon', r.oid, 'SELECT,INSERT,UPDATE,DELETE')
             or has_table_privilege('authenticated', r.oid, 'SELECT,INSERT,UPDATE,DELETE')))
  union all
  select 'every view a client role can read runs as the caller',
         not exists (select 1 from rels r where r.relkind in ('v','m') and not r.invoker
           and (has_table_privilege('anon', r.oid, 'SELECT') or has_table_privilege('authenticated', r.oid, 'SELECT'))),
         (select string_agg(r.relname, ', ') from rels r where r.relkind in ('v','m') and not r.invoker
           and (has_table_privilege('anon', r.oid, 'SELECT') or has_table_privilege('authenticated', r.oid, 'SELECT')))
  -- 4. search_path on definer functions
  union all
  select 'every client-callable SECURITY DEFINER function pins search_path',
         not exists (select 1 from fns f where f.prosecdef
           and (has_function_privilege('anon', f.oid, 'EXECUTE') or has_function_privilege('authenticated', f.oid, 'EXECUTE'))
           and not exists (select 1 from unnest(coalesce(f.proconfig, '{}')) c where c like 'search_path=%')),
         (select string_agg(f.proname, ', ') from fns f where f.prosecdef
           and (has_function_privilege('anon', f.oid, 'EXECUTE') or has_function_privilege('authenticated', f.oid, 'EXECUTE'))
           and not exists (select 1 from unnest(coalesce(f.proconfig, '{}')) c where c like 'search_path=%'))
  -- the lists above must still name real objects, or a rename slips through
  union all
  select 'every debt table still exists',
         not exists (select 1 from debt_tables d where d.name not in (select relname from rels)),
         (select string_agg(name, ', ') from debt_tables where name not in (select relname from rels))
  union all
  select 'the checks saw the schema (more than 40 tables, 100 functions)',
         (select count(*) from rels where relkind = 'r') > 40 and (select count(*) from fns) > 100,
         (select count(*) from rels where relkind = 'r') || ' tables, ' || (select count(*) from fns) || ' functions'
)
select case when ok then 'PASS' else 'FAIL' end as result, check_name, detail
from results;
