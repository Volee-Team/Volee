-- Regression probe for Tara 2026-05-05: "winning an unranked match made
-- me climb the ladder". The fix gates the rating bump on
-- COALESCE(is_ranked, true) — so this probe sets up an unranked match
-- between two existing players, calls the RPC, and verifies the
-- winner's rating + tier are untouched.
--
-- Run via mcp__supabase__execute_sql whenever auditing the score-report
-- path.

DO $$
DECLARE
  v_winner_id uuid;
  v_loser_id  uuid;
  v_chal_id   uuid;
  r0 INT; r1 INT; t0 INT; t1 INT;
BEGIN
  -- Prefer a junior friended pair so the friend-gate trigger doesn't
  -- block the test challenge insert. Fall back to adults if no pair
  -- exists (adults bypass the friend gate).
  SELECT f.user_id, f.friend_id INTO v_winner_id, v_loser_id
    FROM friendships f
    JOIN profiles p1 ON p1.id = f.user_id
    JOIN profiles p2 ON p2.id = f.friend_id
   WHERE f.status = 'accepted'
     AND p1.tier IS NOT NULL AND p2.tier IS NOT NULL
   LIMIT 1;

  IF v_winner_id IS NULL THEN
    SELECT id INTO v_winner_id FROM profiles WHERE ntrp IS NOT NULL LIMIT 1;
    SELECT id INTO v_loser_id  FROM profiles WHERE ntrp IS NOT NULL AND id <> v_winner_id LIMIT 1;
  END IF;

  IF v_winner_id IS NULL OR v_loser_id IS NULL THEN
    RAISE NOTICE 'no usable pair; skipping probe';
    RETURN;
  END IF;

  SELECT rating, tier INTO r0, t0 FROM profiles WHERE id = v_winner_id;

  INSERT INTO challenges (id, from_user, to_user, sport, status, is_ranked, challenge_type)
  VALUES (gen_random_uuid(), v_winner_id, v_loser_id, 'tennis', 'accepted', false, 'direct')
  RETURNING id INTO v_chal_id;

  PERFORM report_match_result(v_chal_id, v_winner_id, '6-2 6-3');

  SELECT rating, tier INTO r1, t1 FROM profiles WHERE id = v_winner_id;

  IF r1 <> r0 THEN
    RAISE EXCEPTION 'unranked match changed rating: % -> %', r0, r1;
  END IF;
  IF t1 IS DISTINCT FROM t0 THEN
    RAISE EXCEPTION 'unranked match changed tier: % -> %', t0, t1;
  END IF;

  RAISE NOTICE 'unranked probe OK: rating=%, tier=% unchanged.', r1, t1;

  DELETE FROM matches WHERE challenge_id = v_chal_id;
  DELETE FROM challenges WHERE id = v_chal_id;
END $$;
