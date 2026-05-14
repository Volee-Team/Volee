-- seed-alex-test-data.sql
--
-- Idempotent seed for Alex's personal test account. Wipes Alex's
-- existing friendships / challenges / matches / messages then drops
-- in a realistic spread so every screen has something to look at:
--
--   FRIENDS:
--     - 3 accepted friends
--     - 2 incoming friend requests waiting on Alex
--
--   CHALLENGES:
--     - 1 incoming pending challenge (Alex needs to accept/decline)
--     - 1 outgoing pending challenge (waiting on opponent)
--     - 1 accepted/upcoming match scheduled for tomorrow
--     - 1 score-pending past match (Alex needs to confirm score)
--     - 2 fully completed past matches in history
--
--   MESSAGES:
--     - 2 conversations with 4-5 messages each
--
-- Run via:
--   mcp__supabase__execute_sql with this file's contents,
-- OR paste into Supabase Dashboard → SQL Editor.
--
-- Safe to run repeatedly. Each run resets Alex's data to the same
-- baseline.

DO $$
DECLARE
    -- Alex Epstein (mens NTRP 3.5, Atlanta, DOB 2007-01-02 = adult)
    v_alex UUID := '4d7c0106-4d51-4e35-b7b8-ebc360a32e98';

    -- Supporting cast (all adult mens NTRP 3.5 in Atlanta, except Tara)
    v_john_test   UUID := '6f7bba71-04a8-4eae-8f5c-2e261a08d0b0';  -- John Test, 1997
    v_john_2      UUID := '015601b5-1aa1-4f39-a561-af0ea847d379';  -- John 2 Dsouza, 1998
    v_roger       UUID := '10d693b3-950b-4f2a-8cc8-a99198cb4ffd';  -- Roger Federer, 2001
    v_john_d      UUID := '80e267fd-69eb-4f12-bac9-509101665c3e';  -- John Dsouza, 2006
    v_tara        UUID := 'b1c37286-9c3b-41fd-8949-697969ed3dd9';  -- Tara Brown, womens 4.0 Charlotte

    -- Challenge IDs we'll reuse when inserting matches.
    v_ch_completed_1 UUID := gen_random_uuid();
    v_ch_completed_2 UUID := gen_random_uuid();
    v_ch_score_pending UUID := gen_random_uuid();
BEGIN

    ----------------------------------------------------------------
    -- 1. WIPE Alex's existing data so the seed is idempotent.
    ----------------------------------------------------------------

    -- Messages first (no FK out, simple).
    DELETE FROM messages
     WHERE from_user = v_alex OR to_user = v_alex;

    -- Matches that reference Alex's challenges (CASCADE on challenge_id
    -- isn't guaranteed; delete explicitly).
    DELETE FROM matches
     WHERE p1 = v_alex OR p2 = v_alex;

    -- Challenges (CASCADE cleans up anything keyed off challenge_id).
    DELETE FROM challenges
     WHERE from_user = v_alex OR to_user = v_alex;

    -- Friendships (both directions).
    DELETE FROM friendships
     WHERE user_id = v_alex OR friend_id = v_alex;

    ----------------------------------------------------------------
    -- 2. FRIENDSHIPS
    ----------------------------------------------------------------

    -- Accepted: Alex ↔ John Test, Alex ↔ John 2 Dsouza, Alex ↔ Roger
    INSERT INTO friendships (user_id, friend_id, status, created_at) VALUES
      (v_alex,      v_john_test, 'accepted', NOW() - INTERVAL '30 days'),
      (v_alex,      v_john_2,    'accepted', NOW() - INTERVAL '21 days'),
      (v_alex,      v_roger,     'accepted', NOW() - INTERVAL '10 days');

    -- Pending INCOMING (other user sent, Alex needs to accept).
    INSERT INTO friendships (user_id, friend_id, status, created_at) VALUES
      (v_john_d,    v_alex, 'pending', NOW() - INTERVAL '2 days'),
      (v_tara,      v_alex, 'pending', NOW() - INTERVAL '6 hours');

    ----------------------------------------------------------------
    -- 3. CHALLENGES
    ----------------------------------------------------------------

    -- 3a. Incoming PENDING - John Test challenged Alex.
    INSERT INTO challenges (
        from_user, to_user, sport, status, scheduled_for,
        location_name, match_format, challenge_type, is_ranked,
        message
    ) VALUES (
        v_john_test, v_alex, 'tennis', 'pending', NOW() + INTERVAL '3 days' + INTERVAL '14 hours',
        'Piedmont Park Courts', 'bestOf3', 'direct', true,
        'Got time Friday afternoon?'
    );

    -- 3b. Outgoing PENDING - Alex sent to John 2 Dsouza, waiting.
    INSERT INTO challenges (
        from_user, to_user, sport, status, scheduled_for,
        location_name, match_format, challenge_type, is_ranked,
        message
    ) VALUES (
        v_alex, v_john_2, 'tennis', 'pending', NOW() + INTERVAL '5 days' + INTERVAL '10 hours',
        'Bitsy Grant Tennis Center', 'proSet', 'direct', true,
        'Rematch?'
    );

    -- 3c. Accepted, scheduled TOMORROW 10am (upcoming match).
    INSERT INTO challenges (
        from_user, to_user, sport, status, scheduled_for,
        location_name, match_format, challenge_type, is_ranked
    ) VALUES (
        v_alex, v_roger, 'tennis', 'accepted', NOW() + INTERVAL '1 day' + INTERVAL '10 hours',
        'Bitsy Grant Tennis Center', 'bestOf3', 'direct', true
    );

    -- 3d. SCORE PENDING - match happened 2 days ago, Roger proposed score
    --     and Alex needs to confirm. Triggers the "score to confirm"
    --     action card on Home + Past tab badge.
    INSERT INTO challenges (
        id, from_user, to_user, sport, status, scheduled_for,
        location_name, match_format, challenge_type, is_ranked,
        proposed_score, proposed_winner, proposed_by
    ) VALUES (
        v_ch_score_pending,
        v_roger, v_alex, 'tennis', 'score_pending', NOW() - INTERVAL '2 days',
        'Piedmont Park Courts', 'fast4', 'direct', true,
        '4-2, 4-1', v_roger, v_roger
    );

    -- 3e. COMPLETED - Alex beat John 2 Dsouza last week.
    INSERT INTO challenges (
        id, from_user, to_user, sport, status, scheduled_for,
        location_name, match_format, challenge_type, is_ranked,
        proposed_score, proposed_winner, proposed_by
    ) VALUES (
        v_ch_completed_1,
        v_alex, v_john_2, 'tennis', 'completed', NOW() - INTERVAL '7 days',
        'Bitsy Grant Tennis Center', 'bestOf3', 'direct', true,
        '6-4, 6-2', v_alex, v_alex
    );

    -- 3f. COMPLETED - Roger beat Alex 3 weeks ago.
    INSERT INTO challenges (
        id, from_user, to_user, sport, status, scheduled_for,
        location_name, match_format, challenge_type, is_ranked,
        proposed_score, proposed_winner, proposed_by
    ) VALUES (
        v_ch_completed_2,
        v_alex, v_roger, 'tennis', 'completed', NOW() - INTERVAL '21 days',
        'Piedmont Park Courts', 'bestOf3', 'direct', true,
        '3-6, 5-7', v_roger, v_roger
    );

    ----------------------------------------------------------------
    -- 4. MATCHES (paired with the two fully-completed challenges)
    ----------------------------------------------------------------

    INSERT INTO matches (
        challenge_id, sport, p1, p2, winner, reported_by, status, score, played_at,
        p1_rank_before, p1_rank_after, p2_rank_before, p2_rank_after, is_ranked
    ) VALUES
      (v_ch_completed_1, 'tennis', v_alex, v_john_2,  v_alex,  v_alex,  'confirmed', '6-4, 6-2',  NOW() - INTERVAL '7 days',
        5, 4, 3, 4, true),
      (v_ch_completed_2, 'tennis', v_alex, v_roger,   v_roger, v_roger, 'confirmed', '3-6, 5-7', NOW() - INTERVAL '21 days',
        4, 5, 2, 1, true);

    ----------------------------------------------------------------
    -- 5. MESSAGES (two conversations: John Test + Roger)
    ----------------------------------------------------------------

    -- With John Test (accepted friend).
    INSERT INTO messages (from_user, to_user, body, created_at, read_at) VALUES
      (v_alex,      v_john_test, 'gg yesterday',                              NOW() - INTERVAL '3 days' - INTERVAL '2 hours', NOW() - INTERVAL '3 days'),
      (v_john_test, v_alex,      'yeah man your backhand is dialed in',       NOW() - INTERVAL '3 days' - INTERVAL '1 hour',  NOW() - INTERVAL '3 days'),
      (v_alex,      v_john_test, 'lol thanks, rematch next week?',            NOW() - INTERVAL '3 days',                       NOW() - INTERVAL '2 days'),
      (v_john_test, v_alex,      'yeah Friday afternoon works',               NOW() - INTERVAL '2 days' - INTERVAL '6 hours', NOW() - INTERVAL '2 days'),
      (v_john_test, v_alex,      'just sent a challenge - hit accept',        NOW() - INTERVAL '1 day',                        NULL);

    -- With Roger (upcoming match).
    INSERT INTO messages (from_user, to_user, body, created_at, read_at) VALUES
      (v_roger, v_alex,  'tomorrow 10am at Bitsy still good?',                NOW() - INTERVAL '6 hours', NOW() - INTERVAL '5 hours'),
      (v_alex,  v_roger, 'yep see you there',                                  NOW() - INTERVAL '5 hours', NOW() - INTERVAL '5 hours'),
      (v_roger, v_alex,  'bring a can of balls, mine are dead',                NOW() - INTERVAL '4 hours', NOW() - INTERVAL '4 hours'),
      (v_alex,  v_roger, 'got you',                                            NOW() - INTERVAL '3 hours', NULL),
      (v_roger, v_alex,  'gl 🎾',                                              NOW() - INTERVAL '1 hour',  NULL);

    RAISE NOTICE 'PASS: seeded Alex (%) with 3 accepted + 2 pending friends, 6 challenges, 2 completed matches, 10 messages',
        v_alex;
END $$;

-- Quick sanity check after running:
--   SELECT count(*) friends      FROM friendships  WHERE user_id = '4d7c0106-...' OR friend_id = '4d7c0106-...';
--   SELECT status, count(*)      FROM challenges   WHERE from_user = '4d7c0106-...' OR to_user = '4d7c0106-...' GROUP BY status;
--   SELECT count(*) matches      FROM matches      WHERE p1 = '4d7c0106-...' OR p2 = '4d7c0106-...';
--   SELECT count(*) messages     FROM messages     WHERE from_user = '4d7c0106-...' OR to_user = '4d7c0106-...';
