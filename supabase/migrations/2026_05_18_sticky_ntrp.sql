-- Sticky NTRP for adults (Tara 2026-05-18).
--
-- BUG: Both report_match_result and apply_activity_decay were
-- recomputing adult NTRP from the Glicko-2 rating. A 3.5 player who
-- won a few matches and crossed rating 400 silently flipped to 4.0;
-- inactive adults drifted DOWN over weeks of decay. NTRP is supposed
-- to reflect a real-world USTA bucket the user sets - it should NEVER
-- change as a side effect of in-app match play.
--
-- FIX: Both functions now preserve the existing adult NTRP value
-- unchanged. Junior tier continues to derive from internal rating
-- (Volee tier system - that's intentional). Adults change their own
-- NTRP via Settings (deferred to the next season).
--
-- DATA: existing drift is not reverted here - we don't have the
-- original USTA buckets to restore to. Going forward NTRP is sticky;
-- users who notice their NTRP is wrong can fix it via Settings.

-- ----------------------------------------------------------------------
-- 1) profiles.pending_ntrp: stages the user's chosen next-season NTRP.
--    Promoted to profiles.ntrp at the season boundary by a separate
--    job (TBD - manual SQL for v1 launch).
-- ----------------------------------------------------------------------

ALTER TABLE public.profiles
ADD COLUMN IF NOT EXISTS pending_ntrp NUMERIC(2,1)
CHECK (pending_ntrp IS NULL OR pending_ntrp BETWEEN 1.5 AND 7.0);

COMMENT ON COLUMN public.profiles.pending_ntrp IS
    'User-chosen NTRP that takes effect at the next season boundary. '
    'NULL = no pending change. Set via Settings → USTA NTRP. Tara 2026-05-18.';

-- ----------------------------------------------------------------------
-- 2) report_match_result: keep adult NTRP sticky (preserve v_*.ntrp on
--    the writeback). See supabase/rpc/report_match_result.sql for the
--    full body.
-- ----------------------------------------------------------------------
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

        -- Bucket recomputation (Tara 2026-05-18 fix):
        --
        -- Juniors: tier follows internal rating (Volee tier system).
        -- Adults: NTRP is STICKY. It reflects the user's real USTA
        --   rating - we never derive it from match results. Previous
        --   logic recomputed NTRP from the new Glicko-2 rating, which
        --   caused a 3.5 player who climbed past 400 to silently flip
        --   to 4.0 even though their USTA bucket hadn't changed.
        --   Adults change their own NTRP via Settings (deferred to
        --   the next season).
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
            v_winner_ntrp_new := v_winner.ntrp;  -- preserve USTA bucket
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
            v_loser_ntrp_new := v_loser.ntrp;  -- preserve USTA bucket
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

-- ----------------------------------------------------------------------
-- 3) apply_activity_decay: ditto. Adults whose internal rating decays
--    keep their USTA NTRP bucket. See supabase/rpc/apply_activity_decay.sql
-- ----------------------------------------------------------------------
-- Activity decay for inactive ladder accounts.
--
-- Tara 2026-05-13: ghosts at the top of the ladder are the single most
-- visible degradation under the old +1/+3 rule (no decay, no loser
-- penalty). This function paired with the weekly pg_cron schedule
-- replaces the "phantom #1 who hasn't played in 3 months" with a
-- gradually demoting account.
--
-- Algorithm (per Tara approval, with one tweak):
--   * 4-week grace window. last_ranked_match_at within 4 weeks OR
--     created_at within 4 weeks (for accounts that have never played a
--     ranked match yet) is excluded.
--   * Each weekly cron run applies ONE week of decay to every eligible
--     profile:
--       new_rating = floor + (rating - floor) * 0.97
--     where floor is the absolute 100 (NOT tier midpoint - the
--     toward-midpoint shape lets below-midpoint players coast UP
--     just by being inactive, which is perverse).
--   * RD widens per Glicko-2 natural between-period growth:
--       new_RD = sqrt(RD^2 + vol^2 * scale^2)
--     where scale = 173.7178 (Glicko-2 internal). Capped at 350 so
--     truly abandoned accounts don't blow up.
--   * Tier / NTRP bucket recomputed from the new rating (same CASE
--     blocks as report_match_result).
--
-- Excluded entirely:
--   * is_managing_parent = true (no tennis identity to decay)
--   * rating already at the 100 floor (nothing left to lose)
--
-- Designed to be called once a week via pg_cron. Manual runs apply ONE
-- additional week of decay each time, which is the documented behavior -
-- if you run it twice in an hour you get two weeks of decay.
--
-- Returns the number of profiles updated, so the cron schedule can log
-- "decayed N rows" each Sunday.

CREATE OR REPLACE FUNCTION public.apply_activity_decay()
RETURNS int
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_scale     CONSTANT numeric := 173.7178;
    v_count     int := 0;
    v_p         record;
    v_new_rating int;
    v_new_rd    numeric;
    v_new_tier  int;
    v_new_ntrp  numeric(2,1);
BEGIN
    FOR v_p IN
        SELECT id, rating, rating_deviation, rating_volatility, tier, ntrp
          FROM profiles
         WHERE is_managing_parent IS NOT TRUE
           AND rating > 100
           AND COALESCE(last_ranked_match_at, created_at, NOW()) < NOW() - INTERVAL '4 weeks'
    LOOP
        -- 3%/week drift toward the absolute 100 floor.
        v_new_rating := GREATEST(100, ROUND(100 + (v_p.rating - 100) * 0.97)::int);

        -- Glicko-2 between-period RD widening, capped at 350.
        v_new_rd := LEAST(350, sqrt(
              v_p.rating_deviation  * v_p.rating_deviation
            + v_p.rating_volatility * v_p.rating_volatility * v_scale * v_scale
        ));

        -- Re-bucket (Tara 2026-05-18):
        -- Juniors: tier follows the decayed rating.
        -- Adults:  NTRP stays sticky - decay drifts the internal rating
        --   but the user's USTA bucket doesn't change. Previously
        --   recomputed NTRP from rating, which silently demoted adults
        --   over weeks of inactivity. Adults change their own NTRP via
        --   Settings, applied at the next season boundary.
        IF v_p.ntrp IS NULL THEN
            v_new_tier := CASE
                WHEN v_new_rating < 200 THEN 1
                WHEN v_new_rating < 300 THEN 2
                WHEN v_new_rating < 400 THEN 3
                WHEN v_new_rating < 500 THEN 4
                WHEN v_new_rating < 600 THEN 5
                ELSE 6 END;
            v_new_ntrp := NULL;
        ELSE
            v_new_tier := NULL;
            v_new_ntrp := v_p.ntrp;  -- preserve USTA bucket
        END IF;

        UPDATE profiles SET
            rating            = v_new_rating,
            rating_deviation  = v_new_rd,
            tier              = v_new_tier,
            ntrp              = v_new_ntrp
         WHERE id = v_p.id;

        v_count := v_count + 1;
    END LOOP;

    RETURN v_count;
END;
$function$;
