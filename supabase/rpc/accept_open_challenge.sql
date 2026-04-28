-- accept_open_challenge(p_challenge_id, p_user_id)
-- SECURITY DEFINER needed: accepting user is not yet to_user so RLS would block a plain UPDATE.
-- Sets to_user and moves status to 'accepted'.

CREATE OR REPLACE FUNCTION public.accept_open_challenge(
    p_challenge_id uuid,
    p_user_id      uuid
)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER AS $function$
BEGIN
    UPDATE challenges
    SET status  = 'accepted',
        to_user = p_user_id
    WHERE id             = p_challenge_id
      AND challenge_type = 'open'
      AND status         = 'pending'
      AND from_user     != p_user_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Open challenge not found, already accepted, or you are the poster';
    END IF;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.accept_open_challenge(uuid, uuid) TO authenticated;
