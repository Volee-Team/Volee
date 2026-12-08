-- Messaging opens only once a challenge is accepted (John 2026-12-07).
--
-- can_message() used to count a pending or counter-offered challenge as a
-- reason two non-friends could message, so anyone could open a DM with a
-- stranger (or a stranger's kid, within the same bracket) just by sending a
-- challenge. Now only an accepted, score-pending or completed match does.
-- Friendships, the bracket wall and the self case are unchanged.
-- Probe: tests/sql/messages_need_accepted_match.sql.
-- The client mirrors this list in ChallengeRepository.messagingStatuses.

CREATE OR REPLACE FUNCTION "public"."can_message"("p_target" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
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
            where c.status in ('accepted','score_pending','completed')
              and ((c.from_user = auth.uid() and c.to_user = p_target)
                or (c.from_user = p_target and c.to_user = auth.uid()))
          )
        )
      )
    );
$$;
