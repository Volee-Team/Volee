-- Yellow-ball ladders split by USTA age group (Tara 2026-05-14).
--
-- Before: T5 + T6 players were on a single per-city/gender ladder. A
-- 10-year-old T5 played the same ladder as a 17-year-old T5.
--
-- After: T5 + T6 ladders are bucketed by age group too. Each
-- (city, gender, tier, age_group) is its own ladder.
--
-- Age group is DERIVED FROM date_of_birth on every read - not stored.
-- The pre-existing `profiles.age_group` column is now deprecated /
-- denormalized; no migration of its values is needed. All bucket
-- comparisons go through `yellow_age_group(date_of_birth)`.
--
-- Bucket rule (current-age, NOT USTA-EOY convention):
--   age <  12 -> '12U'
--   age 12-13 -> '14U'
--   age 14-15 -> '16U'
--   age 16-17 -> '18U'
--   age >= 18 -> NULL  (adults are bucketed by NTRP, not age)
--   DOB NULL  -> NULL  (will bucket with adults; surfaced as "Unknown")
--
-- Cross-age challenges still allowed for FRIENDS (the existing junior
-- friends-gate rule, see CLAUDE.md → Safety Rules → Challenge
-- eligibility). The split only affects ladder POSITION + discovery
-- visibility - a 14U friend can still challenge a 16U friend.

-- -----------------------------------------------------------------------
-- Helper: derive the yellow age group from a date of birth.
-- STABLE (not IMMUTABLE) because the result depends on CURRENT_DATE.
-- -----------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.yellow_age_group(p_dob date)
RETURNS text
LANGUAGE sql STABLE
SET search_path TO 'public'
AS $function$
  SELECT CASE
    WHEN p_dob IS NULL                                            THEN NULL
    WHEN AGE(CURRENT_DATE, p_dob) < INTERVAL '12 years'           THEN '12U'
    WHEN AGE(CURRENT_DATE, p_dob) < INTERVAL '14 years'           THEN '14U'
    WHEN AGE(CURRENT_DATE, p_dob) < INTERVAL '16 years'           THEN '16U'
    WHEN AGE(CURRENT_DATE, p_dob) < INTERVAL '18 years'           THEN '18U'
    ELSE NULL  -- 18+ adult, no yellow age group
  END;
$function$;

COMMENT ON FUNCTION public.yellow_age_group(date) IS
  'Maps DOB to USTA-style age group for yellow-ball (T5/T6) ladder bucketing. Returns 12U/14U/16U/18U for juniors, NULL for adults or unknown DOB. Tara 2026-05-14.';

-- -----------------------------------------------------------------------
-- report_match_result rewrite: same Glicko-2 math, same is_ranked guard,
-- same matches-row insert, BUT the ladder-bucket queries (pos_before
-- and pos_after) now include a yellow_age_group dimension for T5/T6.
--
-- The bucket clause for non-yellow tiers is unchanged: city + gender +
-- (ntrp OR tier). For yellow tiers it also adds:
--   yellow_age_group(date_of_birth)
--     IS NOT DISTINCT FROM
--   yellow_age_group(v_p1.date_of_birth)
-- NULL-safe equality so two players with unknown DOB bucket together
-- under "Unknown" rather than excluding each other.
-- -----------------------------------------------------------------------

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
    v_winner_glicko  RECORD;
    v_loser_glicko   RECORD;
    v_winner_rating_new INT;
    v_loser_rating_new  INT;
    v_winner_tier_new   INT;
    v_winner_ntrp_new   NUMERIC(2,1);
    v_loser_tier_new    INT;
    v_loser_ntrp_new    NUMERIC(2,1);
    v_p1_pos_before  INT;
    v_p2_pos_before  INT;
    v_p1_pos_after   INT;
    v_p2_pos_after   INT;
BEGIN
    SELECT * INTO v_challenge FROM challenges WHERE id = p_challenge_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Challenge not found: %', p_challenge_id; END IF;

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
           -- Yellow-ball age-group bucket. Non-yellow tiers don't bucket
           -- by age; yellow tiers MUST match the player's derived age
           -- group on both sides of the comparison.
           AND (
                COALESCE(v_p1.tier, 1) NOT IN (5, 6)
             OR public.yellow_age_group(date_of_birth)
                  IS NOT DISTINCT FROM
                public.yellow_age_group(v_p1.date_of_birth)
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
           AND (
                COALESCE(v_p2.tier, 1) NOT IN (5, 6)
             OR public.yellow_age_group(date_of_birth)
                  IS NOT DISTINCT FROM
                public.yellow_age_group(v_p2.date_of_birth)
           )
    ) t WHERE id = v_p2.id;

    IF p_winner_id = v_p1.id THEN
        v_winner := v_p1; v_loser := v_p2;
    ELSE
        v_winner := v_p2; v_loser := v_p1;
    END IF;

    IF v_is_ranked THEN
        SELECT * INTO v_winner_glicko
          FROM public.glicko2_update_after_period(
            COALESCE(v_winner.rating, 100)::numeric,
            v_winner.rating_deviation,
            v_winner.rating_volatility,
            jsonb_build_array(jsonb_build_object(
                'rating', COALESCE(v_loser.rating, 100),
                'rd',     v_loser.rating_deviation,
                'score',  1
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
                'score',  0
            ))
          );

        v_winner_rating_new := GREATEST(100, LEAST(700, ROUND(v_winner_glicko.new_rating)::int));
        v_loser_rating_new  := GREATEST(100, LEAST(700, ROUND(v_loser_glicko.new_rating)::int));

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

    SELECT pos INTO v_p1_pos_after FROM (
        SELECT id, ROW_NUMBER() OVER (ORDER BY COALESCE(rating,100) DESC, id ASC) AS pos
          FROM profiles
         WHERE LOWER(COALESCE(city,'')) = LOWER(COALESCE(v_p1.city,''))
           AND COALESCE(gender,'')      = COALESCE(v_p1.gender,'')
           AND (
                (v_p1.ntrp IS NOT NULL AND ntrp = v_p1.ntrp)
             OR (v_p1.ntrp IS NULL AND ntrp IS NULL AND COALESCE(tier,1) = COALESCE(v_p1.tier,1))
           )
           AND (
                COALESCE(v_p1.tier, 1) NOT IN (5, 6)
             OR public.yellow_age_group(date_of_birth)
                  IS NOT DISTINCT FROM
                public.yellow_age_group(v_p1.date_of_birth)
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
           AND (
                COALESCE(v_p2.tier, 1) NOT IN (5, 6)
             OR public.yellow_age_group(date_of_birth)
                  IS NOT DISTINCT FROM
                public.yellow_age_group(v_p2.date_of_birth)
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
