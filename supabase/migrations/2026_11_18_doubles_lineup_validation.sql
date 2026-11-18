-- Security audit 2026-11-18 (low): supabase/doubles:doubles_check_lineup:two-player-roster-lineup-unvalidated
--
-- doubles_check_lineup skipped validation entirely for 2-player teams, yet
-- send/respond/set_lineup store the supplied array verbatim and
-- doubles_sandbag_candidates trusts it, so a pair could name outsiders and
-- become unflaggable. Pairs may still send NULL (or their own members).

begin;

create or replace function public.doubles_check_lineup(p_team_id uuid, p_players uuid[])
returns void
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
    v_roster int;
    v_valid  int;
begin
    select count(*) into v_roster
      from public.doubles_team_members
     where team_id = p_team_id and status = 'accepted';

    -- A pair has no lineup to choose, so nothing is required of it.
    if v_roster <= 2 then
        -- Audit 2026-11-18: a pair has nothing to choose, but whatever it
        -- sends is stored as the lineup and trusted later (sandbagger flags,
        -- lineup notifications), so it may only name the team's own members.
        if p_players is not null and (
               array_length(p_players, 1) > 2
            or exists (select 1 from unnest(p_players) x
                        where not exists (select 1 from public.doubles_team_members
                                           where team_id = p_team_id and status = 'accepted'
                                             and player_id = x))) then
            raise exception 'Both players have to be on your team.' using errcode = 'check_violation';
        end if;
        return;
    end if;

    if p_players is null or array_length(p_players, 1) <> 2 then
        raise exception 'Pick which two players are playing this match.'
            using errcode = 'check_violation';
    end if;
    if p_players[1] = p_players[2] then
        raise exception 'Pick two different players.' using errcode = 'check_violation';
    end if;

    select count(*) into v_valid
      from public.doubles_team_members
     where team_id = p_team_id and status = 'accepted'
       and player_id = any (p_players);

    if v_valid <> 2 then
        raise exception 'Both players have to be on your team.' using errcode = 'check_violation';
    end if;
end;
$$;

revoke all on function public.doubles_check_lineup(uuid, uuid[]) from public, anon;
grant execute on function public.doubles_check_lineup(uuid, uuid[]) to authenticated;

commit;
