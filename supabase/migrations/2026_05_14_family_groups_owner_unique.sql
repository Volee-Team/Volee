-- Family signup duplicate-family bug (Tara 2026-05-14).
--
-- Symptom: a user signed up for the family plan, started kid setup,
-- got stuck (pre-flow-order fix), exited, then signed up again. The
-- second signup created a SECOND family_groups row for the same
-- owner. When they later added a kid, KidSetupCarousel's
-- `myFamily(userId)` lookup returned an arbitrary family (no ORDER
-- BY) - which turned out to be the FIRST family. The kid landed in
-- the original family instead of the new one. User saw "multiple
-- kids, 1 in a completely different family."
--
-- Root cause: the schema permits multiple family_groups rows per
-- owner_id. The flow semantically requires exactly one.
--
-- This migration:
--   1. Deletes the orphan duplicate from the affected tester
--      (Noel Dsouza's empty second family - the one with no kids).
--      ON DELETE CASCADE on family_members.family_id handles the
--      stray owner-member row automatically.
--   2. Adds a UNIQUE constraint on family_groups.owner_id so the
--      situation can never recur. Future duplicate INSERTs throw
--      23505 (unique_violation), which the Swift `createFamily`
--      helper catches + recovers from by returning the existing row.

BEGIN;

-- 1. Drop the duplicate empty family. Owner: Noel Dsouza.
--    Verified pre-deletion: this row has only the owner member; the
--    OTHER family for the same owner has the kids attached.
DELETE FROM public.family_groups
WHERE id = '3dcce1e9-8e1c-45ae-9e0d-85519e45f7bd';

-- 2. Codify the one-family-per-owner invariant.
ALTER TABLE public.family_groups
ADD CONSTRAINT family_groups_owner_id_unique UNIQUE (owner_id);

COMMIT;

-- Verification: no remaining duplicates.
SELECT owner_id, COUNT(*) AS family_count
FROM public.family_groups
GROUP BY owner_id
HAVING COUNT(*) > 1;
