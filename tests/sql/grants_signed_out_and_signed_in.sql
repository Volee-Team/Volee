-- runs-in: ci
-- grants_signed_out_and_signed_in.sql
--
-- What anon (signed out) and authenticated (signed in) can actually do in the
-- public schema, checked against the rules, not against the code:
--
-- 1. anon may execute username_available (sign-up checks a name before the
--    account exists) and current_singles_season (the app reads the season at
--    launch, before sign-in), and nothing else: no table, view or sequence privilege,
--    no other function. (Closed by 20261206214500_close_signed_out_grants.)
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
-- UPDATE, DELETE), plus TRUNCATE for any client role, which nothing in the
-- app needs and which skips row level security.
--
-- Expected: every row reads PASS.

with anon_ok_functions(name) as (values ('username_available'), ('current_singles_season')),
-- Functions the app calls signed in that used to be open to anon too: the
-- migration that closed them must not have taken them from authenticated.
signed_in_functions(name) as (values
  ('accept_counter_challenge'), ('counter_challenge'), ('current_singles_season'),
  ('generate_invite_code'), ('get_conversations'), ('glicko2_f'),
  ('glicko2_update_after_period'), ('is_family_member'), ('ml_glicko_prob'),
  ('ml_inflate_rd'), ('ml_score_games'), ('yellow_age_group'), ('username_available')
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
  select 'anon has no table or view privilege',
         not exists (select 1 from anon_rel),
         (select string_agg(distinct relname || ':' || priv, ', ') from anon_rel)
  union all
  select 'no client role can TRUNCATE (skips row level security)',
         not exists (select 1 from rels r where r.relkind in ('r','p')
           and (has_table_privilege('anon', r.oid, 'TRUNCATE') or has_table_privilege('authenticated', r.oid, 'TRUNCATE'))),
         (select string_agg(r.relname, ', ') from rels r where r.relkind in ('r','p')
           and (has_table_privilege('anon', r.oid, 'TRUNCATE') or has_table_privilege('authenticated', r.oid, 'TRUNCATE')))
  union all
  select 'anon has no sequence privilege',
         not exists (select 1 from anon_seq),
         (select string_agg(relname, ', ') from anon_seq)
  union all
  select 'signed-in players can still run every function they used',
         not exists (select 1 from signed_in_functions s where not exists (
           select 1 from fns f where f.proname = s.name and has_function_privilege('authenticated', f.oid, 'EXECUTE'))),
         (select string_agg(s.name, ', ') from signed_in_functions s where not exists (
           select 1 from fns f where f.proname = s.name and has_function_privilege('authenticated', f.oid, 'EXECUTE')))
  union all
  select 'anon executes only the allowed functions',
         not exists (select 1 from anon_fn where proname not in (select name from anon_ok_functions)),
         (select string_agg(distinct proname, ', ') from anon_fn
           where proname not in (select name from anon_ok_functions))
  union all
  select 'anon can still run username_available (sign-up needs it)',
         exists (select 1 from anon_fn where proname = 'username_available'), null
  union all
  select 'anon can still run current_singles_season (launch needs it)',
         exists (select 1 from anon_fn where proname = 'current_singles_season'), null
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
  select 'the checks saw the schema (more than 40 tables, 100 functions)',
         (select count(*) from rels where relkind = 'r') > 40 and (select count(*) from fns) > 100,
         (select count(*) from rels where relkind = 'r') || ' tables, ' || (select count(*) from fns) || ' functions'
)
select case when ok then 'PASS' else 'FAIL' end as result, check_name, detail
from results;
