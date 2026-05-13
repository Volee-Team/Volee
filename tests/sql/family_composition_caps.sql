-- Regression probe for the family composition caps. Verifies the trigger
-- function is in place and the constraints are sane. The actual cap logic
-- is exercised end-to-end by the Swift smoke tests; this probe is a
-- structural sanity check.

DO $$
DECLARE
  v_trigger_count int;
  v_function_count int;
BEGIN
  SELECT count(*) INTO v_trigger_count
    FROM pg_trigger
   WHERE tgrelid = 'public.family_members'::regclass
     AND tgname = 'family_members_caps_trigger'
     AND NOT tgisinternal;
  IF v_trigger_count = 0 THEN
    RAISE EXCEPTION 'family_members_caps_trigger missing - composition caps not enforced!';
  END IF;

  SELECT count(*) INTO v_function_count
    FROM pg_proc
   WHERE proname = 'family_members_enforce_caps';
  IF v_function_count = 0 THEN
    RAISE EXCEPTION 'family_members_enforce_caps function missing';
  END IF;

  RAISE NOTICE 'family composition trigger + function in place.';
END $$;

-- Schema sanity
SELECT column_name, data_type, is_nullable
  FROM information_schema.columns
 WHERE table_schema='public'
   AND table_name IN ('family_members','family_groups')
   AND column_name IN ('session_secret','plan_tier')
 ORDER BY table_name, column_name;
