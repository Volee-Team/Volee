-- The feedback table was referenced in the app but never created.
-- Settings → Submit Feedback has been failing with "couldn't send feedback"
-- because the INSERT hits a nonexistent table.

CREATE TABLE IF NOT EXISTS public.feedback (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id     uuid REFERENCES auth.users(id) ON DELETE CASCADE,
    message     text NOT NULL,
    app_version text,
    os_version  text,
    created_at  timestamptz DEFAULT now()
);

ALTER TABLE public.feedback ENABLE ROW LEVEL SECURITY;

-- Recreate the insert policy cleanly.
DROP POLICY IF EXISTS "Users can insert their own feedback" ON public.feedback;
CREATE POLICY "Users can insert their own feedback"
  ON public.feedback FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id);
