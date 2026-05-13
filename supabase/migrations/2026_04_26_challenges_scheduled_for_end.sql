-- Open challenges can specify a time RANGE rather than a single point. When
-- scheduled_for_end is set, the post means "I'm free between scheduled_for
-- and scheduled_for_end; pick any time in that window". When NULL, the
-- challenge is for the single scheduled_for moment (legacy semantics -
-- direct challenges still use this form).

ALTER TABLE public.challenges
  ADD COLUMN IF NOT EXISTS scheduled_for_end timestamptz;

COMMENT ON COLUMN public.challenges.scheduled_for_end IS
  'Open-challenge time range upper bound. NULL means scheduled_for is a single point in time.';
