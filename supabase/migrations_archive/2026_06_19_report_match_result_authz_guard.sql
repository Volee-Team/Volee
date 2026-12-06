-- 2026_06_19_report_match_result_authz_guard.sql
--
-- SECURITY FIX (Critical #2). Before this migration:
--   * report_match_result(uuid,uuid,text) was SECURITY DEFINER with NO
--     authorization check and EXECUTE granted to anon + authenticated +
--     PUBLIC. ANY caller (even unauthenticated, via the embedded
--     publishable key) could complete ANY challenge and force a Glicko-2
--     rating change on ANY two users — tank a rival, inflate yourself,
--     fabricate match history.
--   * It also had a silent-winner bug: if p_winner_id was neither
--     participant, the body fell through to "ELSE → p2 is the winner".
--
-- After:
--   * The work moves UNCHANGED into report_match_result_impl(), which is
--     REVOKE'd from PUBLIC/anon/authenticated. Only the function owner
--     (postgres) and service_role can call it. The cron auto-accept path
--     (auto_accept_stale_scores, a SECURITY DEFINER owned by postgres)
--     calls the _impl directly — it runs as the owner, so REVOKE doesn't
--     block it, and it never needs a participant context (auth.uid() is
--     NULL under cron, which is exactly why the guard can't live in the
--     worker).
--   * report_match_result() becomes a thin guarded wrapper granted to
--     authenticated only. It requires:
--       (a) auth.uid() IS NOT NULL                  (no anon)
--       (b) auth.uid() IN (from_user, to_user)      (caller is a player)
--       (c) p_winner_id IN (from_user, to_user)     (winner is a player)
--     then PERFORMs the worker. Every legitimate app caller is already a
--     participant (confirm-score in HomeView/ChallengesView, past-match
--     logging), so the gate is invisible to honest use.
--
-- Worker body is copied VERBATIM from the live definition pulled
-- 2026-06-19 (pg_get_functiondef) — same Glicko-2 math, same yellow
-- age-group bucketing, same matches insert. No behavioral change to the
-- computation; only the call surface is locked down.

-- ── 1. internal worker (privileged; cron + service_role only) ─────────────
CREATE OR REPLACE FUNCTION public.report_match_result_impl(
    p_challenge_id uuid,
    p_winner_id    uuid,
    p_score        text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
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

REVOKE EXECUTE ON FUNCTION public.report_match_result_impl(uuid,uuid,text) FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.report_match_result_impl(uuid,uuid,text) TO service_role;

-- ── 2. guarded public wrapper (authenticated participants only) ───────────
CREATE OR REPLACE FUNCTION public.report_match_result(
    p_challenge_id uuid,
    p_winner_id    uuid,
    p_score        text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
SET row_security TO 'off'
AS $function$
DECLARE
    v_from uuid;
    v_to   uuid;
    v_uid  uuid := auth.uid();
BEGIN
    -- Must be an authenticated user (blocks anon / no-JWT callers).
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'report_match_result: authentication required';
    END IF;

    SELECT from_user, to_user INTO v_from, v_to
      FROM challenges WHERE id = p_challenge_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Challenge not found: %', p_challenge_id;
    END IF;

    -- Caller must be one of the two players in this challenge.
    IF v_uid <> v_from AND v_uid <> v_to THEN
        RAISE EXCEPTION 'report_match_result: caller % is not a participant of challenge %',
            v_uid, p_challenge_id;
    END IF;

    -- The declared winner must also be a participant (closes the old
    -- silent "neither player -> p2 wins" fall-through).
    IF p_winner_id <> v_from AND p_winner_id <> v_to THEN
        RAISE EXCEPTION 'report_match_result: winner % is not a participant of challenge %',
            p_winner_id, p_challenge_id;
    END IF;

    PERFORM public.report_match_result_impl(p_challenge_id, p_winner_id, p_score);
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.report_match_result(uuid,uuid,text) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.report_match_result(uuid,uuid,text) TO authenticated;

-- ── 3. point the cron auto-accept at the worker (bypasses the user gate) ──
-- Identical to 2026_05_21_score_auto_accept_24h.sql except the PERFORM now
-- targets report_match_result_impl (cron has no auth.uid(), so it must not
-- hit the participant guard).
CREATE OR REPLACE FUNCTION public.auto_accept_stale_scores()
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public'
SET row_security TO 'off'
AS $function$
DECLARE
    r RECORD;
    n INT := 0;
BEGIN
    FOR r IN
        SELECT id, proposed_winner, proposed_score
          FROM challenges
         WHERE status = 'score_pending'
           AND score_proposed_at IS NOT NULL
           AND score_proposed_at < NOW() - INTERVAL '24 hours'
           AND proposed_winner IS NOT NULL
    LOOP
        BEGIN
            PERFORM public.report_match_result_impl(r.id, r.proposed_winner, r.proposed_score);
            n := n + 1;
        EXCEPTION WHEN OTHERS THEN
            RAISE WARNING 'auto_accept_stale_scores failed for challenge %: %', r.id, SQLERRM;
        END;
    END LOOP;
    RETURN n;
END;
$function$;
