-- report_match_result(p_challenge_id, p_winner_id, p_score)
-- Same +1 / +3 rating math as before, but now branches on whether each
-- player is on the junior tier ladder (tier non-null, ntrp null) or the
-- adult NTRP ladder (tier null, ntrp non-null):
--   * "Your ladder" position uses ntrp for adults, tier for juniors.
--     Adult and junior rows never share a ladder.
--   * After the rating bump, the winner's tier OR ntrp is recomputed -
--     never both. Adult ntrp buckets are 50 rating points wide
--     (NTRP*100 = rating), clamped to [1.5, 7.0].
-- Loser unchanged. Cap 700.
--
-- 2026-05-12: re-added the `is_ranked` guard. Unstructured / Fast4-Casual
-- matches (challenges.is_ranked = false) record a row in `matches` but do
-- NOT bump the winner's rating/tier/ntrp. Regression probe lives at
-- tests/sql/report_match_unranked_no_rating_change.sql.
--
-- The tier/ntrp recomputation CASE here MUST mirror NTRP.bucket(forRating:)
-- in Profile+Adult.swift and ProfileRepository.tierFromRating - if you
-- change the bucket boundaries on one side, change the other and run
-- tests/sql/report_match_result_buckets.sql to confirm.

CREATE OR REPLACE FUNCTION public.report_match_result(
    p_challenge_id uuid,
    p_winner_id    uuid,
    p_score        text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public'
SET row_security TO 'off'
AS $function$
DECLARE
    v_challenge      challenges%ROWTYPE;
    v_p1             profiles%ROWTYPE;
    v_p2             profiles%ROWTYPE;
    v_winner         profiles%ROWTYPE;
    v_loser          profiles%ROWTYPE;
    v_is_ranked      BOOLEAN;
    v_new_rating     INT;
    v_new_tier       INT;
    v_new_ntrp       NUMERIC(2,1);
    v_p1_pos_before  INT;
    v_p2_pos_before  INT;
    v_p1_pos_after   INT;
    v_p2_pos_after   INT;
BEGIN
    SELECT * INTO v_challenge FROM challenges WHERE id = p_challenge_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Challenge not found: %', p_challenge_id; END IF;

    -- Default to ranked when the column is null (legacy rows pre-dating
    -- the is_ranked column should bump, matching old behaviour).
    v_is_ranked := COALESCE(v_challenge.is_ranked, true);

    SELECT * INTO v_p1 FROM profiles WHERE id = v_challenge.from_user;
    SELECT * INTO v_p2 FROM profiles WHERE id = v_challenge.to_user;

    SELECT pos INTO v_p1_pos_before FROM (
        SELECT id, ROW_NUMBER() OVER (ORDER BY COALESCE(rating,100) DESC, id ASC) AS pos
          FROM profiles
         WHERE LOWER(COALESCE(city,'')) = LOWER(COALESCE(v_p1.city,''))
           AND COALESCE(gender,'')      = COALESCE(v_p1.gender,'')
           AND (
                (v_p1.ntrp IS NOT NULL AND ntrp = v_p1.ntrp)
             OR (v_p1.ntrp IS NULL AND ntrp IS NULL AND COALESCE(tier,1) = COALESCE(v_p1.tier,1))
           )
    ) t WHERE id = v_p1.id;

    SELECT pos INTO v_p2_pos_before FROM (
        SELECT id, ROW_NUMBER() OVER (ORDER BY COALESCE(rating,100) DESC, id ASC) AS pos
          FROM profiles
         WHERE LOWER(COALESCE(city,'')) = LOWER(COALESCE(v_p2.city,''))
           AND COALESCE(gender,'')      = COALESCE(v_p2.gender,'')
           AND (
                (v_p2.ntrp IS NOT NULL AND ntrp = v_p2.ntrp)
             OR (v_p2.ntrp IS NULL AND ntrp IS NULL AND COALESCE(tier,1) = COALESCE(v_p2.tier,1))
           )
    ) t WHERE id = v_p2.id;

    IF p_winner_id = v_p1.id THEN
        v_winner := v_p1; v_loser := v_p2;
    ELSE
        v_winner := v_p2; v_loser := v_p1;
    END IF;

    -- Only apply the rating/tier/ntrp bump on RANKED matches. Unranked
    -- matches (Fast4 Casual, Unstructured) still record into `matches`
    -- but leave the ladder untouched.
    IF v_is_ranked THEN
        IF COALESCE(v_winner.rating, 100) <= COALESCE(v_loser.rating, 100) THEN
            v_new_rating := LEAST(700, COALESCE(v_loser.rating, 100) + 1);
        ELSE
            v_new_rating := LEAST(700, COALESCE(v_winner.rating, 100) + 3);
        END IF;

        -- Junior path: recompute tier from rating (100-pt buckets).
        IF v_winner.ntrp IS NULL THEN
            v_new_tier := CASE
                WHEN v_new_rating < 200 THEN 1
                WHEN v_new_rating < 300 THEN 2
                WHEN v_new_rating < 400 THEN 3
                WHEN v_new_rating < 500 THEN 4
                WHEN v_new_rating < 600 THEN 5
                ELSE 6 END;
            v_new_ntrp := NULL;
        ELSE
            -- Adult path: recompute ntrp bucket from rating (50-pt buckets).
            -- Mirrors NTRP.bucket(forRating:) on the iOS side.
            v_new_tier := NULL;
            v_new_ntrp := CASE
                WHEN v_new_rating < 200 THEN 1.5
                WHEN v_new_rating < 250 THEN 2.0
                WHEN v_new_rating < 300 THEN 2.5
                WHEN v_new_rating < 350 THEN 3.0
                WHEN v_new_rating < 400 THEN 3.5
                WHEN v_new_rating < 450 THEN 4.0
                WHEN v_new_rating < 500 THEN 4.5
                WHEN v_new_rating < 550 THEN 5.0
                WHEN v_new_rating < 600 THEN 5.5
                WHEN v_new_rating < 650 THEN 6.0
                WHEN v_new_rating < 700 THEN 6.5
                ELSE 7.0 END;
        END IF;

        UPDATE profiles
           SET rating = v_new_rating,
               tier   = v_new_tier,
               ntrp   = v_new_ntrp
         WHERE id = v_winner.id;

        v_winner.rating := v_new_rating;
        v_winner.tier   := v_new_tier;
        v_winner.ntrp   := v_new_ntrp;
        IF p_winner_id = v_p1.id THEN v_p1 := v_winner; ELSE v_p2 := v_winner; END IF;
    END IF;

    SELECT pos INTO v_p1_pos_after FROM (
        SELECT id, ROW_NUMBER() OVER (ORDER BY COALESCE(rating,100) DESC, id ASC) AS pos
          FROM profiles
         WHERE LOWER(COALESCE(city,'')) = LOWER(COALESCE(v_p1.city,''))
           AND COALESCE(gender,'')      = COALESCE(v_p1.gender,'')
           AND (
                (v_p1.ntrp IS NOT NULL AND ntrp = v_p1.ntrp)
             OR (v_p1.ntrp IS NULL AND ntrp IS NULL AND COALESCE(tier,1) = COALESCE(v_p1.tier,1))
           )
    ) t WHERE id = v_p1.id;

    SELECT pos INTO v_p2_pos_after FROM (
        SELECT id, ROW_NUMBER() OVER (ORDER BY COALESCE(rating,100) DESC, id ASC) AS pos
          FROM profiles
         WHERE LOWER(COALESCE(city,'')) = LOWER(COALESCE(v_p2.city,''))
           AND COALESCE(gender,'')      = COALESCE(v_p2.gender,'')
           AND (
                (v_p2.ntrp IS NOT NULL AND ntrp = v_p2.ntrp)
             OR (v_p2.ntrp IS NULL AND ntrp IS NULL AND COALESCE(tier,1) = COALESCE(v_p2.tier,1))
           )
    ) t WHERE id = v_p2.id;

    UPDATE challenges
       SET status = 'completed', proposed_score = p_score, proposed_winner = p_winner_id
     WHERE id = p_challenge_id;

    INSERT INTO matches (
        challenge_id, p1, p2, winner, reported_by, score, played_at,
        p1_rank_before, p1_rank_after,
        p2_rank_before, p2_rank_after,
        sport
    ) VALUES (
        p_challenge_id,
        v_challenge.from_user,
        v_challenge.to_user,
        p_winner_id,
        p_winner_id,
        p_score,
        NOW(),
        v_p1_pos_before, v_p1_pos_after,
        v_p2_pos_before, v_p2_pos_after,
        COALESCE(v_challenge.sport, 'tennis')
    );
END;
$function$;
