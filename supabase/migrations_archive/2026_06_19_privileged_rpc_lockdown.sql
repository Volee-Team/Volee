-- 2026_06_19_privileged_rpc_lockdown.sql
--
-- SECURITY BATCH (High + Medium). Five SECURITY DEFINER functions were
-- granted to anon + authenticated + PUBLIC with no caller authorization:
--
--   perform_season_reset()      HIGH  — any user could wipe EVERY player's
--                                       rating. Live danger TODAY: in
--                                       Season 1, v_season-1 = 0 (never in
--                                       season_history), so a single call
--                                       archived "season 0" and soft-reset
--                                       everyone. Also non-idempotent:
--                                       two boundary callers reset twice
--                                       (compounding 0.4/0.6).
--   apply_activity_decay()      HIGH  — any user could trigger the weekly
--                                       ladder decay early. Cron-only fn.
--   accept_open_challenge(...)  MED   — trusted client-supplied p_user_id;
--                                       a caller could accept an open
--                                       challenge AS another user.
--   increment_no_show(uuid)     MED   — no participant check; any user
--                                       (even anon) could inflate the
--                                       poster's no_show_count. Not
--                                       idempotent (spammable).
--   get_email_for_username(...) MED   — username->email oracle. MUST stay
--                                       anon-callable (username login runs
--                                       pre-auth), so this only pins
--                                       search_path; the real fix is a
--                                       server-side login edge function
--                                       (deferred). Grants unchanged.
--
-- Fix shape: lock execute to the roles that actually call each fn, add the
-- missing authorization/idempotency guards, and pin search_path on the
-- three that lacked it. No computational behavior changes for honest use.

-- ── increment_no_show: idempotency ledger column ──────────────────────────
ALTER TABLE public.challenges
  ADD COLUMN IF NOT EXISTS no_show_counted boolean NOT NULL DEFAULT false;
-- Historical no-shows already incremented; mark them counted so the new
-- guard can't double-count them.
UPDATE public.challenges SET no_show_counted = true
 WHERE status = 'no_show' AND no_show_counted = false;

-- ── 1. perform_season_reset: self-guarding + idempotent ───────────────────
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

-- ── 2. apply_activity_decay: cron/service_role only (body unchanged) ───────
REVOKE EXECUTE ON FUNCTION public.apply_activity_decay() FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.apply_activity_decay() TO service_role;

-- ── 3. accept_open_challenge: bind acceptor to auth.uid() ─────────────────
CREATE OR REPLACE FUNCTION public.accept_open_challenge(
    p_challenge_id uuid,
    p_user_id uuid,
    p_chosen_time timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_chosen_end_time timestamp with time zone DEFAULT NULL::timestamp with time zone
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_start timestamptz;
    v_end   timestamptz;
    v_uid   uuid := auth.uid();
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'accept_open_challenge: authentication required';
    END IF;
    -- The client passes its own id as p_user_id. Never let a caller
    -- accept an open challenge on someone else's behalf: the acceptor is
    -- always auth.uid().
    IF p_user_id IS NOT NULL AND p_user_id <> v_uid THEN
        RAISE EXCEPTION 'accept_open_challenge: cannot accept on behalf of another user';
    END IF;

    IF p_chosen_time IS NOT NULL THEN
        SELECT scheduled_for, scheduled_for_end INTO v_start, v_end
          FROM challenges WHERE id = p_challenge_id;
        IF v_end IS NOT NULL
           AND (p_chosen_time < v_start - INTERVAL '1 minute'
                OR p_chosen_time > v_end + INTERVAL '1 minute') THEN
            RAISE EXCEPTION 'Chosen time is outside the poster''s available window';
        END IF;
    END IF;

    -- Data-integrity check only: end must come after start. The OLD
    -- "would end past availability window" rejection is intentionally
    -- gone - per Tara 2026-05-14, accepting near the end of the window
    -- is allowed even if the implied match length spills past the
    -- poster's stated end. The two players coordinate the actual finish
    -- time in person.
    IF p_chosen_end_time IS NOT NULL AND p_chosen_time IS NOT NULL THEN
        IF p_chosen_end_time <= p_chosen_time THEN
            RAISE EXCEPTION 'Chosen end time must be after the chosen start time';
        END IF;
    END IF;

    UPDATE challenges
       SET status            = 'accepted',
           to_user           = v_uid,
           scheduled_for     = COALESCE(p_chosen_time, scheduled_for),
           scheduled_for_end = CASE
               WHEN p_chosen_end_time IS NOT NULL THEN p_chosen_end_time
               WHEN p_chosen_time IS NOT NULL     THEN NULL
               ELSE scheduled_for_end
           END
     WHERE id             = p_challenge_id
       AND challenge_type = 'open'
       AND status         = 'pending'
       AND from_user     != v_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Open challenge not found, already accepted, or you are the poster';
    END IF;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.accept_open_challenge(uuid,uuid,timestamptz,timestamptz) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.accept_open_challenge(uuid,uuid,timestamptz,timestamptz) TO authenticated, service_role;

-- ── 4. increment_no_show: participant guard + idempotency ─────────────────
CREATE OR REPLACE FUNCTION public.increment_no_show(p_challenge_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_uid     uuid := auth.uid();
  v_from    uuid;
  v_to      uuid;
  v_counted boolean;
  opp_id    uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'increment_no_show: authentication required';
  END IF;

  SELECT from_user, to_user, COALESCE(no_show_counted, false)
    INTO v_from, v_to, v_counted
    FROM challenges
   WHERE id = p_challenge_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'increment_no_show: challenge not found';
  END IF;

  -- Only a participant may report a no-show, and only ever against the
  -- OTHER participant. (Old code let anyone — including anon — bump the
  -- poster's count.)
  IF v_uid <> v_from AND v_uid <> v_to THEN
    RAISE EXCEPTION 'increment_no_show: caller is not a participant';
  END IF;

  opp_id := CASE WHEN v_from = v_uid THEN v_to ELSE v_from END;

  -- Idempotent: a challenge's no-show counts at most once, no matter how
  -- many times this is called.
  IF NOT v_counted AND opp_id IS NOT NULL THEN
    UPDATE profiles
       SET no_show_count = COALESCE(no_show_count, 0) + 1
     WHERE id = opp_id;
    UPDATE challenges
       SET no_show_counted = true
     WHERE id = p_challenge_id;
  END IF;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.increment_no_show(uuid) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.increment_no_show(uuid) TO authenticated, service_role;

-- ── 5. get_email_for_username: pin search_path (stays anon-callable) ───────
-- Username login resolves email pre-auth, so anon MUST keep execute. The
-- residual username->email enumeration is only fully closed by moving the
-- lookup+signIn into a server-side edge function (deferred). search_path
-- stays 'public' so the citext '=' operator resolves.
CREATE OR REPLACE FUNCTION public.get_email_for_username(p_username citext)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT u.email
  FROM public.profiles p
  JOIN auth.users u ON u.id = p.id
  WHERE p.username = p_username
  LIMIT 1;
$function$;
