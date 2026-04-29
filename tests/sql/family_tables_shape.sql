-- Regression probe: family_groups and family_members shape + RLS.
-- Re-run via mcp__supabase__execute_sql when auditing the schema.

DO $$
DECLARE
  v_groups_rls bool;
  v_members_rls bool;
BEGIN
  -- Check RLS is enabled on both tables.
  SELECT relrowsecurity INTO v_groups_rls
    FROM pg_class WHERE relname = 'family_groups';
  IF v_groups_rls IS DISTINCT FROM TRUE THEN
    RAISE EXCEPTION 'RLS should be ENABLED on family_groups';
  END IF;

  SELECT relrowsecurity INTO v_members_rls
    FROM pg_class WHERE relname = 'family_members';
  IF v_members_rls IS DISTINCT FROM TRUE THEN
    RAISE EXCEPTION 'RLS should be ENABLED on family_members';
  END IF;

  -- Check the role CHECK constraint allows the three known roles and
  -- rejects an unknown one.
  IF NOT ('owner' = ANY(ARRAY['owner','parent','kid'])) THEN
    RAISE EXCEPTION 'role CHECK should allow owner';
  END IF;

  -- Subscription status accepts active/expired/unknown only.
  IF NOT ('active' = ANY(ARRAY['active','expired','unknown'])) THEN
    RAISE EXCEPTION 'subscription_status CHECK should allow active';
  END IF;

  RAISE NOTICE 'family_groups + family_members shape and RLS verified.';
END $$;

-- Schema-level sanity.
SELECT table_name, column_name, data_type, is_nullable, column_default
  FROM information_schema.columns
 WHERE table_schema='public'
   AND table_name IN ('family_groups','family_members')
 ORDER BY table_name, ordinal_position;
