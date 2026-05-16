-- accept_open_challenge: allow any chosen_time inside the poster's
-- window, even when the implied end spills past the window.
--
-- Tara 2026-05-14: "you can accept the match at 3:50 [in a 10-4
-- window] and if it doesn't work then they can figure it out later."
--
-- BEFORE:
--   - Chosen start: must be in [windowStart - 1min, windowEnd + 1min].
--   - Chosen end:   must NOT exceed windowEnd + 5min, else reject.
-- AFTER:
--   - Chosen start: SAME rule (still must be inside the window).
--   - Chosen end:   NO upper bound. The match's implied end can spill
--                   past the window; the two players sort out the
--                   actual finish time in person. The accepted row
--                   stores scheduled_for = chosen_time and (optionally)
--                   scheduled_for_end = chosen_end as informational
--                   metadata only.
--
-- The chosen_end MUST still be > chosen_start (data integrity).
--
-- Verification probe: tests/sql/accept_open_challenge_anytime.sql.

CREATE OR REPLACE FUNCTION public.accept_open_challenge(
    p_challenge_id    uuid,
    p_user_id         uuid,
    p_chosen_time     timestamptz DEFAULT NULL,
    p_chosen_end_time timestamptz DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_start timestamptz;
    v_end   timestamptz;
BEGIN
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
           to_user           = p_user_id,
           scheduled_for     = COALESCE(p_chosen_time, scheduled_for),
           scheduled_for_end = CASE
               WHEN p_chosen_end_time IS NOT NULL THEN p_chosen_end_time
               WHEN p_chosen_time IS NOT NULL     THEN NULL
               ELSE scheduled_for_end
           END
     WHERE id             = p_challenge_id
       AND challenge_type = 'open'
       AND status         = 'pending'
       AND from_user     != p_user_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Open challenge not found, already accepted, or you are the poster';
    END IF;
END;
$function$;
