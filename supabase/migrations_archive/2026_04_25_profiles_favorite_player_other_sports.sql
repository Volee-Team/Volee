-- New compact "fun questions" pair on the profile. The old set
-- (favorite_shot, known_for, biggest_moment) is no longer surfaced in the
-- app, but the columns stay in place to preserve any existing tester data
-- in case we want to migrate values later.

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS favorite_player text,
  ADD COLUMN IF NOT EXISTS other_sports   text;

COMMENT ON COLUMN public.profiles.favorite_player IS 'Fun question: who''s your favorite tennis player?';
COMMENT ON COLUMN public.profiles.other_sports   IS 'Fun question: what other sports do you play?';
