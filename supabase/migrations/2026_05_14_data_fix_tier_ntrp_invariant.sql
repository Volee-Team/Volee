-- Data fix: clean up tier-vs-NTRP invariant violations surfaced by the
-- post-Glicko-2 audit on 2026-05-14.
--
-- The invariant: a profile is EITHER junior (tier non-null, ntrp null)
-- OR adult (tier null, ntrp non-null). Five rows violated this:
--
-- Group 1: three adults sitting on the T6 junior ladder.
--   - Tara Brown     (age 27, rating 627)
--   - Sarah Bella 2  (age 19, rating 694)
--   - Malcolm Eppp   (age 19, rating 626)
--   They have tier=6, ntrp=NULL. With the yellow age-group split,
--   `yellow_age_group(dob)` returns NULL for 18+ so they're invisible
--   to every age-bucketed ladder. Migrating them to the adult NTRP 5.0
--   ladder (the ceiling on the Swift side, NTRP.bucket caps at 5.0).
--
-- Group 2: two adults with leftover junior tier alongside their NTRP.
--   - John Dsouza  (tier=3, ntrp=3.5)
--   - Alex Epstein (tier=1, ntrp=3.5)
--   isAdult uses `ntrp != nil` so they were already classified correctly,
--   but the stale tier value was data noise. Clearing it.

BEGIN;

-- Group 1: migrate to NTRP 5.0 adult ladder
UPDATE profiles
   SET tier        = NULL,
       ntrp        = 5.0,
       ntrp_source = 'self_rated'
 WHERE id IN (
    '67467281-da67-455d-9190-235f6c5b1766',  -- Tara Brown
    '91e36461-840d-411c-9fc1-e8ea97b20573',  -- Sarah Bella 2
    '1375b033-f22e-48fe-ac8e-1871e70860e9'   -- Malcolm Eppp
 );

-- Group 2: clear leftover junior tier
UPDATE profiles
   SET tier = NULL
 WHERE id IN (
    '4d7c0106-4d51-4e35-b7b8-ebc360a32e98',  -- Alex Epstein
    '80e267fd-69eb-4f12-bac9-509101665c3e'   -- John Dsouza
 );

COMMIT;

-- Verify
SELECT id, display_name, tier, ntrp, ntrp_source
  FROM profiles
 WHERE id IN (
    '67467281-da67-455d-9190-235f6c5b1766',
    '91e36461-840d-411c-9fc1-e8ea97b20573',
    '1375b033-f22e-48fe-ac8e-1871e70860e9',
    '4d7c0106-4d51-4e35-b7b8-ebc360a32e98',
    '80e267fd-69eb-4f12-bac9-509101665c3e'
 )
 ORDER BY display_name;
