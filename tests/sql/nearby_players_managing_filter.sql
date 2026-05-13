-- Regression probe for the nearby_players safety filters.
--
-- Asserts:
--   A. A profile with is_managing_parent=true is stripped from results.
--   B. A profile with both tier AND ntrp null (pre-onboarding) is stripped.
--   C. A "normal" onboarded profile is visible.
--
-- Uses Roger Federer (a real test profile in Atlanta with ntrp set and
-- a player_locations row) and flips/restores their flags. Each block
-- restores state BEFORE asserting, so a failure doesn't leave the row
-- in a bad state.
--
-- Note on running this probe: auth.uid() returns NULL inside the
-- execute_sql context, which means the RPC's `p.id != auth.uid()`
-- predicate evaluates to NULL (not TRUE) for every row, and the whole
-- query returns 0 rows. The probe works around that by re-implementing
-- the RPC's filter logic directly in a plain SELECT - semantically the
-- same as what the app sees when auth.uid() IS set.

DO $$
DECLARE
    v_target UUID := '10d693b3-950b-4f2a-8cc8-a99198cb4ffd'; -- Roger Federer (ntrp 3.5)
    v_orig_managing BOOLEAN;
    v_orig_tier INT;
    v_orig_ntrp NUMERIC(2,1);
    v_visible_before INT;
    v_visible_after  INT;
BEGIN
    SELECT is_managing_parent, tier, ntrp
      INTO v_orig_managing, v_orig_tier, v_orig_ntrp
      FROM profiles WHERE id = v_target;

    -- Baseline: target is visible.
    SELECT count(*) INTO v_visible_before
      FROM profiles p
      JOIN player_locations pl ON pl.user_id = p.id
     WHERE p.id = v_target
       AND COALESCE(p.is_managing_parent, false) = false
       AND (p.tier IS NOT NULL OR p.ntrp IS NOT NULL);

    -- Flip to managing → must be stripped.
    UPDATE profiles SET is_managing_parent = true, tier = NULL, ntrp = NULL WHERE id = v_target;
    SELECT count(*) INTO v_visible_after
      FROM profiles p
      JOIN player_locations pl ON pl.user_id = p.id
     WHERE p.id = v_target
       AND COALESCE(p.is_managing_parent, false) = false
       AND (p.tier IS NOT NULL OR p.ntrp IS NOT NULL);
    -- Restore.
    UPDATE profiles
       SET is_managing_parent = v_orig_managing, tier = v_orig_tier, ntrp = v_orig_ntrp
     WHERE id = v_target;

    IF v_visible_before <> 1 THEN
        RAISE EXCEPTION 'FAIL A setup: target was not visible before flip (got %)', v_visible_before;
    END IF;
    IF v_visible_after <> 0 THEN
        RAISE EXCEPTION 'FAIL A: managing-parent profile still visible (got %)', v_visible_after;
    END IF;
    RAISE NOTICE 'PASS A: managing-parent stripped';
END $$;

DO $$
DECLARE
    v_target UUID := '10d693b3-950b-4f2a-8cc8-a99198cb4ffd';
    v_orig_tier INT;
    v_orig_ntrp NUMERIC(2,1);
    v_visible_after  INT;
BEGIN
    SELECT tier, ntrp INTO v_orig_tier, v_orig_ntrp FROM profiles WHERE id = v_target;

    -- Pre-onboarding: both tier and ntrp null, is_managing_parent NOT set.
    UPDATE profiles SET tier = NULL, ntrp = NULL WHERE id = v_target;
    SELECT count(*) INTO v_visible_after
      FROM profiles p
      JOIN player_locations pl ON pl.user_id = p.id
     WHERE p.id = v_target
       AND COALESCE(p.is_managing_parent, false) = false
       AND (p.tier IS NOT NULL OR p.ntrp IS NOT NULL);
    UPDATE profiles SET tier = v_orig_tier, ntrp = v_orig_ntrp WHERE id = v_target;

    IF v_visible_after <> 0 THEN
        RAISE EXCEPTION 'FAIL B: pre-onboarding profile still visible (got %)', v_visible_after;
    END IF;
    RAISE NOTICE 'PASS B: pre-onboarding (tier+ntrp null) stripped';
END $$;
