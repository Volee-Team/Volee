-- ===========================================================================
-- demo_core_app.sql — make the MAIN app look alive for a demo
-- ===========================================================================
--
--   supabase db query --linked -f supabase/seed/demo_core_app.sql
--
-- The doubles seeds fill the doubles feature. This one fills everything a
-- coworker actually sees on a normal build: the singles ladder, match history,
-- challenges and messages. Doubles is behind `#if DEBUG`, so on TestFlight or
-- the App Store it does not exist — this is the app they'll be looking at.
--
-- Run it AFTER doubles_demo_stage.sql (or doubles_fresh_start.sql). It only
-- touches the @volee.test accounts those scripts create, and adds to them.
--
-- ===========================================================================
-- 🚨 WHY THIS MOVES EVERYONE TO ASHEVILLE
-- ===========================================================================
-- The test accounts were in "Charlotte, NC". So are 98 REAL users.
--
-- The ladder is city-scoped (client-side, in LadderView) and pulls every
-- profile with a rating, so a dozen fake players were sitting on the real
-- Charlotte 3.5 ladder alongside actual people — appearing in their rankings,
-- and challengeable by them. That's not a demo problem, it's a live one.
--
-- Asheville has zero real users, isn't in LadderView's `knownCities` list (so
-- it title-cases cleanly to "Asheville" and forms its own ladder), and reads
-- as a real place in a screenshot. The demo world becomes self-contained.
--
-- ⚠️ STILL LEAKING: player SEARCH has no city filter — ProfileRepository
-- .searchPlayers queries every profile by name. A real user searching "Marcus"
-- will still find Marcus Reed. The names are plausible so the blast radius is
-- small, but the honest fix is a test-account flag filtered at the data layer,
-- which is a code change rather than a seed.
-- ===========================================================================

-- ---------------------------------------------------------------------------
-- 0. Clear anything a previous run of THIS script left behind
-- ---------------------------------------------------------------------------
delete from public.messages
 where from_user in (select id from auth.users where email like '%@volee.test')
    or to_user   in (select id from auth.users where email like '%@volee.test');

delete from public.matches
 where p1 in (select id from auth.users where email like '%@volee.test')
    or p2 in (select id from auth.users where email like '%@volee.test');

delete from public.challenges
 where from_user in (select id from auth.users where email like '%@volee.test')
    or to_user   in (select id from auth.users where email like '%@volee.test');

-- ---------------------------------------------------------------------------
-- 1. Move them off the real ladder, and give the ladder a real order
-- ---------------------------------------------------------------------------
-- `rating` is the singles ladder number; `ntrp` is the self-rated bucket that
-- LadderView groups by and that doubles' ±0.5 rule reads. Only `rating` varies
-- here — every 3.5 stays a 3.5, so the doubles seeds keep working.

update public.profiles p
   set city = 'Asheville, NC',
       rating = v.rating,
       bio = v.bio
  from (values
    ('marcus.reed@volee.test',  1180, 'Baseline grinder. Will chase everything.'),
    ('danny.cole@volee.test',   1120, 'Lefty. Serve is the whole plan.'),
    ('ravi.shah@volee.test',    1075, 'Doubles first, singles when talked into it.'),
    ('sam.ellis@volee.test',    1040, 'Weekend player, competitive about it.'),
    ('jonah.frye@volee.test',   1010, 'Back after two years off. Rebuilding.'),
    ('elena.ruiz@volee.test',    990, 'Mixed doubles regular. Big forehand.'),
    ('theo.vance@volee.test',    975, 'All-court. Working on the backhand slice.'),
    ('luca.moretti@volee.test',  940, 'Clay-court habits on hard courts.'),
    ('owen.pike@volee.test',     910, 'Serve and volley, mostly out of stubbornness.'),
    ('noah.brandt@volee.test',   880, 'New to the ladder. Say hi.'),
    ('alex.doyle@volee.test',    845, 'Happy to hit any morning before work.'),
    ('chris.nolan@volee.test',  1350, 'Former college player. 5.0.')
  ) as v(email, rating, bio)
  join auth.users u on u.email = v.email
 where p.id = u.id;

-- ---------------------------------------------------------------------------
-- 2. Match history
-- ---------------------------------------------------------------------------
-- Confirmed singles results spread over the last few weeks, so profiles show a
-- record and the ladder order looks earned rather than assigned. Winners are
-- consistent with the ratings above.

do $$
declare
  ids jsonb := '{}'::jsonb;
  rec record;
  m record;
begin
  for rec in select u.email, u.id from auth.users u where u.email like '%@volee.test' loop
    ids := ids || jsonb_build_object(split_part(rec.email,'@',1), rec.id);
  end loop;

  for m in select * from (values
      ('marcus.reed','danny.cole',   'marcus.reed', '6-4, 6-3',        3),
      ('marcus.reed','sam.ellis',    'marcus.reed', '6-2, 7-5',        9),
      ('marcus.reed','theo.vance',   'marcus.reed', '7-6, 6-4',       16),
      ('danny.cole','ravi.shah',     'danny.cole',  '4-6, 6-3, 10-7',  5),
      ('danny.cole','luca.moretti',  'danny.cole',  '6-1, 6-2',       12),
      ('ravi.shah','jonah.frye',     'ravi.shah',   '6-4, 3-6, 10-8',  7),
      ('ravi.shah','owen.pike',      'ravi.shah',   '6-3, 6-4',       19),
      ('sam.ellis','luca.moretti',   'sam.ellis',   '7-5, 6-4',        4),
      ('sam.ellis','noah.brandt',    'sam.ellis',   '6-0, 6-2',       14),
      ('jonah.frye','theo.vance',    'jonah.frye',  '6-4, 6-4',        8),
      ('theo.vance','owen.pike',     'theo.vance',  '6-2, 6-7, 10-5', 11),
      ('luca.moretti','alex.doyle',  'luca.moretti','6-3, 6-1',        6),
      ('owen.pike','noah.brandt',    'owen.pike',   '7-6, 7-6',       15),
      ('noah.brandt','alex.doyle',   'noah.brandt', '6-4, 6-2',       10),
      ('chris.nolan','marcus.reed',  'chris.nolan', '6-2, 6-1',       21)
  ) as t(a, b, w, score, days_ago) loop
    insert into public.matches
      (sport, p1, p2, winner, reported_by, status, score, played_at, is_ranked, is_self_logged)
    values ('tennis',
            (ids->>m.a)::uuid, (ids->>m.b)::uuid, (ids->>m.w)::uuid, (ids->>m.w)::uuid,
            'confirmed', m.score, now() - (m.days_ago || ' days')::interval, true, false);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- 3. Challenges, so the Challenges tab isn't empty
-- ---------------------------------------------------------------------------

do $$
declare marcus uuid; ravi uuid; sam uuid; jonah uuid; danny uuid; elena uuid;
begin
  select id into marcus from auth.users where email='marcus.reed@volee.test';
  select id into ravi   from auth.users where email='ravi.shah@volee.test';
  select id into sam    from auth.users where email='sam.ellis@volee.test';
  select id into jonah  from auth.users where email='jonah.frye@volee.test';
  select id into danny  from auth.users where email='danny.cole@volee.test';
  select id into elena  from auth.users where email='elena.ruiz@volee.test';

  -- Waiting on Marcus to answer.
  insert into public.challenges
    (sport, from_user, to_user, status, message, scheduled_for,
     location_name, location_lat, location_lng, challenge_type, is_ranked, city)
  values ('tennis', ravi, marcus, 'pending',
          'Rematch? You owe me one after last time.',
          now() + interval '3 days', 'Aston Park Tennis Center',
          35.58, -82.56, 'direct', true, 'Asheville, NC');

  -- Already agreed, hasn't been played.
  insert into public.challenges
    (sport, from_user, to_user, status, message, scheduled_for,
     location_name, location_lat, location_lng, challenge_type, is_ranked, city)
  values ('tennis', marcus, sam, 'accepted',
          'Saturday morning work for you?',
          now() + interval '5 days', 'Weaver Park Courts',
          35.62, -82.55, 'direct', true, 'Asheville, NC');

  -- One Marcus sent that's still out.
  insert into public.challenges
    (sport, from_user, to_user, status, message, scheduled_for,
     location_name, challenge_type, is_ranked, city)
  values ('tennis', marcus, jonah, 'pending',
          'Fancy a hit this week?',
          now() + interval '2 days', 'Aston Park Tennis Center',
          'direct', true, 'Asheville, NC');

  -- A bit of history, so the tab isn't only future-tense.
  insert into public.challenges
    (sport, from_user, to_user, status, message, scheduled_for, challenge_type, is_ranked, city)
  values ('tennis', danny, marcus, 'completed', 'Good luck.',
          now() - interval '3 days', 'direct', true, 'Asheville, NC'),
         ('tennis', elena, marcus, 'declined', 'Up for a hit?',
          now() - interval '8 days', 'direct', true, 'Asheville, NC');
end $$;

-- ---------------------------------------------------------------------------
-- 4. Messages
-- ---------------------------------------------------------------------------
-- Two threads on Marcus, one of them unread, so the inbox shows both states.

do $$
declare marcus uuid; danny uuid; ravi uuid;
begin
  select id into marcus from auth.users where email='marcus.reed@volee.test';
  select id into danny  from auth.users where email='danny.cole@volee.test';
  select id into ravi   from auth.users where email='ravi.shah@volee.test';

  insert into public.messages (from_user, to_user, body, created_at, read_at) values
    (danny,  marcus, 'Good match yesterday — that second set was brutal.',
       now() - interval '2 days' - interval '4 hours', now() - interval '2 days'),
    (marcus, danny,  'Ha, you nearly had me at 5-3. Same time next week?',
       now() - interval '2 days' - interval '3 hours', now() - interval '2 days'),
    (danny,  marcus, 'Deal. I''ll book the court.',
       now() - interval '2 days' - interval '2 hours', now() - interval '2 days'),
    -- Unread, so the badge shows.
    (ravi,   marcus, 'Sent you a challenge for Saturday — courts at Aston are free.',
       now() - interval '5 hours', null);
end $$;

-- ---------------------------------------------------------------------------
-- 5. What you should see
-- ---------------------------------------------------------------------------
select 'demo players in Asheville' as thing, count(*)::text as n
  from public.profiles where city = 'Asheville, NC'
union all select 'real players in Asheville (want 0)', count(*)::text
  from public.profiles p join auth.users u on u.id = p.id
 where p.city = 'Asheville, NC' and u.email not like '%@volee.test'
union all select 'test players still in Charlotte (want 0)', count(*)::text
  from public.profiles p join auth.users u on u.id = p.id
 where p.city ilike '%charlotte%' and u.email like '%@volee.test'
union all select 'confirmed matches', count(*)::text
  from public.matches where status = 'confirmed'
union all select 'challenges', count(*)::text
  from public.challenges c join auth.users u on u.id = c.from_user
 where u.email like '%@volee.test'
union all select 'messages', count(*)::text
  from public.messages m join auth.users u on u.id = m.from_user
 where u.email like '%@volee.test';
