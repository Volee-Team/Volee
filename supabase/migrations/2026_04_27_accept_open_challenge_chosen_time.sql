-- Accept-open-challenge now lets the accepter pick a specific time within
-- the poster's available window. When p_chosen_time is supplied, we lock
-- the challenge to that exact moment (and clear scheduled_for_end so the
-- match looks like a normal scheduled match from here on). When NULL, we
-- preserve the legacy behavior of accepting "as-is".

CREATE OR REPLACE FUNCTION public.accept_open_challenge(
    p_challenge_id uuid,
    p_user_id      uuid,
    p_chosen_time  timestamptz DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_start timestamptz;
    v_end   timestamptz;
BEGIN
    -- Validate the chosen time falls inside the poster's window.
    IF p_chosen_time IS NOT NULL THEN
        SELECT scheduled_for, scheduled_for_end
          INTO v_start, v_end
          FROM challenges
         WHERE id = p_challenge_id;

        IF v_end IS NOT NULL
           AND (p_chosen_time < v_start OR p_chosen_time > v_end) THEN
            RAISE EXCEPTION
              'Chosen time is outside the poster''s available window';
        END IF;
    END IF;

    UPDATE challenges
       SET status            = 'accepted',
           to_user           = p_user_id,
           -- Lock in the chosen moment when supplied; otherwise leave
           -- whatever scheduled_for the poster had.
           scheduled_for     = COALESCE(p_chosen_time, scheduled_for),
           -- A specific time replaces the range — clear the range marker
           -- so downstream display logic ("Available 10–2") flips back
           -- to the regular "Scheduled at 11:30" form.
           scheduled_for_end = CASE
               WHEN p_chosen_time IS NOT NULL THEN NULL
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

GRANT EXECUTE ON FUNCTION public.accept_open_challenge(uuid, uuid, timestamptz) TO authenticated;

-- Drop the legacy 2-arg overload so PostgREST doesn't return PGRST203
-- (could not pick best candidate) when the Swift client calls the new form.
DROP FUNCTION IF EXISTS public.accept_open_challenge(uuid, uuid);
