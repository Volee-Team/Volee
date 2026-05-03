-- supabase-swift's .insert(...).execute() defaults to Prefer: return=representation,
-- which makes PostgREST issue an implicit RETURNING * after the INSERT. Without a
-- SELECT policy on `feedback`, the returning step is denied and the whole call
-- surfaces an error to the client even though the row was actually written.
-- (User-visible symptom: "Couldn't send feedback. Please try again." after
--  every submit, while the row sits in the DB just fine. Tara hit this.)
--
-- Adding a minimal SELECT policy: each user can read only their own feedback.
-- Admins/staff still get full visibility via the service role, which bypasses RLS.

DROP POLICY IF EXISTS "Users can read their own feedback" ON public.feedback;
CREATE POLICY "Users can read their own feedback"
  ON public.feedback FOR SELECT
  TO authenticated
  USING (auth.uid() = user_id);
