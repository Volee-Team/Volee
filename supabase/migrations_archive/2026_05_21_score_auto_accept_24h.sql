-- BLOCKER-2 fix (Tara 2026-05-21 launch):
-- The UI in ReportMatchView promises "Auto-accepts in 24h if they don't respond."
-- This adds the backend that makes the promise true.
--
-- Pieces:
--   1. challenges.score_proposed_at timestamptz - set by propose_score path
--   2. Backfill existing score_pending rows with NOW() so they don't auto-accept
--      on the first cron tick after deploy
--   3. Partial index on (score_proposed_at) WHERE status='score_pending' - keeps
--      cron lookups O(stale_rows) instead of full-table
--   4. auto_accept_stale_scores() - iterates and calls report_match_result for
--      any row past the 24h window. Exception-safe per row so one bad
--      challenge can't block the others.
--   5. pg_cron at */10 - frequency is intentionally generous; users see the
--      flip within minutes after the 24h mark.

ALTER TABLE public.challenges
  ADD COLUMN IF NOT EXISTS score_proposed_at timestamptz;

UPDATE public.challenges
   SET score_proposed_at = NOW()
 WHERE status = 'score_pending'
   AND score_proposed_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_challenges_score_pending_proposed_at
  ON public.challenges (score_proposed_at)
  WHERE status = 'score_pending';

CREATE OR REPLACE FUNCTION public.auto_accept_stale_scores()
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public'
SET row_security TO 'off'
AS $function$
DECLARE
    r RECORD;
    n INT := 0;
BEGIN
    FOR r IN
        SELECT id, proposed_winner, proposed_score
          FROM challenges
         WHERE status = 'score_pending'
           AND score_proposed_at IS NOT NULL
           AND score_proposed_at < NOW() - INTERVAL '24 hours'
           AND proposed_winner IS NOT NULL
    LOOP
        BEGIN
            PERFORM public.report_match_result(r.id, r.proposed_winner, r.proposed_score);
            n := n + 1;
        EXCEPTION WHEN OTHERS THEN
            RAISE WARNING 'auto_accept_stale_scores failed for challenge %: %', r.id, SQLERRM;
        END;
    END LOOP;
    RETURN n;
END;
$function$;

COMMENT ON FUNCTION public.auto_accept_stale_scores() IS
  'Cron-triggered: any challenge in score_pending older than 24h gets confirmed via report_match_result. Returns count of auto-accepted matches. Tara 2026-05-21.';

CREATE EXTENSION IF NOT EXISTS pg_cron;

DO $$
BEGIN
  PERFORM cron.unschedule('auto_accept_stale_scores');
EXCEPTION WHEN OTHERS THEN
  NULL;
END $$;

SELECT cron.schedule(
    'auto_accept_stale_scores',
    '*/10 * * * *',
    $cron$SELECT public.auto_accept_stale_scores();$cron$
);
