-- Probe: unranked match must NOT bump rating/tier/ntrp.
--
-- Pair-test:
--   PART A - unranked match: assert rating + ntrp UNCHANGED.
--   PART B - ranked match:   assert rating climbed (sanity check that
--                            the guard didn't break the normal path).
--
-- Pattern: each block is a DO that creates a synthetic challenge between
-- two existing adult NTRP users (no friend gate), calls the RPC, asserts,
-- and cleans up. On failure the RAISE EXCEPTION rolls back the whole DO
-- block - including the profile UPDATE - so the probe is non-destructive
-- regardless of outcome.
--
-- Update the v_p1 / v_p2 UUIDs below if those test profiles are deleted.
--
-- Run via:
--   mcp__supabase__execute_sql with this file's contents.
-- Expected: two PASS notices and no error.

DO $$
DECLARE
    v_p1 UUID := '015601b5-1aa1-4f39-a561-af0ea847d379'; -- John 2 Dsouza, Mens, Atlanta, ntrp 3.5
    v_p2 UUID := '6f7bba71-04a8-4eae-8f5c-2e261a08d0b0'; -- John Test,    Mens, Atlanta, ntrp 3.5
    v_challenge_id UUID;
    v_rating_before INT;
    v_ntrp_before   NUMERIC(2,1);
    v_rating_after  INT;
    v_ntrp_after    NUMERIC(2,1);
BEGIN
    SELECT rating, ntrp INTO v_rating_before, v_ntrp_before
      FROM profiles WHERE id = v_p1;

    INSERT INTO challenges (from_user, to_user, status, challenge_type, is_ranked, match_format, sport)
    VALUES (v_p1, v_p2, 'accepted', 'direct', false, 'unstructured', 'tennis')
    RETURNING id INTO v_challenge_id;

    PERFORM report_match_result(v_challenge_id, v_p1, '6-0,6-0');

    SELECT rating, ntrp INTO v_rating_after, v_ntrp_after
      FROM profiles WHERE id = v_p1;

    IF v_rating_after IS DISTINCT FROM v_rating_before THEN
        RAISE EXCEPTION 'FAIL (unranked): rating changed % → % (BUG IS BACK)', v_rating_before, v_rating_after;
    END IF;
    IF v_ntrp_after IS DISTINCT FROM v_ntrp_before THEN
        RAISE EXCEPTION 'FAIL (unranked): ntrp changed % → %', v_ntrp_before, v_ntrp_after;
    END IF;

    DELETE FROM matches    WHERE challenge_id = v_challenge_id;
    DELETE FROM challenges WHERE id = v_challenge_id;

    RAISE NOTICE 'PASS (unranked): rating=% ntrp=% unchanged', v_rating_before, v_ntrp_before;
END $$;

DO $$
DECLARE
    v_p1 UUID := '015601b5-1aa1-4f39-a561-af0ea847d379';
    v_p2 UUID := '6f7bba71-04a8-4eae-8f5c-2e261a08d0b0';
    v_challenge_id UUID;
    v_rating_before INT;
    v_ntrp_before   NUMERIC(2,1);
    v_rating_after  INT;
    v_ntrp_after    NUMERIC(2,1);
BEGIN
    SELECT rating, ntrp INTO v_rating_before, v_ntrp_before
      FROM profiles WHERE id = v_p1;

    INSERT INTO challenges (from_user, to_user, status, challenge_type, is_ranked, match_format, sport)
    VALUES (v_p1, v_p2, 'accepted', 'direct', true, 'bestOf3', 'tennis')
    RETURNING id INTO v_challenge_id;

    PERFORM report_match_result(v_challenge_id, v_p1, '6-0,6-0');

    SELECT rating, ntrp INTO v_rating_after, v_ntrp_after
      FROM profiles WHERE id = v_p1;

    IF v_rating_after <= v_rating_before THEN
        RAISE EXCEPTION 'FAIL (ranked): rating did NOT climb (before=% after=%)', v_rating_before, v_rating_after;
    END IF;

    -- Restore so the probe is non-destructive.
    UPDATE profiles SET rating = v_rating_before, ntrp = v_ntrp_before WHERE id = v_p1;
    DELETE FROM matches    WHERE challenge_id = v_challenge_id;
    DELETE FROM challenges WHERE id = v_challenge_id;

    RAISE NOTICE 'PASS (ranked): rating climbed % → %', v_rating_before, v_rating_after;
END $$;
