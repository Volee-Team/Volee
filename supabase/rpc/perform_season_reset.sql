-- perform_season_reset  (canonical copy — synced from
-- supabase/migrations/2026_06_19_privileged_rpc_lockdown.sql)

CREATE OR REPLACE FUNCTION public.perform_season_reset()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE v_season int;
BEGIN
    v_season := GREATEST(1,
        FLOOR(EXTRACT(EPOCH FROM (NOW() - '2026-03-01'::timestamptz))
              / (4 * 30.44 * 86400))::int + 1
    );

    -- Nothing to reset before the first boundary (Season 2). This also
    -- closes the "wipe everyone today" hole: during Season 1, v_season-1
    -- is 0, which is never in season_history, so the unguarded body would
    -- archive season 0 and soft-reset every player on any call.
    IF v_season <= 1 THEN
        RETURN;
    END IF;

    -- Idempotent boundary: archive+reset for (v_season-1) runs at most
    -- once. Repeated calls (or two clients racing at the boundary) become
    -- no-ops instead of compounding the 0.4/0.6 soft reset. Mid-season
    -- calls are also no-ops because that boundary is already archived.
    IF EXISTS (SELECT 1 FROM season_history WHERE season = v_season - 1) THEN
        RETURN;
    END IF;

    INSERT INTO season_history (season, player_id, final_rating, final_tier)
    SELECT v_season - 1, id, rating, COALESCE(tier, 1)
    FROM profiles WHERE rating IS NOT NULL;

    -- Soft reset: 60% toward 300 so top players still start ahead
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

-- Kept callable by authenticated (the SeasonManager client trigger fires
-- "from the first user who opens the app after the season ends"). The
-- idempotency + Season-1 guards make that path safe; revoking it would
-- silently disable season resets. anon/PUBLIC removed.
REVOKE EXECUTE ON FUNCTION public.perform_season_reset() FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.perform_season_reset() TO authenticated, service_role;
