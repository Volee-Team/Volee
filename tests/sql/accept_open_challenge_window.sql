-- Regression probe for the "Chosen time is outside the poster's available
-- window" bug Tara hit on Apr 28. The picker shows minute precision and
-- iOS Date encoding can drift sub-second, so picking the literal start of
-- a 1pm-3pm window was being rejected.
--
-- Run via:
--   mcp__supabase__execute_sql with this whole block
-- Expected: every "_ok" column true, both "_rejects" columns false.
-- Targets the most recent open range challenge in the live DB.

WITH challenge AS (
  SELECT id, scheduled_for AS s, scheduled_for_end AS e
    FROM public.challenges
   WHERE challenge_type='open' AND status='pending' AND scheduled_for_end IS NOT NULL
   ORDER BY created_at DESC LIMIT 1
)
SELECT
  -- These all SHOULD pass (return true) under the ±1-minute slack rule:
  NOT ((s                                  < s - INTERVAL '1 minute') OR (s                                  > e + INTERVAL '1 minute')) AS exact_start_ok,
  NOT ((s - INTERVAL '100 microseconds'    < s - INTERVAL '1 minute') OR (s - INTERVAL '100 microseconds'    > e + INTERVAL '1 minute')) AS minus_100us_ok,
  NOT ((s + INTERVAL '30 seconds'          < s - INTERVAL '1 minute') OR (s + INTERVAL '30 seconds'          > e + INTERVAL '1 minute')) AS plus_30s_ok,
  NOT ((e                                  < s - INTERVAL '1 minute') OR (e                                  > e + INTERVAL '1 minute')) AS exact_end_ok,
  NOT ((e + INTERVAL '45 seconds'          < s - INTERVAL '1 minute') OR (e + INTERVAL '45 seconds'          > e + INTERVAL '1 minute')) AS end_plus_45s_ok,
  -- These SHOULD reject (return false):
  NOT ((s - INTERVAL '5 minutes'           < s - INTERVAL '1 minute') OR (s - INTERVAL '5 minutes'           > e + INTERVAL '1 minute')) AS five_min_before_rejects,
  NOT ((e + INTERVAL '5 minutes'           < s - INTERVAL '1 minute') OR (e + INTERVAL '5 minutes'           > e + INTERVAL '1 minute')) AS five_min_after_rejects
FROM challenge;
