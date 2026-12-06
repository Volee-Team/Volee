-- Close what a signed-out caller (anon) can do in public, and stop new
-- objects from opening by default.
--
-- Found 2026-12-06 by scripts/smoke/prod-smoke.sh (production) and
-- tests/sql/grants_signed_out_and_signed_in.sql (local):
--   * 30 tables still carried Supabase's default anon grants (SELECT, INSERT,
--     UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER). Row level security hid
--     every row, so a signed-out read answered 200 [] instead of 401.
--   * 13 functions were executable signed out (PUBLIC/anon EXECUTE never
--     revoked). None returns private data signed out. The app calls one of
--     them signed out: current_singles_season, on every cold launch, before
--     sign-in (SeasonManager.refresh). It stays open; the other 12 close.
--   * anon and authenticated held TRUNCATE, REFERENCES and TRIGGER on every
--     table. The API can't issue those, but nothing needs them.
--
-- Kept on purpose: username_available (sign-up checks a name before the
-- account exists) and current_singles_season (season name and dates, read at
-- launch before sign-in). authenticated keeps everything it uses: each of the 13
-- functions has its own explicit grant to authenticated, so revoking PUBLIC
-- doesn't take them from signed-in players.

-- Tables, views and sequences: nothing for anon.
revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;

-- Nothing in the app truncates, references or triggers from a client role.
revoke truncate, references, trigger on all tables in schema public from authenticated;
alter default privileges for role postgres in schema public revoke truncate, references, trigger on tables from authenticated;

-- Functions anon could run (every overload of each name).
do $$
declare f regprocedure;
begin
  for f in
    select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname in (
      'accept_counter_challenge', 'counter_challenge',
      'generate_invite_code', 'get_conversations', 'glicko2_f',
      'glicko2_glickman_worked_example_test', 'glicko2_update_after_period',
      'is_family_member', 'ml_glicko_prob', 'ml_inflate_rd', 'ml_score_games',
      'yellow_age_group')
  loop
    execute format('revoke execute on function %s from public, anon', f);
  end loop;
end $$;

-- New objects start closed to anon.
alter default privileges for role postgres in schema public revoke all on tables from anon;
alter default privileges for role postgres in schema public revoke all on sequences from anon;
alter default privileges for role postgres in schema public revoke execute on functions from anon;
-- Postgres grants PUBLIC execute on every new function. That default is
-- global, and a per-schema ALTER DEFAULT PRIVILEGES can't remove it, so this
-- one has no IN SCHEMA. Signed-in access to new functions in public still
-- comes from the existing per-schema default grant to authenticated (and
-- service_role); anything else needs an explicit GRANT in its migration.
-- Functions postgres creates in any other schema (a private helper schema,
-- an extension) get no PUBLIC execute either: grant them explicitly.
alter default privileges for role postgres revoke execute on functions from public;
