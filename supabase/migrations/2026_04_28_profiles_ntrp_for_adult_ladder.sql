-- Adult singles ladder: NTRP buckets (1.5–7.0 in 0.5 steps) live alongside
-- the existing junior tier system. A profile is one or the other:
--   junior: tier IS NOT NULL, ntrp IS NULL
--   adult:  tier IS NULL,     ntrp IS NOT NULL
-- The shared `rating` column (100–700) is the continuous internal score for
-- both. NTRP bucket = floor(rating/50)/2 clamped to [1.5,7.0]; tier =
-- existing 100-pt thresholds. report_match_result recomputes whichever is
-- set on the winner profile after the +1/+3 rating bump.
--
-- ntrp_source records how the rating was obtained:
--   'usta_official' — user typed in their existing USTA NTRP
--   'self_rated'    — user picked from the descriptions wall
--   'pending'       — reserved (Option B "get USTA later"); we never write
--                     a profile row in that state, but the value is in the
--                     CHECK so the column matches the spec exactly.

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS ntrp numeric(2,1)
    CHECK (ntrp IS NULL OR (ntrp >= 1.5 AND ntrp <= 7.0 AND (ntrp * 2)::int = (ntrp * 2)::numeric));

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS ntrp_source text
    CHECK (ntrp_source IS NULL OR ntrp_source IN ('usta_official','self_rated','pending'));

COMMENT ON COLUMN public.profiles.ntrp IS
  'Adult NTRP display bucket (1.5–7.0 in 0.5 steps). Null for juniors.';
COMMENT ON COLUMN public.profiles.ntrp_source IS
  'How the NTRP was obtained: usta_official | self_rated | pending. Null for juniors.';
