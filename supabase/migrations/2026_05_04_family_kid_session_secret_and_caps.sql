-- Family Plan Phase 1b: kid auth + composition caps + plan tier.
--
-- 1. session_secret on family_members
--    Kid accounts have synthetic emails + auto-generated passwords the user
--    never sees. The password lives in family_members.session_secret so the
--    family-picker on the parent's device can read it (RLS-locked to family
--    owner) and call supabase.auth.signIn transparently when the parent taps
--    a kid tile.
--    See CLAUDE.md → Family Plan & Subscriptions → "Auth model — the password
--    situation" for the full design + Phase 1c hardening note (replace with
--    edge-function-issued one-time JWTs once we have time).
--
-- 2. plan_tier on family_groups
--    'individual' | 'family' | 'family_plus_one' | 'student'. Drives the
--    composition CHECK below + the StoreKit product ID lookup.
--
-- 3. Composition CHECKs
--    Max 2 parents (including owner). Max 3 kids ($15 add-on path). 5 people
--    total. Enforced by a trigger because CHECK can't reference aggregates.

ALTER TABLE public.family_members
  ADD COLUMN IF NOT EXISTS session_secret text;

COMMENT ON COLUMN public.family_members.session_secret IS
  'Kid auth password (auto-generated). NULL for parents. Read by the family picker via RLS (family owner only) to sign in as the kid transparently. See CLAUDE.md.';

ALTER TABLE public.family_groups
  ADD COLUMN IF NOT EXISTS plan_tier text NOT NULL DEFAULT 'family'
    CHECK (plan_tier IN ('individual','family','family_plus_one','student'));

COMMENT ON COLUMN public.family_groups.plan_tier IS
  'Drives composition CHECK + StoreKit product lookup. ''individual''/''student'' = solo plans (technically a family of 1, owner only).';

CREATE OR REPLACE FUNCTION public.family_members_enforce_caps()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_plan       text;
  v_total      int;
  v_parents    int;
  v_kids       int;
  v_max_total  int;
  v_max_kids   int;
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
    v_max_kids  := 3;
  ELSE
    v_max_total := 4;
    v_max_kids  := 2;
  END IF;

  SELECT count(*),
         count(*) FILTER (WHERE role IN ('owner','parent')),
         count(*) FILTER (WHERE role = 'kid')
    INTO v_total, v_parents, v_kids
    FROM family_members
   WHERE family_id = NEW.family_id;

  IF NEW.role IN ('owner','parent') THEN v_parents := v_parents + 1; END IF;
  IF NEW.role = 'kid' THEN v_kids := v_kids + 1; END IF;
  v_total := v_total + 1;

  IF v_parents > 2 THEN
    RAISE EXCEPTION 'Family is capped at 2 parents (including owner).';
  END IF;
  IF v_kids > v_max_kids THEN
    RAISE EXCEPTION 'Plan % is capped at % kids. Upgrade to family_plus_one for an extra kid slot.', v_plan, v_max_kids;
  END IF;
  IF v_total > v_max_total THEN
    RAISE EXCEPTION 'Plan % is capped at % members total.', v_plan, v_max_total;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS family_members_caps_trigger ON public.family_members;
CREATE TRIGGER family_members_caps_trigger
  BEFORE INSERT ON public.family_members
  FOR EACH ROW
  EXECUTE FUNCTION public.family_members_enforce_caps();
