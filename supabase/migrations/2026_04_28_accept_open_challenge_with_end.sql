-- Accepter now picks a START time inside the poster's window; the client
-- computes the END from the match format's typical duration (Fast4 = 45m,
-- Pro Set = 60m, Best of 3 = 90m). The server stores both so the match
-- card shows the exact narrowed window ("3:00 PM – 3:45 PM") instead of
-- the original wider one.
--
-- p_chosen_end_time semantics:
--   • NULL  → behave like before (clear scheduled_for_end → single point)
--   • set   → write into scheduled_for_end (narrowed match window)
--
-- We also relax the bounds check by ±1 minute on each side because iOS
-- DatePickers + JSON serialization round-trip with sub-second drift, and
-- a match can run a few minutes past the poster's stated end without
-- being a problem (the original "outside window" bug Tara hit).

CREATE OR REPLACE FUNCTION public.accept_open_challenge(
    p_challenge_id  uuid,
    p_user_id       uuid,
    p_chosen_time   timestamptz DEFAULT NULL,
    p_chosen_end_time timestamptz DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_start timestamptz;
    v_end   timestamptz;
BEGIN
    -- Validate the chosen start falls inside the poster's window
    -- (with ±1 minute slack for sub-second drift).
    IF p_chosen_time IS NOT NULL THEN
        SELECT scheduled_for, scheduled_for_end
          INTO v_start, v_end
          FROM challenges
         WHERE id = p_challenge_id;

        IF v_end IS NOT NULL
           AND (p_chosen_time < v_start - INTERVAL '1 minute'
                OR p_chosen_time > v_end + INTERVAL '1 minute') THEN
            RAISE EXCEPTION
              'Chosen time is outside the poster''s available window';
        END IF;
    END IF;

    -- Validate the chosen end is sane (after start, within poster window
    -- with +5 min slack so a 4 PM end on a 2-4 PM window's 3:30 PM Fast4
    -- doesn't get rejected for ending at 4:15 PM).
    IF p_chosen_end_time IS NOT NULL AND p_chosen_time IS NOT NULL THEN
        IF p_chosen_end_time <= p_chosen_time THEN
            RAISE EXCEPTION 'Chosen end time must be after the chosen start time';
        END IF;
        IF v_end IS NOT NULL
           AND p_chosen_end_time > v_end + INTERVAL '5 minutes' THEN
            RAISE EXCEPTION
              'Match would end past the poster''s availability window';
        END IF;
    END IF;

    UPDATE challenges
       SET status            = 'accepted',
           to_user           = p_user_id,
           scheduled_for     = COALESCE(p_chosen_time, scheduled_for),
           -- When the accepter supplies an end, narrow the match window
           -- to that. When start is supplied without end, clear the range
           -- (legacy single-point behavior). When start itself is NULL,
           -- preserve whatever was already on the row.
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
        RAISE EXCEPTION
          'Open challenge not found, already accepted, or you are the poster';
    END IF;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.accept_open_challenge(uuid, uuid, timestamptz, timestamptz) TO authenticated;

-- Drop the prior 3-arg overload so PostgREST has exactly one candidate
-- (Swift now always sends 4 params; older 3-arg signature is dead weight).
DROP FUNCTION IF EXISTS public.accept_open_challenge(uuid, uuid, timestamptz);
