-- Matches are public - ranks depend on them, and anyone browsing a player's
-- profile expects to see their full recent history. The old policy only let
-- you SELECT rows where you were p1 or p2, which caused "Profile only shows
-- 1 recent match" when viewing someone else's profile (you'd only see games
-- they played against YOU).
--
-- INSERT/UPDATE remain restricted - only participants can report/modify.

DROP POLICY IF EXISTS matches_select_participants ON public.matches;
DROP POLICY IF EXISTS "Users can view own matches" ON public.matches;

CREATE POLICY matches_select_all ON public.matches
  FOR SELECT TO authenticated
  USING (true);
