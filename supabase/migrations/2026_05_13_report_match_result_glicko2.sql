-- report_match_result rewritten to use Glicko-2 (Tara 2026-05-13).
--
-- Replaces the +1/+3 rule with Glickman's Glicko-2 update applied to
-- BOTH players (winner AND loser). The big behavioral change vs. the
-- previous implementation:
--
--   * The LOSER's rating now drops. Previously: loser unchanged
--     ("no rating subtraction"). The one-way-ratchet bug listed in
--     CLAUDE.md → Known Bugs ("Ladder position not updating correctly
--     after a win") was a symptom of that asymmetry.
--   * Per-match continuous updates. Each match is treated as a
--     one-element rating period for each player. Glickman recommends
--     batched periods for cleaner volatility math, but per-match is
--     acceptable for sub-10k-player ladders and matches user-facing
--     expectations ("rank updates right after I report the score").
--   * RD + volatility are tracked. New columns: profiles.rating_deviation,
--     profiles.rating_volatility, profiles.last_ranked_match_at.
--
-- PRESERVED from the previous implementation:
--   * is_ranked guard. Unstructured / Fast4-Casual matches still
--     record into `matches` but do NOT touch ladder rating / RD /
--     volatility / tier / NTRP / last_ranked_match_at.
--   * Ladder position before/after captured for the rank-change UI.
--   * Tier (juniors) / NTRP (adults) bucket recompute boundaries.
--     Adult NTRP buckets are 50 rating points; junior tier is 100.
--   * 700 ceiling, 100 floor on rating.
--   * matches insert + challenge status flip.
--
-- The tier/ntrp CASE blocks MUST mirror NTRP.bucket(forRating:) in
-- Profile+Adult.swift and ProfileRepository.tierFromRating - if you
-- change boundaries on one side, change the other and run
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

    -- Per-player Glicko-2 results
    v_winner_glicko  RECORD;
    v_loser_glicko   RECORD;

    -- Clamped integer ratings to write back
    v_winner_rating_new INT;
    v_loser_rating_new  INT;

    -- Recomputed buckets (mutually exclusive per-player)
    v_winner_tier_new   INT;
    v_winner_ntrp_new   NUMERIC(2,1);
    v_loser_tier_new    INT;
    v_loser_ntrp_new    NUMERIC(2,1);

    -- Ladder positions
    v_p1_pos_before  INT;
    v_p2_pos_before  INT;
    v_p1_pos_after   INT;
    v_p2_pos_after   INT;
BEGIN
    SELECT * INTO v_challenge FROM challenges WHERE id = p_challenge_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Challenge not found: %', p_challenge_id; END IF;

    -- Legacy rows pre-dating the is_ranked column should bump (matches
    -- the previous COALESCE-true default).
    v_is_ranked := COALESCE(v_challenge.is_ranked, true);

    SELECT * INTO v_p1 FROM profiles WHERE id = v_challenge.from_user;
    SELECT * INTO v_p2 FROM profiles WHERE id = v_challenge.to_user;

    -- Pos BEFORE: each player's ladder position using their pre-update
    -- rating + same-ladder filter (city + gender + tier OR ntrp bucket).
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

    -- Apply rating updates only on RANKED matches. Casual / Fast4-Casual
    -- still get a `matches` row so they show up in match history, but
    -- the ladder is untouched.
    IF v_is_ranked THEN

        -- Snapshot both players' pre-update state into the Glicko-2
        -- opponents arrays BEFORE either UPDATE runs. Otherwise the
        -- loser's update would see the winner's already-bumped rating
        -- and the math would be wrong.
        SELECT * INTO v_winner_glicko
          FROM public.glicko2_update_after_period(
            COALESCE(v_winner.rating, 100)::numeric,
            v_winner.rating_deviation,
            v_winner.rating_volatility,
            jsonb_build_array(jsonb_build_object(
                'rating', COALESCE(v_loser.rating, 100),
                'rd',     v_loser.rating_deviation,
                'score',  1     -- winner's POV: win
            ))
          );

        SELECT * INTO v_loser_glicko
          FROM public.glicko2_update_after_period(
            COALESCE(v_loser.rating, 100)::numeric,
            v_loser.rating_deviation,
            v_loser.rating_volatility,
            jsonb_build_array(jsonb_build_object(
                'rating', COALESCE(v_winner.rating, 100),
                'rd',     v_winner.rating_deviation,
                'score',  0     -- loser's POV: loss
            ))
          );

        -- Round + clamp to [100, 700]. Glicko-2 produces continuous
        -- numerics; the rating column is INT. Floor 100 keeps the
        -- junior T1 bucket non-empty even for serial losers; ceiling
        -- 700 caps at the T6 / NTRP 7.0 top so the bucket CASE stays
        -- well-defined.
        v_winner_rating_new := GREATEST(100, LEAST(700, ROUND(v_winner_glicko.new_rating)::int));
        v_loser_rating_new  := GREATEST(100, LEAST(700, ROUND(v_loser_glicko.new_rating)::int));

        -- Recompute the winner's bucket. Adult vs junior path mirrors
        -- the iOS-side bucket math (Profile+Adult.swift NTRP.bucket and
        -- ProfileRepository.tierFromRating).
        IF v_winner.ntrp IS NULL THEN
            v_winner_tier_new := CASE
                WHEN v_winner_rating_new < 200 THEN 1
                WHEN v_winner_rating_new < 300 THEN 2
                WHEN v_winner_rating_new < 400 THEN 3
                WHEN v_winner_rating_new < 500 THEN 4
                WHEN v_winner_rating_new < 600 THEN 5
                ELSE 6 END;
            v_winner_ntrp_new := NULL;
        ELSE
            v_winner_tier_new := NULL;
            v_winner_ntrp_new := CASE
                WHEN v_winner_rating_new < 200 THEN 1.5
                WHEN v_winner_rating_new < 250 THEN 2.0
                WHEN v_winner_rating_new < 300 THEN 2.5
                WHEN v_winner_rating_new < 350 THEN 3.0
                WHEN v_winner_rating_new < 400 THEN 3.5
                WHEN v_winner_rating_new < 450 THEN 4.0
                WHEN v_winner_rating_new < 500 THEN 4.5
                WHEN v_winner_rating_new < 550 THEN 5.0
                WHEN v_winner_rating_new < 600 THEN 5.5
                WHEN v_winner_rating_new < 650 THEN 6.0
                WHEN v_winner_rating_new < 700 THEN 6.5
                ELSE 7.0 END;
        END IF;

        -- Same for the loser.
        IF v_loser.ntrp IS NULL THEN
            v_loser_tier_new := CASE
                WHEN v_loser_rating_new < 200 THEN 1
                WHEN v_loser_rating_new < 300 THEN 2
                WHEN v_loser_rating_new < 400 THEN 3
                WHEN v_loser_rating_new < 500 THEN 4
                WHEN v_loser_rating_new < 600 THEN 5
                ELSE 6 END;
            v_loser_ntrp_new := NULL;
        ELSE
            v_loser_tier_new := NULL;
            v_loser_ntrp_new := CASE
                WHEN v_loser_rating_new < 200 THEN 1.5
                WHEN v_loser_rating_new < 250 THEN 2.0
                WHEN v_loser_rating_new < 300 THEN 2.5
                WHEN v_loser_rating_new < 350 THEN 3.0
                WHEN v_loser_rating_new < 400 THEN 3.5
                WHEN v_loser_rating_new < 450 THEN 4.0
                WHEN v_loser_rating_new < 500 THEN 4.5
                WHEN v_loser_rating_new < 550 THEN 5.0
                WHEN v_loser_rating_new < 600 THEN 5.5
                WHEN v_loser_rating_new < 650 THEN 6.0
                WHEN v_loser_rating_new < 700 THEN 6.5
                ELSE 7.0 END;
        END IF;

        -- Write back BOTH players. RD and volatility are stored as
        -- numerics (no clamp). last_ranked_match_at is the timestamp
        -- used by apply_activity_decay to know when to start drifting
        -- inactive players.
        UPDATE profiles SET
            rating               = v_winner_rating_new,
            rating_deviation     = v_winner_glicko.new_rd,
            rating_volatility    = v_winner_glicko.new_vol,
            tier                 = v_winner_tier_new,
            ntrp                 = v_winner_ntrp_new,
            last_ranked_match_at = NOW()
         WHERE id = v_winner.id;

        UPDATE profiles SET
            rating               = v_loser_rating_new,
            rating_deviation     = v_loser_glicko.new_rd,
            rating_volatility    = v_loser_glicko.new_vol,
            tier                 = v_loser_tier_new,
            ntrp                 = v_loser_ntrp_new,
            last_ranked_match_at = NOW()
         WHERE id = v_loser.id;

        -- Reflect updates in the local v_p1/v_p2 so the pos_after query
        -- finds the right rows when the player has changed buckets.
        v_winner.rating := v_winner_rating_new;
        v_winner.tier   := v_winner_tier_new;
        v_winner.ntrp   := v_winner_ntrp_new;
        v_loser.rating  := v_loser_rating_new;
        v_loser.tier    := v_loser_tier_new;
        v_loser.ntrp    := v_loser_ntrp_new;
        IF p_winner_id = v_p1.id THEN
            v_p1 := v_winner; v_p2 := v_loser;
        ELSE
            v_p1 := v_loser;  v_p2 := v_winner;
        END IF;
    END IF;

    -- Pos AFTER: re-rank against the just-updated rows.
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
