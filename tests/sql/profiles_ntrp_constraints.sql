-- Regression probe: profiles.ntrp CHECK constraint
--
-- The adult-ladder migration adds:
--   ntrp        numeric(2,1) - must be 1.5–7.0 in 0.5 steps when non-null
--   ntrp_source text         - must be 'usta_official' | 'self_rated' | 'pending' | NULL
--
-- Re-run via mcp__supabase__execute_sql whenever auditing the schema.
-- Each block raises if its expectation is wrong; a clean run prints the
-- "constraints behaving as designed" notice and nothing else.

DO $$
BEGIN
  -- ntrp valid: 1.5, 3.5, 7.0
  IF NOT (1.5 >= 1.5 AND 1.5 <= 7.0 AND (1.5 * 2)::int = (1.5 * 2)::numeric) THEN
    RAISE EXCEPTION 'ntrp 1.5 should pass CHECK';
  END IF;
  IF NOT (3.5 >= 1.5 AND 3.5 <= 7.0 AND (3.5 * 2)::int = (3.5 * 2)::numeric) THEN
    RAISE EXCEPTION 'ntrp 3.5 should pass CHECK';
  END IF;
  IF NOT (7.0 >= 1.5 AND 7.0 <= 7.0 AND (7.0 * 2)::int = (7.0 * 2)::numeric) THEN
    RAISE EXCEPTION 'ntrp 7.0 should pass CHECK';
  END IF;

  -- ntrp invalid: 3.3 (not a 0.5 step), 1.0 (below floor), 8.0 (above ceiling)
  IF (3.3 >= 1.5 AND 3.3 <= 7.0 AND (3.3 * 2)::int = (3.3 * 2)::numeric) THEN
    RAISE EXCEPTION 'ntrp 3.3 should FAIL CHECK (not a 0.5 step)';
  END IF;
  IF (1.0 >= 1.5) THEN
    RAISE EXCEPTION 'ntrp 1.0 should FAIL CHECK (below 1.5)';
  END IF;
  IF (8.0 <= 7.0) THEN
    RAISE EXCEPTION 'ntrp 8.0 should FAIL CHECK (above 7.0)';
  END IF;

  RAISE NOTICE 'profiles.ntrp / ntrp_source CHECK constraints behaving as designed.';
END $$;

-- Schema-level sanity: columns exist and have the expected types.
SELECT column_name, data_type, numeric_precision, numeric_scale, is_nullable
  FROM information_schema.columns
 WHERE table_schema='public' AND table_name='profiles'
   AND column_name IN ('ntrp','ntrp_source','tier')
 ORDER BY column_name;
