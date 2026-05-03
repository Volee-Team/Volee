-- Self-logged "casual match" rows. The Tara hard rule (CLAUDE.md) blocks
-- adults and juniors from challenging each other through the app. The
-- legitimate use case (junior playing their parent / older sibling /
-- coach off the platform) is handled by this feature: the user logs the
-- match against a free-text opponent name. Off the record — never
-- affects the ladder. Available to everyone.
--
-- Apply via Supabase Dashboard → SQL Editor (MCP runs read-only).

-- 1. New columns. p2 stays nullable (already is) so self-logged rows can
-- have a free-text opponent. winner stays nullable too — self-logged
-- losses set winner = NULL while wins set winner = p1.
ALTER TABLE public.matches
    ADD COLUMN IF NOT EXISTS is_self_logged boolean DEFAULT false NOT NULL,
    ADD COLUMN IF NOT EXISTS opponent_name  text,
    ADD COLUMN IF NOT EXISTS notes          text;

COMMENT ON COLUMN public.matches.is_self_logged IS
  'True for casual matches the user logged off-record (e.g., played their parent). Excluded from career W/L stats and ladder math. Opponent is a free-text name in opponent_name; p2 is NULL.';

COMMENT ON COLUMN public.matches.opponent_name IS
  'Free-text opponent label for self-logged matches. NULL for normal matches (which use p2 instead).';

COMMENT ON COLUMN public.matches.notes IS
  'Optional user notes — typically "things to work on" (e.g., "need to focus on my backhand"). Self-logged or otherwise.';

-- 2. DELETE policy: users can delete their own self-logged matches.
-- Real matches (is_self_logged = false) remain undeletable client-side —
-- they're tied to confirmed challenges and the ladder math depends on
-- them existing.
DROP POLICY IF EXISTS matches_delete_self_logged ON public.matches;

CREATE POLICY matches_delete_self_logged
ON public.matches
FOR DELETE
USING (
    is_self_logged = true
    AND auth.uid() = reported_by
);

-- 3. UPDATE policy: extend so self-logged rows (p2 IS NULL) can be edited
-- by their owner. The existing matches_update_participants policy
-- already allows the case where auth.uid() = p1, which is what
-- self-logged rows always satisfy. No new policy needed — left here as
-- a comment so future maintainers know we considered it.
