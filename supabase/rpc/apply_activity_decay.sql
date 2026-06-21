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

-- Lockdown (2026_06_19_privileged_rpc_lockdown.sql): cron/service_role only.
REVOKE EXECUTE ON FUNCTION public.apply_activity_decay() FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.apply_activity_decay() TO service_role;
