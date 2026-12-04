-- Security audit 2026-11-18: challenges client writes.
-- Live UPDATE policies let either participant rewrite any column. So a
-- proposer could backdate score_proposed_at (auto_accept_stale_scores then
-- finalizes within 10 minutes, skipping the opponent's 24h dispute window),
-- name a non-participant winner, or the sender could retarget to_user to a
-- different player and skip the friend/age gate (whose UPDATE trigger only
-- fires on NULL -> uuid).
--
-- For client writes (current_user authenticated/anon) this trigger:
--   * keeps from_user, and keeps to_user once set (open-challenge claims go
--     through the accept_open_challenge definer RPC and are unaffected);
--   * on a new/changed score proposal, stamps proposed_by = auth.uid() and
--     score_proposed_at = now(), and requires the winner to be a participant;
--   * otherwise keeps proposed_by / score_proposed_at as stored.
-- The app's proposeScore already sends exactly these values, so nothing changes for it.

begin;

create or replace function public.challenges_guard_client_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if current_user not in ('authenticated', 'anon') then
        return new;
    end if;

    new.from_user := old.from_user;
    if old.to_user is not null then
        new.to_user := old.to_user;
    end if;

    if new.status = 'score_pending'
       and (old.status is distinct from 'score_pending'
            or new.proposed_winner is distinct from old.proposed_winner
            or new.proposed_score  is distinct from old.proposed_score) then
        if new.proposed_winner is null
           or new.proposed_winner not in (new.from_user, new.to_user) then
            raise exception 'The winner has to be one of the two players.'
                using errcode = 'check_violation';
        end if;
        new.proposed_by       := auth.uid();
        new.score_proposed_at := now();
    else
        new.proposed_by       := old.proposed_by;
        new.score_proposed_at := old.score_proposed_at;
    end if;

    return new;
end;
$$;

drop trigger if exists challenges_guard_client_update_trg on public.challenges;
create trigger challenges_guard_client_update_trg
    before update on public.challenges
    for each row execute function public.challenges_guard_client_update();

commit;
