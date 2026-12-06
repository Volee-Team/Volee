-- Lets the poster of an open challenge restrict visibility to players whose
-- V-rating is within `rating_window` points of the poster's rating. NULL =
-- no skill restriction (visible to anyone in the existing tier-pair scope).
--
-- The window is stored as a positive integer of V-rating points (e.g. 50).
-- Filtering happens client-side: each viewer compares their own rating
-- against the poster's. We don't want the rating number to leak through
-- the API as part of the visibility decision (per the "never show raw
-- rating in UI" rule), so the filter stays out of any RLS policy.

ALTER TABLE public.challenges
  ADD COLUMN IF NOT EXISTS rating_window integer
  CHECK (rating_window IS NULL OR rating_window > 0);

COMMENT ON COLUMN public.challenges.rating_window IS
  'Open challenge visibility: when set, the post is hidden from players whose V-rating differs from the poster''s by more than this many points. NULL = no restriction.';
