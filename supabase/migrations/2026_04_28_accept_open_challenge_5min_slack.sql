-- Bumped from ±1 minute to ±5 minutes. Picker only emits minute precision
-- and we now belt-and-suspenders clamp on the iOS side too, so 5 min is
-- never going to false-accept a real bug - it just makes sure clock skew
-- between the user's phone and the server (NTP drift, timezone-edge
-- reads) can never reject a legitimate accept.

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
    IF p_chosen_time IS NOT NULL THEN
        SELECT scheduled_for, scheduled_for_end
          INTO v_start, v_end
          FROM challenges
         WHERE id = p_challenge_id;

        IF v_end IS NOT NULL
           AND (p_chosen_time < v_start - INTERVAL '5 minutes'
                OR p_chosen_time > v_end + INTERVAL '5 minutes') THEN
            RAISE EXCEPTION
              'Chosen time is outside the poster''s available window';
        END IF;
    END IF;

    UPDATE challenges
       SET status            = 'accepted',
           to_user           = p_user_id,
           scheduled_for     = COALESCE(p_chosen_time, scheduled_for),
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
