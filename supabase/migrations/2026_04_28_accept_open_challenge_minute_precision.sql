-- The picker only shows minute precision (no seconds, no sub-seconds), and
-- iOS Date round-trips through JSON encoding can drift by sub-second
-- amounts. Strict `<` / `>` against the stored timestamps was rejecting
-- the literal start of the window when a tester picked it.
--
-- date_trunc('minute', ...) doesn't help because trunc rounds DOWN — a
-- chosen time of 16:59:59.999 trunc's to 16:59 and is still less than the
-- 17:00 start. So instead, allow ±1 minute of slack on each end. The
-- picker can't even express "30 seconds before start", so this is exactly
-- the tolerance the UX needs.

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
           AND (p_chosen_time < v_start - INTERVAL '1 minute'
                OR p_chosen_time > v_end + INTERVAL '1 minute') THEN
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
