-- perform_season_reset()
-- Archives current ratings into season_history, then soft-resets all ratings 60% toward 300.
-- Season 1 started 2026-03-01, new season every 4 months.
-- Called client-side when the app detects a new season. Move to a cron Edge Function for production.

CREATE OR REPLACE FUNCTION public.perform_season_reset()
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER AS $function$
DECLARE v_season int;
BEGIN
    v_season := GREATEST(1,
        FLOOR(EXTRACT(EPOCH FROM (NOW() - '2026-03-01'::timestamptz))
              / (4 * 30.44 * 86400))::int + 1
    );

    INSERT INTO season_history (season, player_id, final_rating, final_tier)
    SELECT v_season - 1, id, rating, COALESCE(tier, 1)
    FROM profiles WHERE rating IS NOT NULL;

    -- Soft reset: 60% toward 300 so top players still start ahead of beginners
    UPDATE profiles
    SET rating = GREATEST(100, ROUND(rating * 0.4 + 300 * 0.6)::int),
        tier   = CASE
            WHEN GREATEST(100, ROUND(rating * 0.4 + 300 * 0.6)::int) < 200 THEN 1
            WHEN GREATEST(100, ROUND(rating * 0.4 + 300 * 0.6)::int) < 300 THEN 2
            WHEN GREATEST(100, ROUND(rating * 0.4 + 300 * 0.6)::int) < 400 THEN 3
            WHEN GREATEST(100, ROUND(rating * 0.4 + 300 * 0.6)::int) < 500 THEN 4
            WHEN GREATEST(100, ROUND(rating * 0.4 + 300 * 0.6)::int) < 600 THEN 5
            ELSE 6 END;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.perform_season_reset() FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.perform_season_reset() TO authenticated;
