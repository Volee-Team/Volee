-- report_match_result  (canonical copy — synced from
-- supabase/migrations/2026_06_19_report_match_result_authz_guard.sql)
--
-- Guarded public entry point. Authenticated participants only. Validates
-- that the caller AND the declared winner are players in the challenge,
-- then delegates to report_match_result_impl (see that file for the math).
-- Granted to authenticated; REVOKE'd from anon/PUBLIC.

CREATE OR REPLACE FUNCTION public.report_match_result(
    p_challenge_id uuid,
    p_winner_id    uuid,
    p_score        text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
SET row_security TO 'off'
AS $function$
DECLARE
    v_from uuid;
    v_to   uuid;
    v_uid  uuid := auth.uid();
BEGIN
    -- Must be an authenticated user (blocks anon / no-JWT callers).
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'report_match_result: authentication required';
    END IF;

    SELECT from_user, to_user INTO v_from, v_to
      FROM challenges WHERE id = p_challenge_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Challenge not found: %', p_challenge_id;
    END IF;

    -- Caller must be one of the two players in this challenge.
    IF v_uid <> v_from AND v_uid <> v_to THEN
        RAISE EXCEPTION 'report_match_result: caller % is not a participant of challenge %',
            v_uid, p_challenge_id;
    END IF;

    -- The declared winner must also be a participant (closes the old
    -- silent "neither player -> p2 wins" fall-through).
    IF p_winner_id <> v_from AND p_winner_id <> v_to THEN
        RAISE EXCEPTION 'report_match_result: winner % is not a participant of challenge %',
            p_winner_id, p_challenge_id;
    END IF;

    PERFORM public.report_match_result_impl(p_challenge_id, p_winner_id, p_score);
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.report_match_result(uuid,uuid,text) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.report_match_result(uuid,uuid,text) TO authenticated;
