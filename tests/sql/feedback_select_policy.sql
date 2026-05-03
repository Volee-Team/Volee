-- Regression probe for Tara's 2026-05-03 feedback bug:
-- supabase-swift's INSERT default is Prefer: return=representation, which
-- triggers a RETURNING * read-back. Without a SELECT policy on `feedback`,
-- the read-back fails and the whole call surfaces as an error to the
-- client even though the row was actually written. Fix migration:
-- supabase/migrations/2026_05_03_feedback_select_own_policy.sql

DO $$
DECLARE policy_count int;
BEGIN
  SELECT count(*) INTO policy_count
    FROM pg_policies
   WHERE tablename='feedback' AND cmd='SELECT';
  IF policy_count = 0 THEN
    RAISE EXCEPTION 'feedback table needs a SELECT policy or insert .execute() will spuriously error in the client';
  END IF;

  -- And the INSERT policy still exists.
  SELECT count(*) INTO policy_count
    FROM pg_policies
   WHERE tablename='feedback' AND cmd='INSERT';
  IF policy_count = 0 THEN
    RAISE EXCEPTION 'feedback table missing INSERT policy';
  END IF;

  RAISE NOTICE 'feedback policies present: SELECT + INSERT.';
END $$;

-- End-to-end: schema accepts a probe insert (service role bypasses RLS,
-- so this is purely a schema check).
DO $$
DECLARE u uuid;
BEGIN
  SELECT id INTO u FROM auth.users LIMIT 1;
  IF u IS NULL THEN
    RAISE NOTICE 'no auth users to probe with — skipping insert probe';
    RETURN;
  END IF;
  INSERT INTO public.feedback(user_id, message, app_version, os_version)
  VALUES (u, '__probe__', '1.0', 'iOS 26');
  DELETE FROM public.feedback WHERE message = '__probe__';
  RAISE NOTICE 'feedback insert+delete schema probe OK.';
END $$;
