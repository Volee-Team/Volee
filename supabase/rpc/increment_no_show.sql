-- increment_no_show  (canonical copy — synced from
-- supabase/migrations/2026_06_19_privileged_rpc_lockdown.sql)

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
