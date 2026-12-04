-- 2026_06_19_messages_gate_rls.sql
--
-- SECURITY FIX (Medium, minor-safety). The messages INSERT policy only
-- enforced (from_user = auth.uid()) AND not-blocked. It did NOT enforce the
-- DM eligibility rule, so via the raw API any authenticated user could DM
-- ANY other user — including an adult DMing a minor (cross-bracket), which
-- the CLAUDE.md hard rule forbids. The client gate (ConversationView
-- .checkMessagingEligibility) was the only thing stopping it, and its own
-- comment notes "DMs themselves don't have an RLS bracket check yet."
--
-- This adds public.can_message(target), mirroring the client gate exactly:
--   1. self thread -> always ok
--   2. HARD WALL: caller and target must share an age bracket (DOB < 18 is
--      the ground truth; tier/ntrp fallback when DOB absent). Cross-bracket
--      is blocked even if a legacy friendship row exists.
--   3. then allowed iff an ACCEPTED friendship exists (either direction)
--      OR an active/recent challenge exists between them (status in
--      pending/accepted/counter_offered/score_pending/completed — the same
--      set ChallengeRepository.hasActiveChallengeBetween uses).
--
-- Helper is SECURITY DEFINER (owned by a BYPASSRLS role) so its reads of
-- profiles/friendships/challenges don't trip the messages policy or the
-- profiles RLS lockdown. The existing block-list check and from_user guard
-- are preserved.

create or replace function public.can_message(p_target uuid)
returns boolean
language sql
security definer
set search_path to 'public'
stable
as $function$
  with me as (
    select case
      when date_of_birth is not null
        then (date_of_birth > (current_date - interval '18 years'))
      else (tier is not null and ntrp is null
            and coalesce(is_managing_parent, false) = false)
    end as is_minor
    from public.profiles where id = auth.uid()
  ),
  tgt as (
    select case
      when date_of_birth is not null
        then (date_of_birth > (current_date - interval '18 years'))
      else (tier is not null and ntrp is null
            and coalesce(is_managing_parent, false) = false)
    end as is_minor
    from public.profiles where id = p_target
  )
  select
    auth.uid() is not null
    and p_target is not null
    and (
      p_target = auth.uid()
      or (
        (select is_minor from me)  is not null
        and (select is_minor from tgt) is not null
        and (select is_minor from me) = (select is_minor from tgt)
        and (
          exists (
            select 1 from public.friendships f
            where f.status = 'accepted'
              and ((f.user_id = auth.uid() and f.friend_id = p_target)
                or (f.user_id = p_target and f.friend_id = auth.uid()))
          )
          or exists (
            select 1 from public.challenges c
            where c.status in ('pending','accepted','counter_offered','score_pending','completed')
              and ((c.from_user = auth.uid() and c.to_user = p_target)
                or (c.from_user = p_target and c.to_user = auth.uid()))
          )
        )
      )
    );
$function$;

revoke execute on function public.can_message(uuid) from public, anon;
grant  execute on function public.can_message(uuid) to authenticated;

-- Replace the INSERT policy: keep from_user + block-list guards, add the gate.
drop policy if exists "messages_insert_not_blocked" on public.messages;

create policy "messages_insert_not_blocked" on public.messages
  for insert
  to authenticated
  with check (
    from_user = auth.uid()
    and not exists (
      select 1 from public.blocks b
      where (b.blocker_id = messages.to_user and b.blocked_id = auth.uid())
         or (b.blocker_id = auth.uid() and b.blocked_id = messages.to_user)
    )
    and public.can_message(messages.to_user)
  );
