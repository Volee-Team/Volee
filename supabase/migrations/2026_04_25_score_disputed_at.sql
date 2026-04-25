-- Adds score_disputed_at to challenges so we can render a persistent
-- "Score Disputed" pill on the match card for both players, and detect
-- the transition (proposer -> got disputed) to fire a notification.
--
-- Set by: ChallengeRepository.disputeScore (now())
-- Cleared by: ChallengeRepository.proposeScore (null)

ALTER TABLE public.challenges
  ADD COLUMN IF NOT EXISTS score_disputed_at timestamptz;

COMMENT ON COLUMN public.challenges.score_disputed_at IS
  'Set when a player disputes a proposed score. Cleared when a new score is proposed. Used to render the "Score Disputed" pill on match cards for both players.';
