-- Tara 2026-05-05: family is now "any combo of up to 4 accounts" — no
-- parent-count requirement. Plus an `is_managing_parent` flag on profiles
-- for accounts that exist purely to administer the family (no tennis
-- account, never on a ladder).
--
-- Composition rule before: 1-2 parents + 0-2 kids = up to 4. Now: any
-- combo as long as total ≤ 4 (or 5 with the +$15 add-on tier).
--
-- Migration:
--   1. Add profiles.is_managing_parent boolean, default false.
--   2. Replace family_members_enforce_caps to drop the parent / kid
--      sub-caps; keep the overall total cap.

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS is_managing_parent boolean NOT NULL DEFAULT false;

COMMENT ON COLUMN public.profiles.is_managing_parent IS
  'True for accounts that exist purely to manage a family (no tennis account, never on a ladder, can''t send/accept challenges). Set during family signup when the parent ticks "I''m just managing the family, not playing tennis myself."';

CREATE OR REPLACE FUNCTION public.family_members_enforce_caps()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_plan       text;
  v_total      int;
  v_max_total  int;
BEGIN
  SELECT plan_tier INTO v_plan
    FROM family_groups WHERE id = NEW.family_id;

  IF v_plan IN ('individual', 'student') THEN
    SELECT count(*) INTO v_total
      FROM family_members WHERE family_id = NEW.family_id;
    IF v_total >= 1 THEN
      RAISE EXCEPTION 'Plan % allows only one member (the owner). Upgrade to family to add more.', v_plan;
    END IF;
    RETURN NEW;
  END IF;

  IF v_plan = 'family_plus_one' THEN
    v_max_total := 5;
  ELSE
    v_max_total := 4;
  END IF;

  SELECT count(*) INTO v_total
    FROM family_members
   WHERE family_id = NEW.family_id;
  v_total := v_total + 1;

  IF v_total > v_max_total THEN
    RAISE EXCEPTION 'Plan % is capped at % accounts total.', v_plan, v_max_total;
  END IF;

  RETURN NEW;
END;
$$;
