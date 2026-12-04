-- accept_open_challenge  (canonical copy — synced from
-- supabase/migrations/2026_06_19_privileged_rpc_lockdown.sql)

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
