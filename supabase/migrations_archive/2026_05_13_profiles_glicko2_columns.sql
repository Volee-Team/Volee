-- Glicko-2 rating system columns. Layered on top of the existing
-- `rating` column (Volee 100-700 scale, untouched). The math in
-- glicko2_update_after_period operates in Glicko-2 native units
-- internally and produces deltas that get applied directly to the Volee
-- `rating` column - no migration of existing ratings needed.
--
-- Defaults chosen for the Volee scale (100-700):
--   rating_deviation = 100   ~ 95% CI of +/-200 rating points, sensible
--                              for an established account. New accounts
--                              should be re-seeded to 350 in the
--                              insertion path (high uncertainty for fast
--                              placement). For existing rows we go with
--                              100 - they have an established rating
--                              from onboarding self-rate + any matches
--                              they've played under the old +1/+3 rule.
--   rating_volatility = 0.06 Glickman's default. Unitless.
--   last_ranked_match_at = NULL  No matches recorded under the new
--                              system yet. activity decay treats NULL
--                              as "never played" and skips them until
--                              they do.

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS rating_deviation     NUMERIC(8,4) NOT NULL DEFAULT 100,
  ADD COLUMN IF NOT EXISTS rating_volatility    NUMERIC(8,6) NOT NULL DEFAULT 0.06,
  ADD COLUMN IF NOT EXISTS last_ranked_match_at TIMESTAMPTZ;

COMMENT ON COLUMN public.profiles.rating_deviation IS 'Glicko-2 rating deviation (RD). Lower = more confident in the rating. New accounts: 350. Established: ~30-100.';
COMMENT ON COLUMN public.profiles.rating_volatility IS 'Glicko-2 volatility. Standard default 0.06. Higher = rating swings more on upsets.';
COMMENT ON COLUMN public.profiles.last_ranked_match_at IS 'Timestamp of the most recent RANKED match this player completed. Drives activity decay (drift toward tier midpoint after 4w idle).';
