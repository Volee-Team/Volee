-- 2026_09_08_doubles_standings_tiebreak_points.sql
--
-- Found in the 2026-09-08 PRD audit: doubles_standings summed the set-3
-- match-tiebreak POINTS into games_won / games_lost. A 10-8 tiebreak added
-- ten "games" to the winner and eight to the loser, which is more than a
-- whole 6-4 set -- so the games tiebreaker (REQ-ST3 levels 4 and 5) was
-- dominated by whether a match went to a tiebreak at all.
--
-- doubles_match_sets documents the storage convention (is_match_tiebreak
-- rows hold points, not games); the view just never looked at the flag.
-- Sets won/lost still count the tiebreak as a set, which is how a 2-1
-- match reads on a USTA scorecard. Only the games columns change.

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
        -- Games: real sets only. A match-tiebreak row holds points.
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
            coalesce(pt.wins, 0)       desc,
            coalesce(pt.sets_won, 0)   desc,
            coalesce(pt.sets_lost, 0)  asc,
            coalesce(pt.games_won, 0)  desc,
            coalesce(pt.games_lost, 0) asc,
            t.manual_tiebreak_rank     asc nulls last
    ) as position
from public.doubles_teams t
left join per_team pt on pt.team_id = t.id
where t.state in ('confirmed', 'withdrawn');
