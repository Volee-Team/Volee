-- ===========================================================================
-- doubles_demo_stage.sql — tear down old test data and rebuild the demo world
-- ===========================================================================
-- Re-run this any time a demo or test run consumes state:
--
--   supabase db query --linked -f supabase/seed/doubles_demo_stage.sql
--
-- 🚨 THIS RUNS AGAINST PRODUCTION, WHICH HAS REAL USERS ON IT.
--
-- Everything destructive below is scoped to `@volee.test` addresses, which is
-- a reserved non-routable TLD — no real signup can ever have one. Real
-- accounts (gmail, icloud, @kid.volee.local, school domains) are never
-- touched. The one broad delete is of doubles data, and that is safe only
-- because doubles has never shipped: it sits behind `#if DEBUG` in Settings,
-- so no real user has a team, a match or a Flex request. Verify before
-- re-running if that changes:
--
--   select count(*) from public.doubles_team_members m
--     join auth.users u on u.id = m.player_id
--    where u.email not like '%@volee.test';   -- must be 0
--
-- Everything is created through the real RPCs, so the result is what the app
-- would genuinely have produced — not hand-written rows.
--
-- ---------------------------------------------------------------------------
-- The accounts, all with the same password: the shared test password (tests/.test_password; replace __VOLEE_TEST_PASSWORD__ before running)
-- ---------------------------------------------------------------------------
--   marcus.reed@volee.test    3.5 M   main account — on a FOUR-player team
--   danny.cole@volee.test     3.5 M   Marcus's main partner
--   theo.vance@volee.test     3.5 M   alternate on Marcus's team
--   owen.pike@volee.test      3.5 M   alternate on Marcus's team
--   sam.ellis@volee.test      3.5 M   Ad Court Kings
--   luca.moretti@volee.test   3.5 M   Ad Court Kings
--   noah.brandt@volee.test    3.5 M   Deuce Dealers + a Winter team
--   ravi.shah@volee.test      3.5 M   Deuce Dealers + a Winter team ("ON A TEAM")
--   jonah.frye@volee.test     3.5 M   never on a team — the build-a-team account
--   chris.nolan@volee.test    5.0 M   the ±0.5 rejection
--   elena.ruiz@volee.test     3.5 W   mixed Flex
-- ===========================================================================

-- ---------------------------------------------------------------------------
-- 0. Teardown
-- ---------------------------------------------------------------------------
-- Order matters: doubles_team_members.player_id, doubles_teams.created_by and
-- doubles_matches.reported_by are all ON DELETE NO ACTION, so the doubles
-- world has to go before the profiles that populate it.

delete from public.doubles_match_ratings;
delete from public.doubles_notifications;
delete from public.doubles_flex_responses;
delete from public.doubles_flex_requests;
delete from public.doubles_flex_challenges;
-- Cascades: ladders -> teams -> team_members, challenges -> matches -> sets.
delete from public.doubles_seasons;

-- Now the accounts. Scoped to @volee.test, and further to the two generations
-- of doubles test accounts so an unrelated @volee.test account survives.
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
                     'elena.ruiz@volee.test');

    if cardinality(victims) = 0 then return; end if;

    delete from public.season_history where player_id = any(victims);
    -- profiles cascades friendships, messages, matches, player_locations.
    delete from public.profiles where id = any(victims);
    delete from auth.users where id = any(victims);
end $$;

-- ---------------------------------------------------------------------------
-- 1. Accounts
-- ---------------------------------------------------------------------------
-- The auth.users shape here is fiddly and load-bearing. GoTrue reads these
-- columns as NOT NULL text even though the schema allows null, and a null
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
-- Jonah is the one that matters: five free friends (enough to build a full
-- REQ-T1 four-player team), plus Ravi who is already on the Winter ladder
-- ("ON A TEAM"), plus Chris at 5.0 for the ±0.5 refusal.

insert into public.friendships (user_id, friend_id, status)
select a.id, b.id, 'accepted'
from auth.users a, auth.users b
where (a.email, b.email) in (
        ('jonah.frye@volee.test','danny.cole@volee.test'),
        ('jonah.frye@volee.test','theo.vance@volee.test'),
        ('jonah.frye@volee.test','owen.pike@volee.test'),
        ('jonah.frye@volee.test','sam.ellis@volee.test'),
        ('jonah.frye@volee.test','luca.moretti@volee.test'),
        ('jonah.frye@volee.test','ravi.shah@volee.test'),
        ('jonah.frye@volee.test','chris.nolan@volee.test'),
        ('marcus.reed@volee.test','danny.cole@volee.test'),
        ('marcus.reed@volee.test','theo.vance@volee.test'),
        ('marcus.reed@volee.test','owen.pike@volee.test'),
        ('marcus.reed@volee.test','sam.ellis@volee.test'),
        ('marcus.reed@volee.test','elena.ruiz@volee.test'),
        ('sam.ellis@volee.test','luca.moretti@volee.test'),
        ('noah.brandt@volee.test','ravi.shah@volee.test')
      );

-- ---------------------------------------------------------------------------
-- 3. Seasons + ladders
-- ---------------------------------------------------------------------------
-- Two seasons, which is the realistic steady state under REQ-S1 (three
-- four-month seasons a year): one running, one open for signups.

insert into public.doubles_seasons
  (id, name, bracket, registration_opens_on, registration_closes_on,
   late_registration_ends_on, starts_on, ends_on, state)
values
  ('da11a000-0000-4000-8000-000000000001','Fall 2026','adult',
   '2026-08-01','2026-08-28','2026-09-04','2026-09-01','2026-12-31',
   'registration_open'),                       -- flipped to active in step 5
  ('da11a000-0000-4000-8000-000000000002','Winter 2027','adult',
   '2026-12-01','2027-01-15','2027-01-22','2027-01-05','2027-04-30',
   'registration_open');

insert into public.doubles_ladders (id, season_id, bracket, gender, region, state) values
  ('da11a000-0000-4000-8000-00000000000a','da11a000-0000-4000-8000-000000000001','adult','Mens','Charlotte','active'),
  ('da11a000-0000-4000-8000-00000000000b','da11a000-0000-4000-8000-000000000001','adult','Womens','Charlotte','active'),
  ('da11a000-0000-4000-8000-00000000000c','da11a000-0000-4000-8000-000000000002','adult','Mens','Charlotte','open'),
  ('da11a000-0000-4000-8000-00000000000d','da11a000-0000-4000-8000-000000000002','adult','Womens','Charlotte','open');

-- ---------------------------------------------------------------------------
-- 4. Teams
-- ---------------------------------------------------------------------------
-- Court Reporters is deliberately FOUR players (REQ-T1). Marcus and Danny are
-- the primaries — REQ-K4 puts the team's rating on those two — and Theo and
-- Owen are alternates, who play and score exactly the same.
--
-- Jonah joins nothing: he's the account the registration flow is demoed on,
-- and he'd stop being useful the moment he had a team.

do $$
declare
  marcus uuid; danny uuid; theo uuid; owen uuid; sam uuid; luca uuid;
  noah uuid; ravi uuid; t uuid;
  L_FALL   constant uuid := 'da11a000-0000-4000-8000-00000000000a';
  L_WINTER constant uuid := 'da11a000-0000-4000-8000-00000000000c';
begin
  select id into marcus from auth.users where email='marcus.reed@volee.test';
  select id into danny  from auth.users where email='danny.cole@volee.test';
  select id into theo   from auth.users where email='theo.vance@volee.test';
  select id into owen   from auth.users where email='owen.pike@volee.test';
  select id into sam    from auth.users where email='sam.ellis@volee.test';
  select id into luca   from auth.users where email='luca.moretti@volee.test';
  select id into noah   from auth.users where email='noah.brandt@volee.test';
  select id into ravi   from auth.users where email='ravi.shah@volee.test';

  -- Four players. Every invite must be answered before the team confirms.
  perform set_config('request.jwt.claims', json_build_object('sub',marcus)::text, true);
  select public.doubles_register_team(L_FALL, array[danny,theo,owen], 'Court Reporters') into t;
  perform set_config('request.jwt.claims', json_build_object('sub',danny)::text, true);
  perform public.doubles_respond_to_invite(t, true);
  perform set_config('request.jwt.claims', json_build_object('sub',theo)::text, true);
  perform public.doubles_respond_to_invite(t, true);
  perform set_config('request.jwt.claims', json_build_object('sub',owen)::text, true);
  perform public.doubles_respond_to_invite(t, true);

  perform set_config('request.jwt.claims', json_build_object('sub',sam)::text, true);
  select public.doubles_register_team(L_FALL, array[luca], 'Ad Court Kings') into t;
  perform set_config('request.jwt.claims', json_build_object('sub',luca)::text, true);
  perform public.doubles_respond_to_invite(t, true);

  perform set_config('request.jwt.claims', json_build_object('sub',noah)::text, true);
  select public.doubles_register_team(L_FALL, array[ravi], 'Deuce Dealers') into t;
  perform set_config('request.jwt.claims', json_build_object('sub',ravi)::text, true);
  perform public.doubles_respond_to_invite(t, true);

  -- A Winter team, so Jonah has a friend who is already taken on the ladder
  -- he's registering for. REQ-T4 is one team per LADDER, so Noah and Ravi
  -- being on a Fall team too is legal and intentional.
  perform set_config('request.jwt.claims', json_build_object('sub',noah)::text, true);
  select public.doubles_register_team(L_WINTER, array[ravi], 'Winter Warmup') into t;
  perform set_config('request.jwt.claims', json_build_object('sub',ravi)::text, true);
  perform public.doubles_respond_to_invite(t, true);
end $$;

-- ---------------------------------------------------------------------------
-- 5. Fall goes live
-- ---------------------------------------------------------------------------
update public.doubles_seasons set state='active'
 where id='da11a000-0000-4000-8000-000000000001';

-- ---------------------------------------------------------------------------
-- 6. Three completed matches, so the ladder has a real shape
-- ---------------------------------------------------------------------------
-- All through the normal challenge → accept → report → confirm path, so the
-- standings and tiebreakers are genuinely derived. These are also what the
-- Rate My Match prompt (REQ-F1) asks about.

do $$
declare
  reporters uuid; kings uuid; dealers uuid;
  marcus uuid; sam uuid; noah uuid; c uuid; m uuid;
begin
  select id into reporters from public.doubles_teams where name='Court Reporters';
  select id into kings     from public.doubles_teams where name='Ad Court Kings';
  select id into dealers   from public.doubles_teams where name='Deuce Dealers';
  select id into marcus from auth.users where email='marcus.reed@volee.test';
  select id into sam    from auth.users where email='sam.ellis@volee.test';
  select id into noah   from auth.users where email='noah.brandt@volee.test';

  -- Reporters beat Kings 6-4, 6-3
  perform set_config('request.jwt.claims', json_build_object('sub',marcus)::text, true);
  select public.doubles_send_challenge(kings,'competitive',
         now() - interval '9 days','Freedom Park',35.20,-80.85,'Good luck!') into c;
  perform set_config('request.jwt.claims', json_build_object('sub',sam)::text, true);
  perform public.doubles_respond_to_challenge(c,'accept');
  perform set_config('request.jwt.claims', json_build_object('sub',marcus)::text, true);
  select public.doubles_report_score(c,
    '[{"challenger_games":6,"challenged_games":4},
      {"challenger_games":6,"challenged_games":3}]'::jsonb) into m;
  perform set_config('request.jwt.claims', json_build_object('sub',sam)::text, true);
  perform public.doubles_settle_score(m, true);

  -- Reporters beat Dealers 6-2, 4-6, 10-7 (third set is a match tiebreak)
  perform set_config('request.jwt.claims', json_build_object('sub',marcus)::text, true);
  select public.doubles_send_challenge(dealers,'competitive',
         now() - interval '4 days','Jetton Park',35.45,-80.90,null) into c;
  perform set_config('request.jwt.claims', json_build_object('sub',noah)::text, true);
  perform public.doubles_respond_to_challenge(c,'accept');
  perform set_config('request.jwt.claims', json_build_object('sub',marcus)::text, true);
  select public.doubles_report_score(c,
    '[{"challenger_games":6,"challenged_games":2},
      {"challenger_games":4,"challenged_games":6},
      {"challenger_games":10,"challenged_games":7,"is_match_tiebreak":true}]'::jsonb) into m;
  perform set_config('request.jwt.claims', json_build_object('sub',noah)::text, true);
  perform public.doubles_settle_score(m, true);

  -- Kings beat Dealers 7-5, 6-4
  perform set_config('request.jwt.claims', json_build_object('sub',sam)::text, true);
  select public.doubles_send_challenge(dealers,'competitive',
         now() - interval '2 days','Latta Park',null,null,null) into c;
  perform set_config('request.jwt.claims', json_build_object('sub',noah)::text, true);
  perform public.doubles_respond_to_challenge(c,'accept');
  perform set_config('request.jwt.claims', json_build_object('sub',sam)::text, true);
  select public.doubles_report_score(c,
    '[{"challenger_games":7,"challenged_games":5},
      {"challenger_games":6,"challenged_games":4}]'::jsonb) into m;
  perform set_config('request.jwt.claims', json_build_object('sub',noah)::text, true);
  perform public.doubles_settle_score(m, true);
end $$;

-- ---------------------------------------------------------------------------
-- 7. Mid-flow states, so every screen has something waiting on it
-- ---------------------------------------------------------------------------

do $$
declare
  reporters uuid; kings uuid; dealers uuid;
  marcus uuid; sam uuid; noah uuid; c uuid; m uuid;
begin
  select id into reporters from public.doubles_teams where name='Court Reporters';
  select id into kings     from public.doubles_teams where name='Ad Court Kings';
  select id into dealers   from public.doubles_teams where name='Deuce Dealers';
  select id into marcus from auth.users where email='marcus.reed@volee.test';
  select id into sam    from auth.users where email='sam.ellis@volee.test';
  select id into noah   from auth.users where email='noah.brandt@volee.test';

  -- (1) A challenge waiting on Marcus to Accept / Decline.
  perform set_config('request.jwt.claims', json_build_object('sub',noah)::text, true);
  perform public.doubles_send_challenge(reporters,'competitive',
         now() + interval '3 days','Freedom Park',35.20,-80.85,
         'Rematch? Same courts as last time.');

  -- (2) A score waiting on Marcus to Confirm / Dispute.
  perform set_config('request.jwt.claims', json_build_object('sub',sam)::text, true);
  select public.doubles_send_challenge(reporters,'competitive',
         now() - interval '1 day','Latta Park',null,null,null) into c;
  perform set_config('request.jwt.claims', json_build_object('sub',marcus)::text, true);
  perform public.doubles_respond_to_challenge(c,'accept');
  perform set_config('request.jwt.claims', json_build_object('sub',sam)::text, true);
  select public.doubles_report_score(c,
    '[{"challenger_games":6,"challenged_games":7},
      {"challenger_games":3,"challenged_games":6}]'::jsonb) into m;
end $$;

-- ---------------------------------------------------------------------------
-- 8. Flex Play
-- ---------------------------------------------------------------------------
-- Two open (one mixed), plus one that already happened — the played one is
-- what gives the REQ-F1 prompt a Flex occasion to ask about, alongside the
-- competitive matches from step 6.

do $$
declare marcus uuid; elena uuid; sam uuid; luca uuid; danny uuid; r uuid;
begin
  select id into marcus from auth.users where email='marcus.reed@volee.test';
  select id into elena  from auth.users where email='elena.ruiz@volee.test';
  select id into sam    from auth.users where email='sam.ellis@volee.test';
  select id into luca   from auth.users where email='luca.moretti@volee.test';
  select id into danny  from auth.users where email='danny.cole@volee.test';

  -- Mixed, open (REQ-NF4 derives is_mixed from the pair's genders).
  perform set_config('request.jwt.claims', json_build_object('sub',marcus)::text, true);
  perform public.doubles_flex_create_request(
    now() + interval '2 days', elena, 90, 'Freedom Park Courts', 35.20, -80.85,
    true, '{}'::numeric[], 'Both', 'first_to_fill');

  -- Level-filtered, manual approval, open.
  perform set_config('request.jwt.claims', json_build_object('sub',sam)::text, true);
  perform public.doubles_flex_create_request(
    now() + interval '5 days', null, 120, 'Jetton Park', 35.45, -80.90,
    false, array[3.0,3.5,4.0]::numeric[], 'Both', 'manual');

  -- One that already happened. Created in the future and filled through the
  -- real RPC, then moved into the past — doubles_flex_create_request refuses
  -- a start time that has already passed, which is correct.
  perform set_config('request.jwt.claims', json_build_object('sub',marcus)::text, true);
  select public.doubles_flex_create_request(
    now() + interval '1 day', danny, 90, 'Veterans Park', 35.13, -80.83,
    true, '{}'::numeric[], 'Both', 'first_to_fill') into r;
  perform set_config('request.jwt.claims', json_build_object('sub',sam)::text, true);
  perform public.doubles_flex_respond(r, luca);

  update public.doubles_flex_requests
     set scheduled_for = now() - interval '2 days',
         filled_at     = now() - interval '3 days'
   where id = r;
end $$;

-- ---------------------------------------------------------------------------
-- 9. What you should see
-- ---------------------------------------------------------------------------
select 'test accounts' as thing, count(*)::text as n
  from auth.users where email like '%@volee.test'
union all select 'teams (1 of them 4-player)', count(*)::text from public.doubles_teams
union all select 'players on the biggest team',
  (select count(*)::text from public.doubles_team_members
    where team_id = (select id from public.doubles_teams where name='Court Reporters'))
union all select 'confirmed matches', count(*)::text
  from public.doubles_matches where status='confirmed'
union all select 'awaiting confirm', count(*)::text
  from public.doubles_matches where status='pending_confirm'
union all select 'open challenges', count(*)::text
  from public.doubles_challenges where state='sent'
union all select 'flex requests (1 already played)', count(*)::text
  from public.doubles_flex_requests
union all select 'real accounts touched', count(*)::text
  from public.doubles_team_members m join auth.users u on u.id = m.player_id
 where u.email not like '%@volee.test';
