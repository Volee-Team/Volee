-- 2026_08_11_doubles_dispute_reopens_score.sql
--
-- Disputing a score was a dead end. Reported by John, 2026-08-11:
-- "Score reporting doesn't work when disputing."
--
-- ============================================================================
-- WHAT HAPPENED
-- ============================================================================
-- doubles_settle_score(confirm => false) set the MATCH to 'disputed' and left
-- the CHALLENGE at 'reported'. Nothing else moved. That wedged the pair:
--
--   * doubles_report_score refuses unless the challenge is in
--     ('accepted','scheduled','played') -- 'reported' isn't, so re-reporting
--     raised "That match is not ready to be scored."
--   * and even if it had been, the old match row was still there, so the
--     "A score has already been reported for this match" guard fired too.
--
-- So the only thing a dispute could lead to was an admin resolving it, and
-- there is no admin console anywhere in Volee (REQ-C5, still open). In
-- practice the match just died.
--
-- ============================================================================
-- WHAT IT DOES NOW
-- ============================================================================
-- A dispute REMOVES the reported score and puts the challenge back to
-- 'played', which is where it was before anyone reported. Either team can then
-- report again, and the other still has to confirm.
--
-- That's the honest behaviour for a two-party system with no referee: a
-- dispute means "that isn't what happened", and the answer is to agree a
-- score, not to escalate to nobody.
--
-- The row is DELETED rather than marked 'void', which was the first attempt.
-- Two things forbid keeping it: doubles_matches.challenge_id is UNIQUE, so a
-- dead row occupies the slot the replacement needs; and doubles_report_score's
-- guard is `if exists (... where challenge_id = ...)` with no status test, so
-- any surviving row -- whatever its status -- keeps raising "A score has
-- already been reported for this match." The disputed score isn't lost
-- silently: the reporting team gets a notification saying so.
--
-- Deliberately NOT done: locking the re-report to the disputing team. Either
-- side re-reporting is fine, because the other side still confirms — the
-- two-key rule is what makes this safe, and it's unchanged.

begin;

create or replace function public.doubles_settle_score(
    p_match_id uuid,
    p_confirm  boolean
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller uuid := auth.uid();
    v_m      record;
    v_c      record;
    v_reporter_side uuid;
    v_other_side    uuid;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;

    select * into v_m from public.doubles_matches where id = p_match_id;
    if v_m.id is null then
        raise exception 'That match no longer exists.' using errcode = 'check_violation';
    end if;
    if v_m.status <> 'pending_confirm' then
        raise exception 'That score has already been settled.' using errcode = 'check_violation';
    end if;

    select * into v_c from public.doubles_challenges where id = v_m.challenge_id;

    v_reporter_side := case
        when public.doubles_is_team_member(v_c.challenger_team_id, v_m.reported_by)
            then v_c.challenger_team_id
        else v_c.challenged_team_id
    end;
    v_other_side := case when v_reporter_side = v_c.challenger_team_id
                         then v_c.challenged_team_id else v_c.challenger_team_id end;

    -- REQ-C5: the confirming player must be on the OTHER team.
    if not public.doubles_is_team_member(v_other_side, v_caller) then
        raise exception 'The other team has to confirm this score.' using errcode = '42501';
    end if;

    if p_confirm then
        update public.doubles_matches
           set status = 'confirmed', confirmed_by = v_caller, confirmed_at = now()
         where id = p_match_id;
        update public.doubles_challenges
           set state = 'confirmed', updated_at = now() where id = v_m.challenge_id;
        return 'confirmed';
    end if;

    -- Dispute: clear the score so it can be reported again. Sets first --
    -- they'd otherwise be orphaned, and doubles_standings reads games and sets
    -- straight off them, so a disputed score must contribute neither.
    delete from public.doubles_match_sets where match_id = p_match_id;
    delete from public.doubles_matches where id = p_match_id;

    -- Back to where it was before the report, so Report score reappears for
    -- both teams (doubles_report_score requires one of these three states).
    update public.doubles_challenges
       set state = 'played', updated_at = now()
     where id = v_m.challenge_id;

    perform public.doubles_notify_team(
        v_reporter_side,
        'score_disputed',
        'Score disputed',
        'The other team didn''t agree with that score. Sort it out between you and report it again.',
        jsonb_build_object('type', 'challenge', 'challengeId', v_m.challenge_id)
    );

    return 'disputed';
end;
$$;

comment on function public.doubles_settle_score(uuid, boolean) is
    'REQ-C5: the OTHER team confirms or disputes. A dispute clears the reported score and returns the challenge to ''played'' so either team can report again -- there is no admin console to escalate to.';

revoke all on function public.doubles_settle_score(uuid, boolean) from public, anon;
grant execute on function public.doubles_settle_score(uuid, boolean) to authenticated;

commit;
