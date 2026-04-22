-- report_match_result(p_challenge_id, p_winner_id, p_score)
-- Called when a player submits a match result.
-- Updates winner rating/tier, records ladder positions before/after, inserts into matches.
-- Rating rule: beat someone ranked above you → their rating + 1. Beat lower → +3. Loser unchanged. Cap 700.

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
    v_challenge         challenges%ROWTYPE;
    v_winner_profile    profiles%ROWTYPE;
    v_loser_id          UUID;
    v_loser_profile     profiles%ROWTYPE;
    v_new_winner_rating INT;
    v_p1_pos_before     INT;
    v_p2_pos_before     INT;
    v_p1_pos_after      INT;
    v_p2_pos_after      INT;
    v_ladder_city       TEXT;
    v_ladder_tier       INT;
    v_ladder_gender     TEXT;
BEGIN
    SELECT * INTO v_challenge FROM challenges WHERE id = p_challenge_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Challenge not found: %', p_challenge_id; END IF;

    SELECT * INTO v_winner_profile FROM profiles WHERE id = p_winner_id;

    v_loser_id := CASE WHEN v_challenge.from_user = p_winner_id
                       THEN v_challenge.to_user
                       ELSE v_challenge.from_user END;
    SELECT * INTO v_loser_profile FROM profiles WHERE id = v_loser_id;

    v_ladder_city   := LOWER(COALESCE(v_winner_profile.city, ''));
    v_ladder_tier   := COALESCE(v_winner_profile.tier, 1);
    v_ladder_gender := COALESCE(v_winner_profile.gender, '');

    SELECT COUNT(*) + 1 INTO v_p1_pos_before
    FROM profiles
    WHERE LOWER(COALESCE(city,'')) = v_ladder_city
      AND COALESCE(tier,1) = v_ladder_tier
      AND COALESCE(gender,'') = v_ladder_gender
      AND rating > (SELECT rating FROM profiles WHERE id = v_challenge.from_user);

    SELECT COUNT(*) + 1 INTO v_p2_pos_before
    FROM profiles
    WHERE LOWER(COALESCE(city,'')) = v_ladder_city
      AND COALESCE(tier,1) = v_ladder_tier
      AND COALESCE(gender,'') = v_ladder_gender
      AND rating > (SELECT rating FROM profiles WHERE id = v_challenge.to_user);

    IF COALESCE(v_winner_profile.rating, 100) <= COALESCE(v_loser_profile.rating, 100) THEN
        v_new_winner_rating := LEAST(700, COALESCE(v_loser_profile.rating, 100) + 1);
    ELSE
        v_new_winner_rating := LEAST(700, COALESCE(v_winner_profile.rating, 100) + 3);
    END IF;

    UPDATE profiles
    SET rating = v_new_winner_rating,
        tier   = CASE
            WHEN v_new_winner_rating < 200 THEN 1
            WHEN v_new_winner_rating < 300 THEN 2
            WHEN v_new_winner_rating < 400 THEN 3
            WHEN v_new_winner_rating < 500 THEN 4
            WHEN v_new_winner_rating < 600 THEN 5
            ELSE 6 END
    WHERE id = p_winner_id;

    SELECT COUNT(*) + 1 INTO v_p1_pos_after
    FROM profiles
    WHERE LOWER(COALESCE(city,'')) = v_ladder_city
      AND COALESCE(tier,1) = v_ladder_tier
      AND COALESCE(gender,'') = v_ladder_gender
      AND rating > (SELECT rating FROM profiles WHERE id = v_challenge.from_user);

    SELECT COUNT(*) + 1 INTO v_p2_pos_after
    FROM profiles
    WHERE LOWER(COALESCE(city,'')) = v_ladder_city
      AND COALESCE(tier,1) = v_ladder_tier
      AND COALESCE(gender,'') = v_ladder_gender
      AND rating > (SELECT rating FROM profiles WHERE id = v_challenge.to_user);

    UPDATE challenges
    SET status          = 'completed',
        proposed_score  = p_score,
        proposed_winner = p_winner_id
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
