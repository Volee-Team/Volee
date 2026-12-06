-- 2026-05-15 - Bump the family-plan playing cap from 4 -> 5 members.
--
-- Tara 2026-05-15: pricing scheme extended to 5 playing members
-- ($10.99 / $14.99 / $18.99 / $22.99 monthly). Family-of-5 hits the
-- new $22.99 tier. 2-parent cap unchanged.
--
-- Regression probe at tests/sql/family_members_cap.sql still tests the
-- 5-rejection path - that needs updating separately to assert
-- "6th playing member rejected" instead of "5th".

CREATE OR REPLACE FUNCTION public.family_members_enforce_caps()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_plan          text;
    v_total_after   int;
    v_playing_after int;
    v_parents_after int;
BEGIN
    SELECT plan_tier INTO v_plan
      FROM public.family_groups WHERE id = NEW.family_id;

    -- Solo plans: owner only.
    IF v_plan IN ('individual', 'student') THEN
        SELECT count(*) INTO v_total_after
          FROM public.family_members
         WHERE family_id = NEW.family_id
           AND id IS DISTINCT FROM NEW.id;
        v_total_after := v_total_after + 1;
        IF v_total_after > 1 THEN
            RAISE EXCEPTION 'Plan % allows only one member (the owner). Upgrade to family to add more.', v_plan;
        END IF;
        RETURN NEW;
    END IF;

    -- Family plans: 5 playing members + 2 parents max.
    SELECT
        count(*) FILTER (WHERE id IS DISTINCT FROM NEW.id) + 1,
        count(*) FILTER (WHERE id IS DISTINCT FROM NEW.id AND is_playing)
            + CASE WHEN NEW.is_playing THEN 1 ELSE 0 END,
        count(*) FILTER (WHERE id IS DISTINCT FROM NEW.id AND role IN ('owner','parent'))
            + CASE WHEN NEW.role IN ('owner','parent') THEN 1 ELSE 0 END
      INTO v_total_after, v_playing_after, v_parents_after
      FROM public.family_members
     WHERE family_id = NEW.family_id;

    IF v_playing_after > 5 THEN
        RAISE EXCEPTION 'Family plan allows up to 5 playing members (got %).', v_playing_after;
    END IF;
    IF v_parents_after > 2 THEN
        RAISE EXCEPTION 'Family plan allows up to 2 parents (got %).', v_parents_after;
    END IF;

    RETURN NEW;
END;
$$;
