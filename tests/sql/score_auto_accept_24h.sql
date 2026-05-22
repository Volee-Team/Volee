-- Regression probe for the 24h auto-accept backend (Tara 2026-05-21).
--
-- Bug story:
--   ReportMatchView told users "Auto-accepts in 24h if they don't respond."
--   No backend existed. Code review caught it as BLOCKER-2 pre-launch.
--   Fix landed in 2026_05_21_score_auto_accept_24h.sql: new column +
--   auto_accept_stale_scores() function + pg_cron every 10 min.
--
-- This probe is read-only - it checks the SHAPE of the fix, not behavior.
-- For end-to-end behavior testing see the inline test scratch in the same
-- migration commit message.

WITH
column_present AS (
  SELECT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public'
       AND table_name   = 'challenges'
       AND column_name  = 'score_proposed_at'
  ) AS ok
),
function_present AS (
  SELECT EXISTS (
    SELECT 1 FROM pg_proc p
     JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.proname = 'auto_accept_stale_scores'
  ) AS ok
),
index_present AS (
  SELECT EXISTS (
    SELECT 1 FROM pg_indexes
     WHERE schemaname = 'public'
       AND indexname  = 'idx_challenges_score_pending_proposed_at'
  ) AS ok
),
cron_scheduled AS (
  SELECT EXISTS (
    SELECT 1 FROM cron.job
     WHERE jobname  = 'auto_accept_stale_scores'
       AND active   = true
       AND schedule = '*/10 * * * *'
  ) AS ok
),
no_orphans AS (
  -- Any existing score_pending row MUST have score_proposed_at set, otherwise
  -- it can never auto-accept. Migration backfilled with NOW() - if anything
  -- inserted after migration with NULL, that's a regression in propose_score.
  SELECT NOT EXISTS (
    SELECT 1 FROM public.challenges
     WHERE status = 'score_pending'
       AND score_proposed_at IS NULL
  ) AS ok
)
SELECT
  (SELECT ok FROM column_present)   AS expected_column_ok,
  (SELECT ok FROM function_present) AS expected_function_ok,
  (SELECT ok FROM index_present)    AS expected_index_ok,
  (SELECT ok FROM cron_scheduled)   AS expected_cron_ok,
  (SELECT ok FROM no_orphans)       AS expected_no_orphans_ok;
