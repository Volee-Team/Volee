-- 2026_07_30_doubles_challenges_and_scoring.sql
--
-- Migration 2 of the doubles build. Adds the competitive play loop on top of
-- 2026_07_30_doubles_foundation.sql: challenges, played matches, structured
-- set-by-set scoring, and the standings view.
--
-- Covers PRD §3.7 (Challenges), §3.8 (Match Format & Scoring) and §3.6
-- (Standings & Ranking). Flex Play is migration 3.
--
-- ============================================================================
-- WHY SCORES ARE NOT A TEXT COLUMN
-- ============================================================================
-- The singles side stores `matches.score` as free text. That cannot support
-- doubles, because REQ-ST3 defines a six-level tiebreaker chain:
--
--     1. Win/Loss record   2. Sets won    3. Sets lost
--     4. Games won         5. Games lost  6. Coin toss
--
-- Levels 2-5 require counting sets and games. You cannot compute those from a
-- string like "6-4, 3-6, 10-8" without parsing it, and a parser over
-- user-entered text is a standings-corruption bug waiting to happen. REQ-M3
-- says score entry must capture "set-by-set and game-by-game detail
-- sufficient to compute all REQ-ST3 tiebreakers" -- so scores are rows, in
-- doubles_match_sets, one per set. Standings then fall out of a plain
-- aggregate with no parsing anywhere.
--
-- ============================================================================
-- ASSUMPTION FLAGGED FOR PRODUCT
-- ============================================================================
-- REQ-ST3 lists the tiebreakers "in strict order" but does not state the
-- DIRECTION for the "lost" ones. The view below sorts:
--
--     wins DESC, sets_won DESC, sets_lost ASC, games_won DESC, games_lost ASC
--
-- i.e. fewer sets/games lost ranks HIGHER, which is the conventional reading.
-- If product intends otherwise this is a one-line change in
-- doubles_standings. Level 6 (coin toss) cannot be computed -- it is a
-- human decision -- so it is exposed as `manual_tiebreak_rank` on the team,
-- applied last. Ties left unbroken simply share a rank.
--
-- ============================================================================
-- NOT IN THIS MIGRATION
-- ============================================================================
--   * Flex Play (matches, open requests, notification filters) -- migration 3.
--   * Sandbagger flagging (REQ-SB*) -- PRD Phase 2, and blocked on the policy
--     being written (PRD Q1/Q4).
--   * Dispute RESOLUTION. REQ-C5 says disputes escalate to an admin, and there
--     is no admin console in this product. The 'disputed' state exists and is
--     reachable, but nothing consumes it yet. Deliberately not inventing an
--     adjudication mechanism -- see PRD Q-F.
--   * Challenge stonewalling countermeasures (PRD F3, High, undecided) and the
--     season-boundary cutoff (PRD F15). Both need product answers.
--
-- Additive only. Touches no existing table.

begin;

-- ---------------------------------------------------------------------------
-- 1. Challenges  (REQ-C1 .. REQ-C4)
-- ---------------------------------------------------------------------------
-- REQ-C1: any team may challenge any other team on their ladder -- there is
-- deliberately NO positional restriction, so nothing here checks ladder rank.
-- REQ-C2: every challenge carries a match_kind chosen by the challenger.

create table if not exists public.doubles_challenges (
    id                   uuid primary key default gen_random_uuid(),
    ladder_id            uuid not null references public.doubles_ladders(id) on delete cascade,
    challenger_team_id   uuid not null references public.doubles_teams(id) on delete cascade,
    challenged_team_id   uuid not null references public.doubles_teams(id) on delete cascade,

    -- REQ-C2. 'flex' here means a Flex-style friendly played between two
    -- LADDER teams: no score required, no standings impact (REQ-FP1).
    -- Migration 3 adds the separate open/partner-anyone Flex surface.
    match_kind           text not null default 'competitive'
                             check (match_kind in ('competitive', 'flex')),

    -- REQ-C4 state machine:
    --   sent -> accepted | declined | expired -> scheduled -> played
    --        -> reported -> confirmed
    -- 'cancelled' is not in the PRD's list but is needed for a challenge
    -- withdrawn before it is answered; it is terminal and never scores.
    state                text not null default 'sent'
                             check (state in (
                                 'sent', 'accepted', 'declined', 'expired',
                                 'scheduled', 'played', 'reported',
                                 'confirmed', 'cancelled'
                             )),

    message              text,
    scheduled_for        timestamptz,
    -- Mirrors the singles challenges table's location shape so the client can
    -- reuse its existing map/location components unchanged.
    location_name        text,
    location_lat         double precision,
    location_lng         double precision,

    created_by           uuid not null references public.profiles(id),
    responded_by         uuid references public.profiles(id),
    expires_at           timestamptz,

    created_at           timestamptz not null default now(),
    updated_at           timestamptz not null default now(),
    responded_at         timestamptz,

    constraint doubles_challenges_distinct_teams
        check (challenger_team_id <> challenged_team_id)
);

comment on table public.doubles_challenges is
    'Team-vs-team challenge (REQ-C1..C4). match_kind picks competitive (scored, ranked) vs flex (unscored, no standings impact).';

create index if not exists doubles_challenges_ladder_state_idx
    on public.doubles_challenges (ladder_id, state);
create index if not exists doubles_challenges_challenger_idx
    on public.doubles_challenges (challenger_team_id, state);
create index if not exists doubles_challenges_challenged_idx
    on public.doubles_challenges (challenged_team_id, state);

-- Both teams must be on the ladder the challenge claims to be on. Without
-- this, a mis-set ladder_id would silently pull a team into another
-- division's standings.
create or replace function public.doubles_challenges_validate_teams()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    challenger_ladder uuid;
    challenged_ladder uuid;
begin
    select ladder_id into challenger_ladder
      from public.doubles_teams where id = new.challenger_team_id;
    select ladder_id into challenged_ladder
      from public.doubles_teams where id = new.challenged_team_id;

    if challenger_ladder is null or challenged_ladder is null then
        raise exception 'doubles_challenges: one or both teams do not exist'
            using errcode = 'foreign_key_violation';
    end if;

    if challenger_ladder <> challenged_ladder then
        raise exception 'Teams are on different ladders and cannot play a ranked match.'
            using errcode = 'check_violation';
    end if;

    -- Keep the denormalised ladder_id honest.
    new.ladder_id := challenger_ladder;
    return new;
end;
$$;

drop trigger if exists doubles_challenges_validate_teams_trg on public.doubles_challenges;
create trigger doubles_challenges_validate_teams_trg
    before insert or update of challenger_team_id, challenged_team_id
    on public.doubles_challenges
    for each row execute function public.doubles_challenges_validate_teams();

-- ---------------------------------------------------------------------------
-- 2. Matches  (REQ-C5, REQ-M2)
-- ---------------------------------------------------------------------------
-- One row per played challenge. Kept separate from doubles_challenges so a
-- challenge's scheduling lifecycle and its RESULT have independent histories
-- (mirrors how singles splits challenges from matches).

create table if not exists public.doubles_matches (
    id               uuid primary key default gen_random_uuid(),
    challenge_id     uuid not null unique
                         references public.doubles_challenges(id) on delete cascade,
    ladder_id        uuid not null references public.doubles_ladders(id) on delete cascade,

    winner_team_id   uuid references public.doubles_teams(id),

    -- REQ-C5: both teams confirm. 'disputed' is reachable but has no
    -- resolution path yet -- see header.
    status           text not null default 'pending_confirm'
                         check (status in ('pending_confirm', 'confirmed', 'disputed', 'void')),

    -- REQ-M2: defaults (no-show / withdrawal) count as a loss for the
    -- defaulting side and DO count toward standings. Whether a default also
    -- contributes to the games-won/lost tiebreakers is PRD Q6 and unresolved,
    -- so a defaulted match simply records NO set rows -- it contributes a
    -- win/loss and nothing else. That is the conservative reading: it cannot
    -- inflate or deflate anyone's game count on a match nobody played.
    default_reason   text
                         check (default_reason is null
                                or default_reason in ('no_show', 'withdrawal')),
    defaulting_team_id uuid references public.doubles_teams(id),

    played_at        timestamptz not null default now(),
    reported_by      uuid references public.profiles(id),
    reported_at      timestamptz,
    confirmed_by     uuid references public.profiles(id),
    confirmed_at     timestamptz,
    disputed_at      timestamptz,

    created_at       timestamptz not null default now(),

    -- A default must name who defaulted, and vice versa.
    constraint doubles_matches_default_shape check (
        (default_reason is null     and defaulting_team_id is null)
        or
        (default_reason is not null and defaulting_team_id is not null)
    )
);

comment on table public.doubles_matches is
    'Result of a played doubles challenge. Defaults (REQ-M2) record a win/loss with no set rows, so they cannot skew the games tiebreakers (PRD Q6 unresolved).';

create index if not exists doubles_matches_ladder_status_idx
    on public.doubles_matches (ladder_id, status);

-- ---------------------------------------------------------------------------
-- 3. Set-by-set scores  (REQ-M1, REQ-M3)
-- ---------------------------------------------------------------------------
-- REQ-M1 standard format: 2 out of 3 sets, third set played as a 10-point
-- tiebreak. Sets 1 and 2 are normal game-scored sets; set 3 is flagged
-- is_match_tiebreak and its "games" columns hold the tiebreak POINTS.
--
-- challenger_/challenged_ naming (rather than team_a/team_b) removes any
-- ambiguity about which side a number belongs to -- it resolves through the
-- challenge, which already names both teams.

create table if not exists public.doubles_match_sets (
    id                  uuid primary key default gen_random_uuid(),
    match_id            uuid not null references public.doubles_matches(id) on delete cascade,
    set_number          smallint not null check (set_number between 1 and 3),

    challenger_games    smallint not null check (challenger_games >= 0),
    challenged_games    smallint not null check (challenged_games >= 0),

    -- Tiebreak points for a 6-6 set. NULL when the set didn't reach one.
    challenger_tiebreak smallint check (challenger_tiebreak is null or challenger_tiebreak >= 0),
    challenged_tiebreak smallint check (challenged_tiebreak is null or challenged_tiebreak >= 0),

    -- REQ-M1: the third set is a 10-point match tiebreak, not a game set.
    is_match_tiebreak   boolean not null default false,

    constraint doubles_match_sets_unique_set unique (match_id, set_number),

    -- A set cannot be a draw.
    constraint doubles_match_sets_no_tie check (challenger_games <> challenged_games),

    -- Only the third set may be a match tiebreak.
    constraint doubles_match_sets_tiebreak_is_third
        check (is_match_tiebreak = false or set_number = 3),

    -- Tiebreak points come as a pair or not at all.
    constraint doubles_match_sets_tiebreak_pair check (
        (challenger_tiebreak is null and challenged_tiebreak is null)
        or
        (challenger_tiebreak is not null and challenged_tiebreak is not null)
    )
);

comment on table public.doubles_match_sets is
    'One row per set (REQ-M3). Set 3 with is_match_tiebreak=true holds 10-point match-tiebreak POINTS in the games columns (REQ-M1).';

create index if not exists doubles_match_sets_match_idx
    on public.doubles_match_sets (match_id, set_number);

-- ---------------------------------------------------------------------------
-- 4. Coin-toss tiebreak column  (REQ-ST3 level 6)
-- ---------------------------------------------------------------------------
-- The only tiebreaker that cannot be computed. An admin sets it after the
-- toss; NULL means "no toss has happened", which sorts last so it never
-- silently outranks a team that earned its position.
--
-- Must be added BEFORE the standings view below, which orders by it.

alter table public.doubles_teams
    add column if not exists manual_tiebreak_rank integer;

comment on column public.doubles_teams.manual_tiebreak_rank is
    'REQ-ST3 level 6 (coin toss). Admin-set, lower ranks higher. NULL sorts last.';

-- ---------------------------------------------------------------------------
-- 5. Standings  (REQ-ST1 .. REQ-ST6)
-- ---------------------------------------------------------------------------
-- A VIEW, not a maintained table. Standings are pure derivation from
-- confirmed matches, so materialising them would only create drift. At this
-- data volume the aggregate is trivial; if it ever isn't, this becomes a
-- materialized view refreshed on match confirm without any caller changing.
--
-- REQ-ST1: every confirmed team appears, starting at zero. No seeding.
-- REQ-ST5/ST6: a team with no matches is present with a 0-0 record, and a
-- team that stops playing simply stops accumulating -- neither is penalised
-- nor removed.
-- REQ-FP1: only match_kind='competitive' contributes. Flex never counts.

create or replace view public.doubles_standings as
with counted as (
    select
        t.id                as team_id,
        t.ladder_id,
        m.id                as match_id,
        m.winner_team_id,
        -- Which side of this challenge is this team on?
        (c.challenger_team_id = t.id) as team_is_challenger,
        s.challenger_games,
        s.challenged_games,
        s.set_number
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

        -- Sets: a set is "won" by the side with more games in it.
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
                          else challenged_games end), 0) as games_won,
        coalesce(sum(case when team_is_challenger then challenged_games
                          else challenger_games end), 0) as games_lost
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
    -- REQ-ST3 tiebreaker chain. Level 6 (coin toss) is human-decided and
    -- applied via doubles_teams.manual_tiebreak_rank; see header.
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

comment on view public.doubles_standings is
    'REQ-ST1..ST6 standings, derived from confirmed competitive matches only. Tiebreakers in REQ-ST3 order; coin toss via doubles_teams.manual_tiebreak_rank.';

-- ---------------------------------------------------------------------------
-- 6. RLS
-- ---------------------------------------------------------------------------
-- Same posture as the foundation migration: fail closed, anon gets nothing,
-- reads are scoped to a ladder the viewer is allowed to see (which is already
-- bracket-gated by doubles_bracket_of). Writes go through RPCs in a later
-- migration -- no direct client INSERT/UPDATE is granted.

alter table public.doubles_challenges enable row level security;
alter table public.doubles_matches    enable row level security;
alter table public.doubles_match_sets enable row level security;

create policy doubles_challenges_select_same_ladder
    on public.doubles_challenges
    for select
    to authenticated
    using (
        exists (
            select 1 from public.doubles_ladders l
             where l.id = doubles_challenges.ladder_id
               and l.bracket = public.doubles_bracket_of(auth.uid())
        )
    );

create policy doubles_matches_select_same_ladder
    on public.doubles_matches
    for select
    to authenticated
    using (
        exists (
            select 1 from public.doubles_ladders l
             where l.id = doubles_matches.ladder_id
               and l.bracket = public.doubles_bracket_of(auth.uid())
        )
    );

-- Set rows inherit visibility from their match.
create policy doubles_match_sets_select_via_match
    on public.doubles_match_sets
    for select
    to authenticated
    using (
        exists (
            select 1
              from public.doubles_matches m
              join public.doubles_ladders l on l.id = m.ladder_id
             where m.id = doubles_match_sets.match_id
               and l.bracket = public.doubles_bracket_of(auth.uid())
        )
    );

revoke insert, update, delete on public.doubles_challenges from authenticated, anon;
revoke insert, update, delete on public.doubles_matches    from authenticated, anon;
revoke insert, update, delete on public.doubles_match_sets from authenticated, anon;

-- The standings view runs with the querying user's privileges, so the
-- underlying RLS above still applies through it.
alter view public.doubles_standings set (security_invoker = on);
grant select on public.doubles_standings to authenticated;

commit;
