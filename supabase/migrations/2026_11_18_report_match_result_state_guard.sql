-- Security audit 2026-11-18 (high): report_match_result-missing-challenge-state-and-replay-guard
--
-- The 2026_06_19 wrapper only checked that caller and winner are
-- participants, so a player could report themselves the winner on ANY
-- challenge (even one the opponent never accepted) and repeat the call to
-- keep moving ratings. The only app caller is the opponent confirming a
-- proposed score (HomeView confirm(): winner = proposed_winner,
-- score = proposed_score), so the wrapper now enforces exactly that:
--   status = 'score_pending', a proposer exists and is NOT the caller,
--   winner and score equal what was proposed, and no match exists yet.
-- The row is locked so two confirms cannot race. Cron auto-accept and the
-- admin path call report_match_result_impl directly and are unchanged.

begin;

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
    v_from   uuid;
    v_to     uuid;
    v_status text;
    v_by     uuid;
    v_pw     uuid;
    v_ps     text;
    v_uid    uuid := auth.uid();
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'report_match_result: authentication required';
    END IF;

    SELECT from_user, to_user, status, proposed_by, proposed_winner, proposed_score
      INTO v_from, v_to, v_status, v_by, v_pw, v_ps
      FROM challenges WHERE id = p_challenge_id
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Challenge not found: %', p_challenge_id;
    END IF;

    IF v_uid <> v_from AND v_uid <> v_to THEN
        RAISE EXCEPTION 'report_match_result: caller % is not a participant of challenge %',
            v_uid, p_challenge_id;
    END IF;

    IF p_winner_id <> v_from AND p_winner_id <> v_to THEN
        RAISE EXCEPTION 'report_match_result: winner % is not a participant of challenge %',
            p_winner_id, p_challenge_id;
    END IF;

    -- Two-key rule: the other player proposed this exact result, the caller confirms it.
    IF v_status IS DISTINCT FROM 'score_pending'
       OR v_by IS NULL OR v_by = v_uid
       OR p_winner_id IS DISTINCT FROM v_pw
       OR (p_score IS NOT NULL AND p_score IS DISTINCT FROM v_ps) THEN
        RAISE EXCEPTION 'report_match_result: the score must be proposed by your opponent and confirmed as proposed'
            USING ERRCODE = 'check_violation';
    END IF;

    IF EXISTS (SELECT 1 FROM matches WHERE challenge_id = p_challenge_id) THEN
        RAISE EXCEPTION 'report_match_result: this match was already recorded'
            USING ERRCODE = 'unique_violation';
    END IF;

    PERFORM public.report_match_result_impl(p_challenge_id, p_winner_id, p_score);
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.report_match_result(uuid,uuid,text) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.report_match_result(uuid,uuid,text) TO authenticated;

commit;
