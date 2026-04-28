-- DOB collected during onboarding so we can:
--   1. compute age → require parent/guardian name for under-18 players
--   2. derive USTA-style age groups (12U/14U/16U/18U) for yellow-ball ladders
--
-- age_group is stored explicitly (rather than recomputed every time from DOB)
-- so it can be overridden if a tournament director places a player in a
-- non-default group. For T5/T6 only — null for orange/green ladders.

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS date_of_birth date,
  ADD COLUMN IF NOT EXISTS age_group     text
    CHECK (age_group IS NULL OR age_group IN ('12U','14U','16U','18U'));

COMMENT ON COLUMN public.profiles.date_of_birth IS
  'Birth date collected during onboarding. Drives parent-guardian-required gating for under-18 players and the yellow-ball age-group ladder bucket.';
COMMENT ON COLUMN public.profiles.age_group IS
  'USTA-style age group for yellow-ball (T5/T6) players: 12U / 14U / 16U / 18U. Null for orange/green tiers.';
