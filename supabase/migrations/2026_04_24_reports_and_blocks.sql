-- Safety tooling: reports + blocks.
--
-- reports: one row per user-submitted report of another user. Written by the
--   reporter; reviewed server-side (admin UI is out of scope for this pass).
-- blocks:  one row per blocker→blocked pair. Enforces invisibility on
--   discovery surfaces (nearby, search) and blocks DMs between the pair.

-- ============================================================================
-- REPORTS
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.reports (
    id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    reporter_id     uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    reported_id     uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    reason          text NOT NULL,   -- enum-like: harassment | inappropriate | spam | fake_profile | unsportsmanlike | other
    note            text,
    created_at      timestamptz NOT NULL DEFAULT now(),
    resolved        boolean NOT NULL DEFAULT false,
    resolution_note text,
    CHECK (reporter_id <> reported_id)
);

CREATE INDEX IF NOT EXISTS reports_reported_id_idx ON public.reports(reported_id);
CREATE INDEX IF NOT EXISTS reports_created_at_idx  ON public.reports(created_at DESC);

ALTER TABLE public.reports ENABLE ROW LEVEL SECURITY;

-- Users can submit their own reports
DROP POLICY IF EXISTS reports_insert_self ON public.reports;
CREATE POLICY reports_insert_self ON public.reports
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = reporter_id);

-- Users can see their own submitted reports (so the client can show "report submitted" state)
DROP POLICY IF EXISTS reports_select_own ON public.reports;
CREATE POLICY reports_select_own ON public.reports
  FOR SELECT TO authenticated
  USING (auth.uid() = reporter_id);

-- ============================================================================
-- BLOCKS
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.blocks (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    blocker_id  uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    blocked_id  uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    created_at  timestamptz NOT NULL DEFAULT now(),
    CHECK (blocker_id <> blocked_id),
    UNIQUE (blocker_id, blocked_id)
);

CREATE INDEX IF NOT EXISTS blocks_blocker_id_idx ON public.blocks(blocker_id);
CREATE INDEX IF NOT EXISTS blocks_blocked_id_idx ON public.blocks(blocked_id);

ALTER TABLE public.blocks ENABLE ROW LEVEL SECURITY;

-- A user can block someone (insert their own blocker_id row)
DROP POLICY IF EXISTS blocks_insert_self ON public.blocks;
CREATE POLICY blocks_insert_self ON public.blocks
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = blocker_id);

-- A user can unblock someone they blocked (delete their own row)
DROP POLICY IF EXISTS blocks_delete_self ON public.blocks;
CREATE POLICY blocks_delete_self ON public.blocks
  FOR DELETE TO authenticated
  USING (auth.uid() = blocker_id);

-- A user can see rows WHERE they are the blocker (their own block list) OR the
-- blocked (so the client can check "am I blocked by them" to hide UI). Both
-- needed for mutual invisibility.
DROP POLICY IF EXISTS blocks_select_involved ON public.blocks;
CREATE POLICY blocks_select_involved ON public.blocks
  FOR SELECT TO authenticated
  USING (auth.uid() = blocker_id OR auth.uid() = blocked_id);

-- ============================================================================
-- MESSAGES: enforce blocks at the DB level.
-- Replace the loose "auth.uid() = from_user" INSERT policy with one that ALSO
-- rejects any insert between a blocked pair (in either direction). Because
-- PERMISSIVE policies OR together, we have to DROP the old permissive insert
-- policy first - otherwise the old one would still allow blocked inserts.
-- ============================================================================
DROP POLICY IF EXISTS "Users can send messages" ON public.messages;
DROP POLICY IF EXISTS messages_insert_not_blocked ON public.messages;
CREATE POLICY messages_insert_not_blocked ON public.messages
  FOR INSERT TO authenticated
  WITH CHECK (
    from_user = auth.uid()
    AND NOT EXISTS (
      SELECT 1 FROM public.blocks b
      WHERE (b.blocker_id = to_user   AND b.blocked_id = auth.uid())
         OR (b.blocker_id = auth.uid() AND b.blocked_id = to_user)
    )
  );
