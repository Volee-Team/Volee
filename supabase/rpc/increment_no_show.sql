-- increment_no_show(p_challenge_id)
-- Called by the reporting player to flag a no-show.
-- Increments no_show_count on the *opponent's* profile (not the caller's).

CREATE OR REPLACE FUNCTION public.increment_no_show(p_challenge_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER AS $function$
DECLARE
  opp_id uuid;
BEGIN
  SELECT CASE WHEN from_user = auth.uid() THEN to_user ELSE from_user END
    INTO opp_id
    FROM challenges
   WHERE id = p_challenge_id;

  UPDATE profiles
     SET no_show_count = COALESCE(no_show_count, 0) + 1
   WHERE id = opp_id;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.increment_no_show(uuid) TO authenticated;
