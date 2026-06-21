-- 2026_06_20_challenges_open_select_bracket_lockdown.sql
--
-- Closes a cross-bracket + anon READ leak on open challenges that the
-- 2026-06-19 lockdown sweep missed (it covered profiles/locations/messages/
-- nearby/privileged RPCs but not the challenges table).
--
-- BEFORE: the legacy policy "Users can view their challenges" (role public)
--   USING (auth.uid()=from_user OR auth.uid()=to_user OR challenge_type='open')
-- exposed EVERY open challenge to:
--   (a) anon  -- the `OR challenge_type='open'` clause has no auth check, so a
--       logged-out caller holding the embedded anon key (extractable from the
--       app binary) could enumerate every open post: from_user, scheduled_for,
--       location_name/lat/lng, city. For a minors' app that is a child-location
--       exposure (a kid's posted court + time, readable by the open internet).
--   (b) cross-bracket authenticated users -- no bracket check, so a minor saw
--       adults' open posts and vice-versa, violating the 🚨 hard rule that
--       18+ and U18 never see each other on any discovery surface.
-- The Swift client filtered both in-UI (ChallengeRepository.visibleOpenChallenges
-- with viewerIsAdult/posterIsAdult), but RLS is the real boundary; a direct
-- REST call bypasses the client filter entirely.
--
-- AFTER: open challenges are visible only to AUTHENTICATED users in the SAME
-- age bracket as the poster (the poster always sees their own). Participant
-- reads on direct challenges stay covered by the other existing SELECT
-- policies ("Users can view their own challenges", "challenges read involved",
-- "challenges_select_participants"), so this drop is surgical.
--
-- same_bracket_as_me(uuid) is the existing SECURITY DEFINER helper (pinned
-- search_path) reused by the friendship/messaging gates; it fails closed
-- (NULL → hidden) when either party is missing, and anon lacks EXECUTE on it.
--
-- Verified per-persona against live policies before commit:
--   anon            -> 0 challenges
--   Sarah (minor)   -> 0 open challenges (cross-bracket closed)
--   Alex (adult)    -> 1 open challenge  (same-bracket feed preserved)
--   Luke (poster)   -> sees own open post
--   direct Alex->Sam-> both participants still read it (no regression)

begin;

-- 1. Drop the leaky open-exposing policy.
drop policy if exists "Users can view their challenges" on public.challenges;

-- 2. Same-bracket, authenticated-only open-challenge read policy.
create policy challenges_select_open_same_bracket
  on public.challenges
  for select
  to authenticated
  using (
    challenge_type = 'open'
    and (from_user = auth.uid() or public.same_bracket_as_me(from_user))
  );

-- 3. Lock down the legacy, unused open_challenges table (0 rows). Its SELECT
--    policy was USING(true) -> anon-readable. Scope to participants only, to
--    match its existing UPDATE policy (from_user / claimed_by).
drop policy if exists "Users can view open challenges" on public.open_challenges;
create policy open_challenges_select_participants
  on public.open_challenges
  for select
  to authenticated
  using (auth.uid() = from_user or auth.uid() = claimed_by);

commit;
