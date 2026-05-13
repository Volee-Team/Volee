-- Regression probe for the family_members cap trigger.
--
-- Asserts:
--   A. 5th playing member is rejected with "up to 4 playing"
--   B. 3rd parent (playing or managing) is rejected with "up to 2 parents"
--   C. 2 managing parents + 4 playing kids = 6 rows is ACCEPTED
--      (proves there's no total-rows cap, just the playing + parents caps)
--
-- Each block creates a synthetic family with throwaway test user IDs,
-- exercises one boundary, then cleans up the family. CASCADE removes
-- family_members automatically.
--
-- Update the UUIDs below if those throwaway profiles get deleted.

DO $$
DECLARE
    v_family_id UUID := gen_random_uuid();
    v_owner UUID := 'a4f90f2e-3013-4f08-a7a4-cf509ed2df20';
    v_p2    UUID := '80e267fd-69eb-4f12-bac9-509101665c3e';
    v_k1    UUID := '6f7bba71-04a8-4eae-8f5c-2e261a08d0b0';
    v_k2    UUID := '015601b5-1aa1-4f39-a561-af0ea847d379';
    v_k3    UUID := '4b71865d-13b5-4437-bcbe-d838aa34a128';
    v_err   TEXT;
BEGIN
    INSERT INTO family_groups (id, owner_id, plan_tier, subscription_status)
    VALUES (v_family_id, v_owner, 'family', 'active');

    INSERT INTO family_members (family_id, user_id, role, is_playing) VALUES (v_family_id, v_owner, 'owner',  true);
    INSERT INTO family_members (family_id, user_id, role, is_playing) VALUES (v_family_id, v_p2,    'parent', true);
    INSERT INTO family_members (family_id, user_id, role, is_playing) VALUES (v_family_id, v_k1,    'kid',    true);
    INSERT INTO family_members (family_id, user_id, role, is_playing) VALUES (v_family_id, v_k2,    'kid',    true);

    BEGIN
        INSERT INTO family_members (family_id, user_id, role, is_playing)
        VALUES (v_family_id, v_k3, 'kid', true);
        RAISE EXCEPTION 'FAIL: 5th playing kid was accepted';
    EXCEPTION WHEN raise_exception THEN
        v_err := SQLERRM;
        IF v_err NOT LIKE '%up to 4 playing%' THEN
            RAISE EXCEPTION 'FAIL: wrong error for 5-playing cap: %', v_err;
        END IF;
    END;

    BEGIN
        INSERT INTO family_members (family_id, user_id, role, is_playing)
        VALUES (v_family_id, v_k3, 'parent', false);
        RAISE EXCEPTION 'FAIL: 3rd parent was accepted';
    EXCEPTION WHEN raise_exception THEN
        v_err := SQLERRM;
        IF v_err NOT LIKE '%up to 2 parents%' THEN
            RAISE EXCEPTION 'FAIL: wrong error for 3-parents cap: %', v_err;
        END IF;
    END;

    DELETE FROM family_groups WHERE id = v_family_id;
    RAISE NOTICE 'PASS A+B: 5th playing and 3rd parent both rejected';
END $$;

DO $$
DECLARE
    v_family_id UUID := gen_random_uuid();
    v_owner UUID := 'a4f90f2e-3013-4f08-a7a4-cf509ed2df20';
    v_p2    UUID := '80e267fd-69eb-4f12-bac9-509101665c3e';
    v_k1    UUID := '6f7bba71-04a8-4eae-8f5c-2e261a08d0b0';
    v_k2    UUID := '015601b5-1aa1-4f39-a561-af0ea847d379';
    v_k3    UUID := '4b71865d-13b5-4437-bcbe-d838aa34a128';
    v_k4    UUID := '0e1ccfa8-64e7-462a-a06e-29ce3086f056';
    v_count INT;
BEGIN
    INSERT INTO family_groups (id, owner_id, plan_tier, subscription_status)
    VALUES (v_family_id, v_owner, 'family', 'active');

    INSERT INTO family_members (family_id, user_id, role, is_playing) VALUES (v_family_id, v_owner, 'owner',  false);
    INSERT INTO family_members (family_id, user_id, role, is_playing) VALUES (v_family_id, v_p2,    'parent', false);
    INSERT INTO family_members (family_id, user_id, role, is_playing) VALUES (v_family_id, v_k1,    'kid',    true);
    INSERT INTO family_members (family_id, user_id, role, is_playing) VALUES (v_family_id, v_k2,    'kid',    true);
    INSERT INTO family_members (family_id, user_id, role, is_playing) VALUES (v_family_id, v_k3,    'kid',    true);
    INSERT INTO family_members (family_id, user_id, role, is_playing) VALUES (v_family_id, v_k4,    'kid',    true);

    SELECT count(*) INTO v_count FROM family_members WHERE family_id = v_family_id;
    IF v_count <> 6 THEN
        RAISE EXCEPTION 'FAIL: expected 6 family_members, got %', v_count;
    END IF;

    DELETE FROM family_groups WHERE id = v_family_id;
    RAISE NOTICE 'PASS C: 2 managing parents + 4 playing kids accepted (6 rows total)';
END $$;
