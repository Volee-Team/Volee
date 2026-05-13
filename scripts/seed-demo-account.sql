-- Seed script for the App Review demo account.
--
-- Apple App Review requires a working demo account. Without
-- pre-populated data the reviewer lands on an empty home dashboard
-- and may flag the app as "incomplete."
--
-- This script populates a demo user with:
--   - A profile (NTRP 3.5 Mens in Atlanta)
--   - 5 fake nearby players in their bracket
--   - 2 accepted friendships
--   - 1 pending challenge they sent
--   - 1 pending challenge they received
--   - 2 completed matches (one win, one loss)
--
-- HOW TO USE:
--
--   1. Create the demo auth.users row in Supabase Dashboard
--      (or via supabase.auth.admin.createUser):
--        email:    demo+volee@anthropic.com (or whatever you list in ASC)
--        password: chosen for App Review (document in ASC review notes)
--
--   2. Copy the demo user's UUID and paste it into v_demo_id below.
--
--   3. Run this script via mcp__supabase__execute_sql, or paste into
--      the Supabase SQL editor and execute.
--
--   4. Document the email + password in App Store Connect ->
--      App Review Information -> Demo Account.
--
-- RE-RUNNING: the script uses ON CONFLICT DO NOTHING on the inserts
-- and creates fresh UUIDs each run for fake-player auth rows. Running
-- it twice will create duplicate fake players. To clean up before
-- re-seeding, run the DELETE block at the bottom (commented out by
-- default for safety).

DO $$
DECLARE
    -- !!! REPLACE THIS UUID before running. Get it from
    -- supabase.auth.users after creating the demo account. !!!
    v_demo_id UUID := '00000000-0000-0000-0000-000000000000';

    -- Generated fake-player auth IDs. Real auth.users rows for these
    -- are also created below so the FK constraint is satisfied. The
    -- fake accounts have synthetic emails so they don't conflict with
    -- real users.
    v_p1 UUID := gen_random_uuid();
    v_p2 UUID := gen_random_uuid();
    v_p3 UUID := gen_random_uuid();
    v_p4 UUID := gen_random_uuid();
    v_p5 UUID := gen_random_uuid();
    v_now TIMESTAMPTZ := NOW();
BEGIN

    -- 1. Demo user's profile (NTRP 3.5 Mens, Atlanta).
    INSERT INTO public.profiles (
        id, display_name, sport, rating, tier, ntrp, ntrp_source,
        gender, city, date_of_birth, age_group, username, bio
    ) VALUES (
        v_demo_id, 'Volee Demo', 'tennis', 350,
        NULL, 3.5, 'self_rated',
        'Mens', 'Atlanta, GA', '1990-06-15', NULL, 'voleedemo',
        'App Review demo account.'
    )
    ON CONFLICT (id) DO UPDATE
        SET display_name = EXCLUDED.display_name,
            rating       = EXCLUDED.rating,
            ntrp         = EXCLUDED.ntrp,
            ntrp_source  = EXCLUDED.ntrp_source,
            gender       = EXCLUDED.gender,
            city         = EXCLUDED.city,
            date_of_birth = EXCLUDED.date_of_birth,
            bio          = EXCLUDED.bio;

    -- Player_locations for the demo user (Atlanta downtown).
    INSERT INTO public.player_locations (user_id, location, updated_at)
    VALUES (
        v_demo_id,
        ST_SetSRID(ST_MakePoint(-84.3880, 33.7490), 4326)::geography,
        v_now
    )
    ON CONFLICT (user_id) DO UPDATE
        SET location = EXCLUDED.location, updated_at = EXCLUDED.updated_at;

    -- 2. Five fake nearby players in the same Mens NTRP 3.5 / 4.0
    --    bracket so the discovery feed has content. Each one gets an
    --    auth.users row too (raw insert into auth.users is fine here
    --    since we're using the service role via execute_sql).
    --
    -- NOTE: this DO block can only insert into public schemas.
    -- auth.users inserts must be done by the calling script with
    -- admin privileges or via the Supabase Dashboard. The placeholders
    -- here will fail the FK if the matching auth.users rows don't
    -- exist - create them first (or wrap this script in an edge
    -- function that uses auth.admin.createUser).

    INSERT INTO public.profiles (id, display_name, sport, rating, ntrp, ntrp_source, gender, city)
    VALUES
      (v_p1, 'Alex M',       'tennis', 350, 3.5, 'self_rated', 'Mens', 'Atlanta, GA'),
      (v_p2, 'Sam Patel',    'tennis', 375, 3.5, 'self_rated', 'Mens', 'Atlanta, GA'),
      (v_p3, 'Marcus Jay',   'tennis', 400, 4.0, 'self_rated', 'Mens', 'Atlanta, GA'),
      (v_p4, 'Jamie Lee',    'tennis', 320, 3.0, 'self_rated', 'Mens', 'Atlanta, GA'),
      (v_p5, 'Pat Rivera',   'tennis', 365, 3.5, 'self_rated', 'Mens', 'Atlanta, GA')
    ON CONFLICT (id) DO NOTHING;

    -- Locations for the fake players (small offsets around Atlanta).
    INSERT INTO public.player_locations (user_id, location, updated_at) VALUES
      (v_p1, ST_SetSRID(ST_MakePoint(-84.39, 33.75), 4326)::geography, v_now),
      (v_p2, ST_SetSRID(ST_MakePoint(-84.40, 33.74), 4326)::geography, v_now),
      (v_p3, ST_SetSRID(ST_MakePoint(-84.41, 33.76), 4326)::geography, v_now),
      (v_p4, ST_SetSRID(ST_MakePoint(-84.37, 33.75), 4326)::geography, v_now),
      (v_p5, ST_SetSRID(ST_MakePoint(-84.38, 33.73), 4326)::geography, v_now)
    ON CONFLICT (user_id) DO UPDATE
        SET location = EXCLUDED.location, updated_at = EXCLUDED.updated_at;

    -- 3. Two accepted friendships.
    INSERT INTO public.friendships (user_id, friend_id, status, created_at)
    VALUES
      (v_demo_id, v_p1, 'accepted', v_now - INTERVAL '5 days'),
      (v_demo_id, v_p2, 'accepted', v_now - INTERVAL '3 days')
    ON CONFLICT DO NOTHING;

    -- 4. Pending challenges (demo sent + demo received).
    INSERT INTO public.challenges (
        from_user, to_user, sport, status, challenge_type,
        scheduled_for, location_name, is_ranked, match_format,
        created_at, updated_at
    ) VALUES
      (v_demo_id, v_p1, 'tennis', 'pending', 'direct',
       v_now + INTERVAL '2 days', 'Piedmont Park Courts', true, 'bestOf3',
       v_now - INTERVAL '1 hour', v_now - INTERVAL '1 hour'),
      (v_p2, v_demo_id, 'tennis', 'pending', 'direct',
       v_now + INTERVAL '3 days', 'Atlanta Tennis Center', true, 'bestOf3',
       v_now - INTERVAL '2 hours', v_now - INTERVAL '2 hours');

    -- 5. Two completed matches (one win, one loss).
    INSERT INTO public.challenges (
        id, from_user, to_user, sport, status, challenge_type,
        scheduled_for, is_ranked, match_format,
        proposed_winner, proposed_score, created_at, updated_at
    ) VALUES
      (gen_random_uuid(), v_demo_id, v_p3, 'tennis', 'completed', 'direct',
       v_now - INTERVAL '7 days', true, 'bestOf3',
       v_demo_id, '6-4,6-3', v_now - INTERVAL '8 days', v_now - INTERVAL '7 days'),
      (gen_random_uuid(), v_p4, v_demo_id, 'tennis', 'completed', 'direct',
       v_now - INTERVAL '14 days', true, 'bestOf3',
       v_p4, '6-2,6-4', v_now - INTERVAL '15 days', v_now - INTERVAL '14 days');

    RAISE NOTICE 'Demo account % seeded with 5 nearby players, 2 friendships, 2 pending challenges, 2 completed matches.', v_demo_id;
END $$;

-- =====================================================================
-- CLEANUP (commented out by default). Uncomment + run to wipe the demo
-- data before re-seeding. Replace v_demo_id with the same UUID used above.
-- =====================================================================
--
-- DELETE FROM public.challenges
--  WHERE from_user = '00000000-0000-0000-0000-000000000000'
--     OR to_user   = '00000000-0000-0000-0000-000000000000';
-- DELETE FROM public.friendships
--  WHERE user_id  = '00000000-0000-0000-0000-000000000000'
--     OR friend_id = '00000000-0000-0000-0000-000000000000';
-- DELETE FROM public.player_locations WHERE user_id IN (
--   SELECT id FROM public.profiles WHERE display_name LIKE 'Alex M' OR display_name LIKE 'Sam Patel'
--     OR display_name LIKE 'Marcus Jay' OR display_name LIKE 'Jamie Lee' OR display_name LIKE 'Pat Rivera'
-- );
-- DELETE FROM public.profiles WHERE display_name IN ('Alex M','Sam Patel','Marcus Jay','Jamie Lee','Pat Rivera');
-- -- Note: the demo user's own profile + auth row stays. Delete via
-- -- supabase.auth.admin.deleteUser('00000000-...') if you want a clean slate.
