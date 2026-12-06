-- 2026_09_10_doubles_standings_win_ratio.sql
--
-- REQ-ST2, John 2026-09-10: "for ranking, I think that it should be win
-- ratio." Standings ranked on raw wins before this, so a 3-2 team sat above
-- a 2-0 team. Now: win ratio first (wins / matches played; 0 for a team
-- that hasn't played), then wins as the first tiebreaker so a 4-0 outranks
-- a 1-0, then the REQ-ST3 chain unchanged: sets won, sets lost, games won,
-- games lost, admin coin toss.
--
-- No minimum-match gate (REQ-ST5). A 1-0 team does sit above a 5-1 team on
-- day one; that's the trade John chose, and it corrects itself as soon as
-- the 1-0 team plays again.

create or replace view public.doubles_standings as
with counted as (
    select
        t.id                as team_id,
        t.ladder_id,
        m.id                as match_id,
        m.winner_team_id,
        (c.challenger_team_id = t.id) as team_is_challenger,
        s.challenger_games,
        s.challenged_games,
        s.set_number,
        s.is_match_tiebreak
    from public.doubles_teams t
    join public.doubles_challenges c
        on (c.challenger_team_id = t.id or c.challenged_team_id = t.id)
       and c.match_kind = 'competitive'
    join public.doubles_matches m
        on m.challenge_id = c.id
       and m.status = 'confirmed'
    left join public.doubles_match_sets s
        on s.match_id = m.id
    where t.state in ('confirmed', 'withdrawn')
),
per_team as (
    select
        team_id,
        ladder_id,
        count(distinct match_id) filter (where winner_team_id = team_id)  as wins,
        count(distinct match_id) filter (where winner_team_id is not null
                                           and winner_team_id <> team_id) as losses,
        count(*) filter (
            where set_number is not null
              and ((team_is_challenger and challenger_games > challenged_games)
                or (not team_is_challenger and challenged_games > challenger_games))
        ) as sets_won,
        count(*) filter (
            where set_number is not null
              and ((team_is_challenger and challenger_games < challenged_games)
                or (not team_is_challenger and challenged_games < challenger_games))
        ) as sets_lost,
        coalesce(sum(case when team_is_challenger then challenger_games
                          else challenged_games end)
                 filter (where not coalesce(is_match_tiebreak, false)), 0) as games_won,
        coalesce(sum(case when team_is_challenger then challenged_games
                          else challenger_games end)
                 filter (where not coalesce(is_match_tiebreak, false)), 0) as games_lost
    from counted
    group by team_id, ladder_id
)
select
    t.id          as team_id,
    t.ladder_id,
    t.name        as team_name,
    t.state       as team_state,
    coalesce(pt.wins, 0)       as wins,
    coalesce(pt.losses, 0)     as losses,
    coalesce(pt.sets_won, 0)   as sets_won,
    coalesce(pt.sets_lost, 0)  as sets_lost,
    coalesce(pt.games_won, 0)  as games_won,
    coalesce(pt.games_lost, 0) as games_lost,
    public.doubles_team_skill(t.id) as team_skill,
    rank() over (
        partition by t.ladder_id
        order by
            case when coalesce(pt.wins, 0) + coalesce(pt.losses, 0) = 0 then 0
                 else coalesce(pt.wins, 0)::numeric
                      / (coalesce(pt.wins, 0) + coalesce(pt.losses, 0)) end desc,
            coalesce(pt.wins, 0)       desc,
            coalesce(pt.sets_won, 0)   desc,
            coalesce(pt.sets_lost, 0)  asc,
            coalesce(pt.games_won, 0)  desc,
            coalesce(pt.games_lost, 0) asc,
            t.manual_tiebreak_rank     asc nulls last
    ) as position,
    -- Appended last: CREATE OR REPLACE VIEW can add columns but not reorder.
    case when coalesce(pt.wins, 0) + coalesce(pt.losses, 0) = 0 then 0
         else round(coalesce(pt.wins, 0)::numeric
                    / (coalesce(pt.wins, 0) + coalesce(pt.losses, 0)), 4) end as win_ratio
from public.doubles_teams t
left join per_team pt on pt.team_id = t.id
where t.state in ('confirmed', 'withdrawn');
