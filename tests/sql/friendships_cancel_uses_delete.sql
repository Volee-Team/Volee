-- Regression: friend-request resolution (BOTH sender-cancel AND
-- recipient-decline) MUST use DELETE, not UPDATE-status-to-declined.
--
-- Why DELETE:
--   1. The UPDATE policy is `auth.uid() = friend_id` - only the
--      RECIPIENT can update status. A sender's UPDATE on their own
--      outgoing request silently no-ops (RLS-filtered to 0 rows, no
--      error returned), shipping as "Cancel friend requests not
--      working" until 2026-05-09.
--   2. The friendships table has UNIQUE (user_id, friend_id). A
--      stuck `declined` row from a prior decline permanently blocks
--      the sender from ever re-sending - INSERT throws. So even when
--      the recipient (who CAN UPDATE) declined a request, that
--      created a permanent unique-constraint landmine for the sender.
--
-- Both paths now DELETE the row:
--   - SocialView.cancelSentRequest    → FriendshipRepository.removeFriend
--   - PlayerProfileView.declineFriend → FriendshipRepository.declineFriendRequest (now DELETE)
--   - SocialView (inbound decline)    → FriendshipRepository.declineFriendRequest (now DELETE)
--
-- The DELETE policy permits BOTH sides
-- (`auth.uid() = user_id OR auth.uid() = friend_id`), so this works
-- from either session and leaves no row behind. No code path reads
-- `status='declined'` for friendships, so the behaviour is identical
-- to the old UPDATE - just without the landmine.
--
-- Probe contents:
--   1. Print the policies so anyone touching them sees the constraint.
--   2. Print the unique constraint so the "why DELETE" reason is visible.

-- (1) Policies
SELECT
    cmd,
    policyname,
    qual::text       AS using_clause,
    with_check::text AS check_clause
FROM pg_policies
WHERE schemaname = 'public' AND tablename = 'friendships'
ORDER BY
    CASE cmd
        WHEN 'SELECT' THEN 1
        WHEN 'INSERT' THEN 2
        WHEN 'UPDATE' THEN 3
        WHEN 'DELETE' THEN 4
        ELSE 5
    END,
    policyname;

-- (2) Unique constraint that makes "delete > update" the right choice.
SELECT
    conname              AS constraint_name,
    pg_get_constraintdef(oid) AS definition
FROM pg_constraint
WHERE conrelid = 'public.friendships'::regclass
  AND contype = 'u';
