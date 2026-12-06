-- Rank deltas on completed matches were off by one whenever two players on
-- the same ladder had identical ratings. The RPC was using Olympic-style
-- ranking (`COUNT(rating > X) + 1`, ties share a rank), but the UI ladder
-- displays sequential ranks (1..N, ties broken by stable sort). With 3
-- players on a ladder, two tied at the top → RPC says ranks 1,1,3, UI
-- shows 1,2,3. The mismatch surfaced as "I went 3rd → 1st but the card
-- says 2nd → 1st".
--
-- Fix: compute each player's rank with ROW_NUMBER over (rating DESC, id ASC).
-- The Swift side uses the same (rating desc, id asc) ordering so the two
-- agree exactly.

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
    v_new_rating     INT;
    v_new_tier       INT;
    v_p1_pos_before  INT;
    v_p2_pos_before  INT;
    v_p1_pos_after   INT;
    v_p2_pos_after   INT;
BEGIN
    SELECT * INTO v_challenge FROM challenges WHERE id = p_challenge_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Challenge not found: %', p_challenge_id; END IF;

    SELECT * INTO v_p1 FROM profiles WHERE id = v_challenge.from_user;
    SELECT * INTO v_p2 FROM profiles WHERE id = v_challenge.to_user;

    -- BEFORE positions: sequential rank within each player's own ladder.
    -- Tiebreaker (id ASC) matches the Swift sort so UI rank == stored rank.
    SELECT pos INTO v_p1_pos_before FROM (
        SELECT id, ROW_NUMBER() OVER (ORDER BY COALESCE(rating,100) DESC, id ASC) AS pos
          FROM profiles
         WHERE LOWER(COALESCE(city,''))   = LOWER(COALESCE(v_p1.city,''))
           AND COALESCE(tier,1)           = COALESCE(v_p1.tier,1)
           AND COALESCE(gender,'')        = COALESCE(v_p1.gender,'')
    ) t WHERE id = v_p1.id;

    SELECT pos INTO v_p2_pos_before FROM (
        SELECT id, ROW_NUMBER() OVER (ORDER BY COALESCE(rating,100) DESC, id ASC) AS pos
          FROM profiles
         WHERE LOWER(COALESCE(city,''))   = LOWER(COALESCE(v_p2.city,''))
           AND COALESCE(tier,1)           = COALESCE(v_p2.tier,1)
           AND COALESCE(gender,'')        = COALESCE(v_p2.gender,'')
    ) t WHERE id = v_p2.id;

    IF p_winner_id = v_p1.id THEN
        v_winner := v_p1; v_loser := v_p2;
    ELSE
        v_winner := v_p2; v_loser := v_p1;
    END IF;

    IF COALESCE(v_winner.rating, 100) <= COALESCE(v_loser.rating, 100) THEN
        v_new_rating := LEAST(700, COALESCE(v_loser.rating, 100) + 1);
    ELSE
        v_new_rating := LEAST(700, COALESCE(v_winner.rating, 100) + 3);
    END IF;

    v_new_tier := CASE
        WHEN v_new_rating < 200 THEN 1
        WHEN v_new_rating < 300 THEN 2
        WHEN v_new_rating < 400 THEN 3
        WHEN v_new_rating < 500 THEN 4
        WHEN v_new_rating < 600 THEN 5
        ELSE 6 END;

    UPDATE profiles SET rating = v_new_rating, tier = v_new_tier WHERE id = v_winner.id;

    v_winner.rating := v_new_rating;
    v_winner.tier   := v_new_tier;
    IF p_winner_id = v_p1.id THEN v_p1 := v_winner; ELSE v_p2 := v_winner; END IF;

    SELECT pos INTO v_p1_pos_after FROM (
        SELECT id, ROW_NUMBER() OVER (ORDER BY COALESCE(rating,100) DESC, id ASC) AS pos
          FROM profiles
         WHERE LOWER(COALESCE(city,''))   = LOWER(COALESCE(v_p1.city,''))
           AND COALESCE(tier,1)           = COALESCE(v_p1.tier,1)
           AND COALESCE(gender,'')        = COALESCE(v_p1.gender,'')
    ) t WHERE id = v_p1.id;

    SELECT pos INTO v_p2_pos_after FROM (
        SELECT id, ROW_NUMBER() OVER (ORDER BY COALESCE(rating,100) DESC, id ASC) AS pos
          FROM profiles
         WHERE LOWER(COALESCE(city,''))   = LOWER(COALESCE(v_p2.city,''))
           AND COALESCE(tier,1)           = COALESCE(v_p2.tier,1)
           AND COALESCE(gender,'')        = COALESCE(v_p2.gender,'')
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
