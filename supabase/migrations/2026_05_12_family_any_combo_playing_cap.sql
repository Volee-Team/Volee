-- 2026-05-12 - Family composition v2: managing parents.
--
-- New invariants for the 'family' / 'family_plus_one' plans:
--   * Up to 4 PLAYING members (is_playing = true)
--   * Up to 2 parents total (role IN 'owner','parent') - playing or managing
--   * Managing parents (is_playing = false) are free seats and never
--     appear in ladder, discovery, or social surfaces
--   * Solo plans still cap at 1 member (the owner)
--
-- Tara confirmed 2026-05-12: any combo of playing/managing inside the
-- 4-playing + 2-parent envelope. A family of 2 managing parents + 4
-- playing kids is legal; so is 2 playing parents + 2 playing kids; so
-- is 1 playing parent + 3 playing kids.
--
-- profiles.is_managing_parent already exists (DDL survived an earlier
-- revert). We add family_members.is_playing and rewrite the cap trigger.
--
-- Regression probe: tests/sql/family_members_cap.sql.

ALTER TABLE public.family_members
    ADD COLUMN IF NOT EXISTS is_playing BOOLEAN NOT NULL DEFAULT true;

COMMENT ON COLUMN public.family_members.is_playing IS
  'When false the member is a "managing parent" - counts toward the 2-parent cap but not the 4-playing cap. Excluded from ladder, discovery, and social surfaces. Default true so kids + owner stay playing without explicit flag.';

UPDATE public.family_members fm
   SET is_playing = false
  FROM public.profiles p
 WHERE fm.user_id = p.id
   AND COALESCE(p.is_managing_parent, false) = true
   AND fm.is_playing = true;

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

    -- Family plans: count the state AFTER this row commits. We exclude
    -- NEW.id's OLD row from the existing-count (so UPDATEs of is_playing
    -- or role don't double-count) and add NEW's contribution.
    SELECT
        count(*) FILTER (WHERE id IS DISTINCT FROM NEW.id) + 1,
        count(*) FILTER (WHERE id IS DISTINCT FROM NEW.id AND is_playing)
            + CASE WHEN NEW.is_playing THEN 1 ELSE 0 END,
        count(*) FILTER (WHERE id IS DISTINCT FROM NEW.id AND role IN ('owner','parent'))
            + CASE WHEN NEW.role IN ('owner','parent') THEN 1 ELSE 0 END
      INTO v_total_after, v_playing_after, v_parents_after
      FROM public.family_members
     WHERE family_id = NEW.family_id;

    IF v_playing_after > 4 THEN
        RAISE EXCEPTION 'Family plan allows up to 4 playing members (got %).', v_playing_after;
    END IF;
    IF v_parents_after > 2 THEN
        RAISE EXCEPTION 'Family plan allows up to 2 parents (got %).', v_parents_after;
    END IF;

    RETURN NEW;
END;
$$;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_trigger
         WHERE tgname = 'family_members_enforce_caps'
           AND tgrelid = 'public.family_members'::regclass
    ) THEN
        CREATE TRIGGER family_members_enforce_caps
            BEFORE INSERT OR UPDATE ON public.family_members
            FOR EACH ROW EXECUTE FUNCTION public.family_members_enforce_caps();
    END IF;
END $$;
