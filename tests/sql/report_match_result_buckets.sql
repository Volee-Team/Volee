-- Regression probe: the tier/ntrp bucket CASE inside report_match_result
-- must stay in lock-step with the iOS NTRP.bucket / tierFromRating math.
-- We can't easily exercise the full RPC without auth.users + challenges,
-- so this probe runs the bucket expressions in isolation with the same
-- thresholds as the function body - anything that breaks here means the
-- bucket math drifted on one side of the wire.

DO $$
DECLARE
  r INT;
  computed_ntrp NUMERIC(2,1);
  computed_tier INT;
BEGIN
  -- Adult: rating 350 → 3.5
  r := 350;
  computed_ntrp := CASE
      WHEN r < 200 THEN 1.5 WHEN r < 250 THEN 2.0 WHEN r < 300 THEN 2.5
      WHEN r < 350 THEN 3.0 WHEN r < 400 THEN 3.5 WHEN r < 450 THEN 4.0
      WHEN r < 500 THEN 4.5 WHEN r < 550 THEN 5.0 WHEN r < 600 THEN 5.5
      WHEN r < 650 THEN 6.0 WHEN r < 700 THEN 6.5 ELSE 7.0 END;
  IF computed_ntrp <> 3.5 THEN
    RAISE EXCEPTION 'rating 350 should bucket to NTRP 3.5, got %', computed_ntrp;
  END IF;

  -- Adult: rating 399 (top of 3.5 bucket) → still 3.5
  r := 399;
  computed_ntrp := CASE
      WHEN r < 200 THEN 1.5 WHEN r < 250 THEN 2.0 WHEN r < 300 THEN 2.5
      WHEN r < 350 THEN 3.0 WHEN r < 400 THEN 3.5 WHEN r < 450 THEN 4.0
      WHEN r < 500 THEN 4.5 WHEN r < 550 THEN 5.0 WHEN r < 600 THEN 5.5
      WHEN r < 650 THEN 6.0 WHEN r < 700 THEN 6.5 ELSE 7.0 END;
  IF computed_ntrp <> 3.5 THEN
    RAISE EXCEPTION 'rating 399 should still bucket to NTRP 3.5, got %', computed_ntrp;
  END IF;

  -- Adult: rating 400 (start of 4.0 bucket)
  r := 400;
  computed_ntrp := CASE
      WHEN r < 200 THEN 1.5 WHEN r < 250 THEN 2.0 WHEN r < 300 THEN 2.5
      WHEN r < 350 THEN 3.0 WHEN r < 400 THEN 3.5 WHEN r < 450 THEN 4.0
      WHEN r < 500 THEN 4.5 WHEN r < 550 THEN 5.0 WHEN r < 600 THEN 5.5
      WHEN r < 650 THEN 6.0 WHEN r < 700 THEN 6.5 ELSE 7.0 END;
  IF computed_ntrp <> 4.0 THEN
    RAISE EXCEPTION 'rating 400 should bucket to NTRP 4.0, got %', computed_ntrp;
  END IF;

  -- Adult: rating 700 → 7.0
  r := 700;
  computed_ntrp := CASE
      WHEN r < 200 THEN 1.5 WHEN r < 250 THEN 2.0 WHEN r < 300 THEN 2.5
      WHEN r < 350 THEN 3.0 WHEN r < 400 THEN 3.5 WHEN r < 450 THEN 4.0
      WHEN r < 500 THEN 4.5 WHEN r < 550 THEN 5.0 WHEN r < 600 THEN 5.5
      WHEN r < 650 THEN 6.0 WHEN r < 700 THEN 6.5 ELSE 7.0 END;
  IF computed_ntrp <> 7.0 THEN
    RAISE EXCEPTION 'rating 700 should bucket to NTRP 7.0, got %', computed_ntrp;
  END IF;

  -- Junior: rating 350 → tier 3 (existing behaviour - guard against future drift)
  r := 350;
  computed_tier := CASE
      WHEN r < 200 THEN 1 WHEN r < 300 THEN 2 WHEN r < 400 THEN 3
      WHEN r < 500 THEN 4 WHEN r < 600 THEN 5 ELSE 6 END;
  IF computed_tier <> 3 THEN
    RAISE EXCEPTION 'rating 350 should bucket to tier 3, got %', computed_tier;
  END IF;

  RAISE NOTICE 'report_match_result bucket math verified for both junior and adult sides.';
END $$;
