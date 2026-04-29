-- Auto-expire pending open challenges whose available window has ended.
-- Called by the client at the top of fetchOpenChallenges() so the list a
-- user sees is always free of dead posts. Status flips to 'cancelled' so
-- nothing in the existing data model has to special-case "expired" — the
-- cancellation card / hide-from-list logic already exists for that status.
--
-- Expiration cutoff: scheduled_for_end if set (range posts), else
-- scheduled_for (single-time posts). Posts with no time set stay live
-- indefinitely — they're "I want to play, ping me" placeholders.

CREATE OR REPLACE FUNCTION public.expire_old_open_challenges()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    expired_count integer;
BEGIN
    UPDATE challenges
       SET status = 'cancelled'
     WHERE challenge_type = 'open'
       AND status = 'pending'
       AND COALESCE(scheduled_for_end, scheduled_for) IS NOT NULL
       AND COALESCE(scheduled_for_end, scheduled_for) < now();
    GET DIAGNOSTICS expired_count = ROW_COUNT;
    RETURN expired_count;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.expire_old_open_challenges() TO authenticated;

COMMENT ON FUNCTION public.expire_old_open_challenges() IS
  'Marks pending open challenges as cancelled once their available window has ended. Returns the row count for diagnostics. Idempotent — running it twice in a row is safe.';
