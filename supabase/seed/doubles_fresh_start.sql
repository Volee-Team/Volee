-- ===========================================================================
-- doubles_fresh_start.sql — empty world, for testing everything by hand
-- ===========================================================================
--
--   supabase db query --linked -f supabase/seed/doubles_fresh_start.sql
--
-- Gives you twelve brand-new accounts, their friendships, one season and its
-- ladders — and NOTHING else. No teams, no challenges, no matches, no Flex,
-- no notifications, no ratings. Every one of those you build yourself, which
-- is the point: this is the script for walking the whole feature from zero.
--
-- Its sibling, doubles_demo_stage.sql, does the opposite — it pre-builds a
-- populated world with standings, mid-flow states and rateable matches, for
-- demoing and screenshots. Use that one when you want to LOOK at the feature,
-- this one when you want to DRIVE it.
--
-- 🚨 THIS RUNS AGAINST PRODUCTION, WHICH HAS REAL USERS ON IT.
--
-- Everything destructive is scoped to `@volee.test`, a reserved non-routable
-- TLD no real signup can ever hold. The one broad delete is of doubles data,
-- and that is safe only because doubles has never shipped — it sits behind
-- `#if DEBUG` in Settings, so no real user has a team. The final SELECT
-- reports "real accounts touched"; it must be 0.
--
-- ---------------------------------------------------------------------------
-- ONE SEASON, DELIBERATELY
-- ---------------------------------------------------------------------------
-- The staged world has two seasons because that's the realistic steady state.
-- This one has a single season, because with two open at once the enrollment
-- screen resolves to whichever starts later and you can't tell which ladder
-- you just joined. One season, one answer.
--
-- It opens in `registration_open` so you can register. Challenges require an
-- ACTIVE season (doubles_send_challenge refuses otherwise, by design — you
-- shouldn't be playing ladder matches before the season starts), so once your
-- teams are confirmed, start the season:
--
--   supabase db query --linked "update public.doubles_seasons set state='active' where name='Fall 2026'; update public.doubles_ladders set state='active' where state='open';"
--
-- ---------------------------------------------------------------------------
-- The accounts, all with the same password: the shared test password (tests/.test_password; replace __VOLEE_TEST_PASSWORD__ before running)
-- ---------------------------------------------------------------------------
--   jonah.frye@volee.test     3.5 M   captain 1 — registers first
--   marcus.reed@volee.test    3.5 M   captain 2
--   ravi.shah@volee.test      3.5 M   friends with BOTH — Jonah takes him
--   sam.ellis@volee.test      3.5 M   Jonah's team
--   luca.moretti@volee.test   3.5 M   Jonah's team
--   danny.cole@volee.test     3.5 M   Marcus's team
--   theo.vance@volee.test     3.5 M   Marcus's team
--   owen.pike@volee.test      3.5 M   Marcus's team
--   noah.brandt@volee.test    3.5 M   spare — stays free, for the decline path
--   alex.doyle@volee.test     3.5 M   spare — stays free, for the decline path
--   chris.nolan@volee.test    5.0 M   the ±0.5 rejection
--   elena.ruiz@volee.test     3.5 W   Womens — mixed Flex
-- ===========================================================================

-- ---------------------------------------------------------------------------
-- 0. Teardown
-- ---------------------------------------------------------------------------
-- Order matters: doubles_team_members.player_id, doubles_teams.created_by and
-- doubles_matches.reported_by are ON DELETE NO ACTION, so the doubles world
-- goes before the profiles that populate it.

delete from public.doubles_match_ratings;
delete from public.doubles_notifications;
delete from public.doubles_flex_responses;
delete from public.doubles_flex_requests;
delete from public.doubles_flex_challenges;
-- Cascades: ladders -> teams -> team_members, challenges -> matches -> sets.
delete from public.doubles_seasons;

do $$
declare victims uuid[];
begin
    select coalesce(array_agg(id), '{}')
      into victims
      from auth.users
     where email like 'dubs.%@volee.test'
        or email in ('marcus.reed@volee.test','danny.cole@volee.test',
                     'theo.vance@volee.test','owen.pike@volee.test',
                     'sam.ellis@volee.test','luca.moretti@volee.test',
                     'noah.brandt@volee.test','ravi.shah@volee.test',
                     'jonah.frye@volee.test','chris.nolan@volee.test',
                     'elena.ruiz@volee.test','alex.doyle@volee.test');

    if cardinality(victims) = 0 then return; end if;

    delete from public.season_history where player_id = any(victims);
    -- profiles cascades friendships, messages, matches, player_locations.
    delete from public.profiles where id = any(victims);
    delete from auth.users where id = any(victims);
end $$;

-- ---------------------------------------------------------------------------
-- 1. Accounts
-- ---------------------------------------------------------------------------
-- The auth.users shape is fiddly and load-bearing. GoTrue reads these columns
-- as NOT NULL text even though the schema allows null, and a null
-- confirmation_token / recovery_token / email_change / email_change_token_new
-- makes every sign-in fail with "Database error querying schema". Empty
-- strings, not nulls. auth.identities.email is GENERATED — never insert it.

do $$
declare rec record; v_id uuid;
begin
  for rec in select * from (values
      ('marcus.reed@volee.test',  'Marcus Reed',  'Mens',   3.5),
      ('danny.cole@volee.test',   'Danny Cole',   'Mens',   3.5),
      ('theo.vance@volee.test',   'Theo Vance',   'Mens',   3.5),
      ('owen.pike@volee.test',    'Owen Pike',    'Mens',   3.5),
      ('sam.ellis@volee.test',    'Sam Ellis',    'Mens',   3.5),
      ('luca.moretti@volee.test', 'Luca Moretti', 'Mens',   3.5),
      ('noah.brandt@volee.test',  'Noah Brandt',  'Mens',   3.5),
      ('ravi.shah@volee.test',    'Ravi Shah',    'Mens',   3.5),
      ('jonah.frye@volee.test',   'Jonah Frye',   'Mens',   3.5),
      ('alex.doyle@volee.test',   'Alex Doyle',   'Mens',   3.5),
      ('chris.nolan@volee.test',  'Chris Nolan',  'Mens',   5.0),
      ('elena.ruiz@volee.test',   'Elena Ruiz',   'Womens', 3.5)
  ) as t(email, name, gender, ntrp) loop
    v_id := gen_random_uuid();
    insert into auth.users (
      id, instance_id, aud, role, email, encrypted_password,
      email_confirmed_at, created_at, updated_at,
      raw_app_meta_data, raw_user_meta_data, is_sso_user, is_anonymous,
      confirmation_token, recovery_token, email_change,
      email_change_token_new, email_change_token_current,
      phone_change, phone_change_token, reauthentication_token
    ) values (
      v_id,'00000000-0000-0000-0000-000000000000','authenticated','authenticated',
      rec.email, extensions.crypt('__VOLEE_TEST_PASSWORD__', extensions.gen_salt('bf')),
      now(),now(),now(),
      jsonb_build_object('provider','email','providers',jsonb_build_array('email')),
      '{}'::jsonb,false,false,'','','','','','','','');

    insert into auth.identities (id,user_id,provider_id,provider,identity_data,created_at,updated_at)
    values (gen_random_uuid(), v_id, v_id::text, 'email',
            jsonb_build_object('sub',v_id::text,'email',rec.email,
                               'email_verified',true,'phone_verified',false),
            now(),now());

    insert into public.profiles
      (id,display_name,sport,rating,tier,ntrp,ntrp_source,gender,city,date_of_birth,is_managing_parent)
    values (v_id, rec.name,'tennis',350,null,rec.ntrp,'self_rated',rec.gender,
            'Charlotte, NC','2002-01-01'::date,false);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- 2. Friendships
-- ---------------------------------------------------------------------------
-- Registration is friends-only, so without these the partner picker is
-- correctly but unhelpfully empty.
--
-- The shape here is deliberate, because from an empty world the REQ-T4
-- "ON A TEAM" state has to be something you can CREATE rather than something
-- pre-baked:
--
--   * two captains, Jonah and Marcus, each with three free friends — enough
--     for a full four-player team each
--   * RAVI is friends with BOTH. Jonah registers first and takes him, so when
--     Marcus goes looking, Ravi is the friend who shows as taken.
--   * both captains are friends with CHRIS (5.0), so the ±0.5 refusal is
--     reachable from either side
--   * Marcus is friends with ELENA, who is Womens — the mixed Flex partner
--
-- Register Jonah's team before Marcus's and every case below is live.

insert into public.friendships (user_id, friend_id, status)
select a.id, b.id, 'accepted'
from auth.users a, auth.users b
where (a.email, b.email) in (
        -- Marcus's three, plus the shared ones.
        ('marcus.reed@volee.test','danny.cole@volee.test'),
        ('marcus.reed@volee.test','theo.vance@volee.test'),
        ('marcus.reed@volee.test','owen.pike@volee.test'),
        ('marcus.reed@volee.test','ravi.shah@volee.test'),      -- Jonah takes him
        ('marcus.reed@volee.test','chris.nolan@volee.test'),    -- 5.0
        ('marcus.reed@volee.test','elena.ruiz@volee.test'),     -- Womens, for Flex
        -- Jonah's three, plus the shared ones.
        ('jonah.frye@volee.test','ravi.shah@volee.test'),
        ('jonah.frye@volee.test','sam.ellis@volee.test'),
        ('jonah.frye@volee.test','luca.moretti@volee.test'),
        ('jonah.frye@volee.test','noah.brandt@volee.test'),
        ('jonah.frye@volee.test','chris.nolan@volee.test'),     -- 5.0
        -- A few between the rest, so nobody's friends list is empty.
        ('sam.ellis@volee.test','luca.moretti@volee.test'),
        ('noah.brandt@volee.test','ravi.shah@volee.test'),
        -- Noah and Alex stay FREE once both teams form, so the decline path
        -- is still reachable at the end. Without a spare pair, every legal
        -- partner is taken and there's nothing left to test it with.
        ('noah.brandt@volee.test','alex.doyle@volee.test'),
        ('danny.cole@volee.test','theo.vance@volee.test'),
        ('theo.vance@volee.test','owen.pike@volee.test')
      );

-- ---------------------------------------------------------------------------
-- 3. One season, open for registration
-- ---------------------------------------------------------------------------
-- Dates put the close date comfortably ahead, so registration stays open --
-- it now closes on the DATE as well as the state.

insert into public.doubles_seasons
  (id, name, bracket, registration_opens_on, registration_closes_on,
   late_registration_ends_on, starts_on, ends_on, state)
values
  ('da11a000-0000-4000-8000-000000000001','Fall 2026','adult',
   current_date - 3, current_date + 21, current_date + 28,
   current_date + 7, current_date + 120,
   'registration_open');

insert into public.doubles_ladders (id, season_id, bracket, gender, region, state) values
  ('da11a000-0000-4000-8000-00000000000a','da11a000-0000-4000-8000-000000000001','adult','Mens','Charlotte','open'),
  ('da11a000-0000-4000-8000-00000000000b','da11a000-0000-4000-8000-000000000001','adult','Womens','Charlotte','open');

-- ---------------------------------------------------------------------------
-- 4. Confirm it's empty
-- ---------------------------------------------------------------------------
select 'accounts'              as thing, count(*)::text as n from auth.users where email like '%@volee.test'
union all select 'friendships', count(*)::text from public.friendships f
  join auth.users u on u.id = f.user_id where u.email like '%@volee.test'
union all select 'seasons',     count(*)::text from public.doubles_seasons
union all select 'ladders',     count(*)::text from public.doubles_ladders
union all select 'teams (want 0)',    count(*)::text from public.doubles_teams
union all select 'matches (want 0)',  count(*)::text from public.doubles_matches
union all select 'flex (want 0)',     count(*)::text from public.doubles_flex_requests
union all select 'ratings (want 0)',  count(*)::text from public.doubles_match_ratings
union all select 'real accounts touched', count(*)::text
  from public.doubles_team_members m join auth.users u on u.id = m.player_id
 where u.email not like '%@volee.test';
