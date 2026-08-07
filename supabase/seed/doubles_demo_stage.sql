-- ===========================================================================
-- doubles_demo_stage.sql — one-shot rebuild of the demo world
-- ===========================================================================
-- Wipes all doubles data and rebuilds it end to end: two seasons, four named
-- teams, three played matches, plus the mid-flow states the walkthrough needs
-- (a challenge awaiting acceptance, a score awaiting confirmation, two open
-- Flex requests, one of them mixed).
--
-- Everything is created through the real RPCs, so the result is what the app
-- would genuinely have produced — not hand-written rows.
--
-- Re-run this any time a demo run consumes state:
--   supabase db query --linked -f supabase/seed/doubles_demo_stage.sql
-- ===========================================================================

-- ===========================================================================
-- DEMO RESET — presentable doubles data for screenshots
-- ===========================================================================
-- Wipes all doubles data and rebuilds it so every screen has something real
-- and nothing on screen says "test" or "(unnamed)".
--
-- Two seasons, which is the REALISTIC steady state under REQ-S1 (three
-- four-month seasons a year): one running now, one open for signups.
--
--   Fall 2026    ACTIVE            → ladder, standings, matches
--   Winter 2027  REGISTRATION OPEN → enrollment demo
--
-- Everything is built through the real RPCs, not by writing rows directly, so
-- what's on screen is what the app would actually have produced.

begin;

-- ---------------------------------------------------------------------------
-- 1. Wipe
-- ---------------------------------------------------------------------------
delete from public.doubles_notifications;
delete from public.doubles_flex_responses;
delete from public.doubles_flex_requests;
delete from public.doubles_seasons;   -- cascades ladders → teams → challenges → matches

-- ---------------------------------------------------------------------------
-- 2. Two more accounts so every demo beat has a real person in it
-- ---------------------------------------------------------------------------
do $$
declare
  rec record;
  v_id uuid;
begin
  for rec in
    select * from (values
      ('dubs.foxtrot@volee.test','VoleeDubs!Foxtrot26','Dubs Foxtrot','Mens',  3.5),
      ('dubs.gigi@volee.test',   'VoleeDubs!Gigi26',   'Dubs Gigi',   'Womens',3.5)
    ) as t(email, pw, name, gender, ntrp)
  loop
    if exists (select 1 from auth.users where email = rec.email) then continue; end if;
    v_id := gen_random_uuid();

    insert into auth.users (
      id, instance_id, aud, role, email, encrypted_password,
      email_confirmed_at, created_at, updated_at,
      raw_app_meta_data, raw_user_meta_data, is_sso_user, is_anonymous,
      -- GoTrue scans these as non-nullable strings; NULLs here break sign-in
      -- with "Database error querying schema".
      confirmation_token, recovery_token, email_change,
      email_change_token_new, email_change_token_current,
      phone_change, phone_change_token, reauthentication_token
    ) values (
      v_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
      rec.email, extensions.crypt(rec.pw, extensions.gen_salt('bf')),
      now(), now(), now(),
      jsonb_build_object('provider','email','providers', jsonb_build_array('email')),
      '{}'::jsonb, false, false, '', '', '', '', '', '', '', ''
    );

    -- identities.email is GENERATED from identity_data — never insert it.
    insert into auth.identities (id, user_id, provider_id, provider, identity_data,
                                 created_at, updated_at)
    values (gen_random_uuid(), v_id, v_id::text, 'email',
            jsonb_build_object('sub', v_id::text, 'email', rec.email,
                               'email_verified', true, 'phone_verified', false),
            now(), now());

    insert into public.profiles
      (id, display_name, sport, rating, tier, ntrp, ntrp_source, gender, city,
       date_of_birth, is_managing_parent)
    values (v_id, rec.name, 'tennis', 350, null, rec.ntrp, 'self_rated',
            rec.gender, 'Charlotte, NC', '2002-01-01'::date, false);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- 3. Seasons + ladders
-- ---------------------------------------------------------------------------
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

commit;
-- Three teams on the Fall 2026 Mens ladder, registered and confirmed exactly
-- as a user would. Charlie stays deliberately UNPAIRED — he's the account
-- used to demo enrollment on Winter 2027.
do $$
declare
  a uuid; b uuid; e uuid; f uuid; dt uuid; ta uuid; t34 uuid;
  t1 uuid; t2 uuid; t3 uuid;
  L constant uuid := 'da11a000-0000-4000-8000-00000000000a';
begin
  select id into a   from auth.users where email='dubs.alpha@volee.test';
  select id into b   from auth.users where email='dubs.bravo@volee.test';
  select id into e   from auth.users where email='dubs.echo@volee.test';
  select id into f   from auth.users where email='dubs.foxtrot@volee.test';
  select id into dt  from auth.users where email='test18489@volee.test';
  select id into ta  from auth.users where email='test60030@volee.test';
  select id into t34 from auth.users where email='test34654@volee.test';

  perform set_config('request.jwt.claims', json_build_object('sub',a)::text, true);
  select public.doubles_register_team(L, array[b], 'Baseline Bandits') into t1;
  perform set_config('request.jwt.claims', json_build_object('sub',b)::text, true);
  perform public.doubles_respond_to_invite(t1, true);

  perform set_config('request.jwt.claims', json_build_object('sub',dt)::text, true);
  select public.doubles_register_team(L, array[ta], 'Net Prophets') into t2;
  perform set_config('request.jwt.claims', json_build_object('sub',ta)::text, true);
  perform public.doubles_respond_to_invite(t2, true);

  perform set_config('request.jwt.claims', json_build_object('sub',e)::text, true);
  select public.doubles_register_team(L, array[f], 'Topspin Doctors') into t3;
  perform set_config('request.jwt.claims', json_build_object('sub',f)::text, true);
  perform public.doubles_respond_to_invite(t3, true);
end $$;

-- Season goes live.
update public.doubles_seasons set state='active'
 where id='da11a000-0000-4000-8000-000000000001';

-- Three completed matches so the ladder has a real shape, all through the
-- normal challenge → accept → report → confirm path.
do $$
declare
  t_bandits uuid; t_prophets uuid; t_doctors uuid;
  a uuid; dt uuid; e uuid; c uuid; m uuid;
begin
  select id into t_bandits  from public.doubles_teams where name='Baseline Bandits';
  select id into t_prophets from public.doubles_teams where name='Net Prophets';
  select id into t_doctors  from public.doubles_teams where name='Topspin Doctors';
  select id into a  from auth.users where email='dubs.alpha@volee.test';
  select id into dt from auth.users where email='test18489@volee.test';
  select id into e  from auth.users where email='dubs.echo@volee.test';

  -- Bandits beat Prophets 6-4, 6-3
  perform set_config('request.jwt.claims', json_build_object('sub',a)::text, true);
  select public.doubles_send_challenge(t_prophets,'competitive',
         now() - interval '9 days','Freedom Park',35.20,-80.85,'Good luck!') into c;
  perform set_config('request.jwt.claims', json_build_object('sub',dt)::text, true);
  perform public.doubles_respond_to_challenge(c,'accept');
  perform set_config('request.jwt.claims', json_build_object('sub',a)::text, true);
  select public.doubles_report_score(c,
    '[{"challenger_games":6,"challenged_games":4},
      {"challenger_games":6,"challenged_games":3}]'::jsonb) into m;
  perform set_config('request.jwt.claims', json_build_object('sub',dt)::text, true);
  perform public.doubles_settle_score(m, true);

  -- Bandits beat Doctors 6-2, 4-6, 10-7 (third set = match tiebreak)
  perform set_config('request.jwt.claims', json_build_object('sub',a)::text, true);
  select public.doubles_send_challenge(t_doctors,'competitive',
         now() - interval '4 days','Jetton Park',35.45,-80.90,null) into c;
  perform set_config('request.jwt.claims', json_build_object('sub',e)::text, true);
  perform public.doubles_respond_to_challenge(c,'accept');
  perform set_config('request.jwt.claims', json_build_object('sub',a)::text, true);
  select public.doubles_report_score(c,
    '[{"challenger_games":6,"challenged_games":2},
      {"challenger_games":4,"challenged_games":6},
      {"challenger_games":10,"challenged_games":7,"is_match_tiebreak":true}]'::jsonb) into m;
  perform set_config('request.jwt.claims', json_build_object('sub',e)::text, true);
  perform public.doubles_settle_score(m, true);

  -- Prophets beat Doctors 7-5, 6-4
  perform set_config('request.jwt.claims', json_build_object('sub',dt)::text, true);
  select public.doubles_send_challenge(t_doctors,'competitive',
         now() - interval '2 days','Latta Park',null,null,null) into c;
  perform set_config('request.jwt.claims', json_build_object('sub',e)::text, true);
  perform public.doubles_respond_to_challenge(c,'accept');
  perform set_config('request.jwt.claims', json_build_object('sub',dt)::text, true);
  select public.doubles_report_score(c,
    '[{"challenger_games":7,"challenged_games":5},
      {"challenger_games":6,"challenged_games":4}]'::jsonb) into m;
  perform set_config('request.jwt.claims', json_build_object('sub',e)::text, true);
  perform public.doubles_settle_score(m, true);
end $$;

do $$
declare rec record; v_id uuid;
begin
  for rec in select * from (values
      ('dubs.hotel@volee.test','VoleeDubs!Hotel26','Dubs Hotel','Mens',3.5),
      ('dubs.india@volee.test','VoleeDubs!India26','Dubs India','Mens',3.5)
  ) as t(email,pw,name,gender,ntrp) loop
    if exists (select 1 from auth.users where email=rec.email) then continue; end if;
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
      rec.email, extensions.crypt(rec.pw, extensions.gen_salt('bf')),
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

-- Register them. Season is active, so reopen briefly and use the real RPCs.
update public.doubles_seasons set state='registration_open'
 where id='da11a000-0000-4000-8000-000000000001';
do $$
declare h uuid; i uuid; t uuid;
begin
  select id into h from auth.users where email='dubs.hotel@volee.test';
  select id into i from auth.users where email='dubs.india@volee.test';
  perform set_config('request.jwt.claims', json_build_object('sub',h)::text, true);
  select public.doubles_register_team('da11a000-0000-4000-8000-00000000000a',
         array[i], 'Court Jesters') into t;
  perform set_config('request.jwt.claims', json_build_object('sub',i)::text, true);
  perform public.doubles_respond_to_invite(t, true);
end $$;
update public.doubles_seasons set state='active'
 where id='da11a000-0000-4000-8000-000000000001';

do $$
declare
  t_bandits uuid; t_prophets uuid; t_doctors uuid;
  a uuid; dt uuid; e uuid; c1 uuid; c2 uuid; m uuid;
begin
  select id into t_bandits  from public.doubles_teams where name='Baseline Bandits';
  select id into t_prophets from public.doubles_teams where name='Net Prophets';
  select id into t_doctors  from public.doubles_teams where name='Topspin Doctors';
  select id into a  from auth.users where email='dubs.alpha@volee.test';
  select id into dt from auth.users where email='test18489@volee.test';
  select id into e  from auth.users where email='dubs.echo@volee.test';

  -- (1) A challenge WAITING on Alpha to accept — screenshot the Accept/Decline
  perform set_config('request.jwt.claims', json_build_object('sub',e)::text, true);
  select public.doubles_send_challenge(t_bandits,'competitive',
         now() + interval '3 days','Freedom Park',35.20,-80.85,
         'Rematch? Same courts as last time.') into c1;

  -- (2) A score WAITING on Alpha to confirm — screenshot Confirm/Dispute
  perform set_config('request.jwt.claims', json_build_object('sub',dt)::text, true);
  select public.doubles_send_challenge(t_bandits,'competitive',
         now() - interval '1 day','Latta Park',null,null,null) into c2;
  perform set_config('request.jwt.claims', json_build_object('sub',a)::text, true);
  perform public.doubles_respond_to_challenge(c2,'accept');
  perform set_config('request.jwt.claims', json_build_object('sub',dt)::text, true);
  select public.doubles_report_score(c2,
    '[{"challenger_games":6,"challenged_games":7},
      {"challenger_games":3,"challenged_games":6}]'::jsonb) into m;
end $$;

-- (3) Flex: one mixed (Charlie + Gigi), one plain, both open.
do $$
declare c uuid; g uuid; f uuid;
begin
  select id into c from auth.users where email='dubs.charlie@volee.test';
  select id into g from auth.users where email='dubs.gigi@volee.test';
  select id into f from auth.users where email='dubs.foxtrot@volee.test';

  perform set_config('request.jwt.claims', json_build_object('sub',c)::text, true);
  perform public.doubles_flex_create_request(
    now() + interval '2 days', g, 90, 'Freedom Park Courts', 35.20, -80.85,
    true, '{}'::numeric[], 'Both', 'first_to_fill');

  perform set_config('request.jwt.claims', json_build_object('sub',f)::text, true);
  perform public.doubles_flex_create_request(
    now() + interval '5 days', null, 120, 'Jetton Park', 35.45, -80.90,
    false, array[3.0,3.5,4.0]::numeric[], 'Both', 'manual');
end $$;


-- ---------------------------------------------------------------------------
-- Friendships
-- ---------------------------------------------------------------------------
-- Registration is friends-only, so the partner picker needs real friendships
-- or it correctly shows an empty list.
insert into public.friendships (user_id, friend_id, status)
select a.id, b.id, 'accepted'
from auth.users a, auth.users b
where a.email = 'dubs.charlie@volee.test'
  and b.email in ('dubs.echo@volee.test','dubs.foxtrot@volee.test',
                  'dubs.hotel@volee.test','dubs.india@volee.test',
                  'dubs.delta@volee.test','dubs.gigi@volee.test')
  and not exists (select 1 from public.friendships f
                   where (f.user_id=a.id and f.friend_id=b.id)
                      or (f.user_id=b.id and f.friend_id=a.id));

insert into public.friendships (user_id, friend_id, status)
select a.id, b.id, 'accepted'
from auth.users a, auth.users b
where a.email = 'dubs.alpha@volee.test'
  and b.email in ('dubs.bravo@volee.test','dubs.echo@volee.test',
                  'dubs.foxtrot@volee.test','dubs.charlie@volee.test')
  and not exists (select 1 from public.friendships f
                   where (f.user_id=a.id and f.friend_id=b.id)
                      or (f.user_id=b.id and f.friend_id=a.id));

-- ---------------------------------------------------------------------------
-- 8. A permanently unregistered account, for the team-building demo
-- ---------------------------------------------------------------------------
-- REQ-T1 teams are 2-4 players, so the registration demo needs someone with
-- THREE eligible friends and no team of their own. Charlie used to be that
-- account, but Charlie gets consumed the moment anyone registers him during a
-- walkthrough. Juliet never joins a team in this script, so the picker always
-- has a fresh 2-4 roster to build.
--
--   dubs.juliet@volee.test / VoleeDubs!Juliet26
--
do $$
declare rec record; v_id uuid;
begin
  for rec in select * from (values
      ('dubs.juliet@volee.test','VoleeDubs!Juliet26','Dubs Juliet','Mens',3.5)
  ) as t(email,pw,name,gender,ntrp) loop
    if exists (select 1 from auth.users where email=rec.email) then continue; end if;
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
      rec.email, extensions.crypt(rec.pw, extensions.gen_salt('bf')),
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

-- Five friends, all 3.5 Mens, so a full four-player roster can be built and
-- there are still spares left over to swap in.
insert into public.friendships (user_id, friend_id, status)
select a.id, b.id, 'accepted'
from auth.users a, auth.users b
where a.email = 'dubs.juliet@volee.test'
  and b.email in ('dubs.bravo@volee.test','dubs.echo@volee.test',
                  'dubs.foxtrot@volee.test','dubs.hotel@volee.test',
                  'dubs.india@volee.test')
  and not exists (select 1 from public.friendships f
                   where (f.user_id=a.id and f.friend_id=b.id)
                      or (f.user_id=b.id and f.friend_id=a.id));

-- Juliet befriends Charlie, who is already on a Winter 2027 team. Gives the
-- picker a live REQ-T4 "on a team" case to demonstrate, the way Delta gives it
-- a live rating-band case.
insert into public.friendships (user_id, friend_id, status)
select a.id, b.id, 'accepted'
from auth.users a, auth.users b
where a.email = 'dubs.juliet@volee.test'
  and b.email in ('dubs.charlie@volee.test','dubs.delta@volee.test')
  and not exists (select 1 from public.friendships f
                   where (f.user_id=a.id and f.friend_id=b.id)
                      or (f.user_id=b.id and f.friend_id=a.id));
