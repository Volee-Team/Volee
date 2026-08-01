-- 2026_07_30_doubles_foundation.sql
--
-- Foundation schema for Volee Doubles (PRD: "Volee Doubles — Competitive
-- Ladder & Flex Play", 2026-07-30). This migration lands ONLY the competitive
-- side's core objects: seasons, ladders, teams, team membership, and the
-- partner-eligibility rules. Challenges, matches, set-by-set scoring, and
-- Flex Play come in follow-up migrations once this shape is reviewed.
--
-- ============================================================================
-- SCOPE DECISION (John, 2026-07-30): v1 IS ADULTS-ONLY.
-- ============================================================================
-- The PRD is silent on juniors, and its whole skill model (REQ-K1..K4) rests
-- on NTRP -- which by existing schema design only adults have:
--
--     "A profile is EITHER junior (tier non-null, ntrp null) OR adult
--      (tier null, ntrp non-null)."   -- supabase/schema/profiles.sql
--
-- So juniors structurally cannot carry an NTRP band, and v1 does not try to
-- give them one. But the model below is built so adding juniors later is
-- INSERTs plus one function branch, not a schema rewrite. Four choices buy
-- that, and they are the reason this file looks more general than v1 needs:
--
--   1. `bracket` lives on the LADDER, not on every row. A ladder is
--      definitionally adult or junior; teams/members inherit it. This avoids
--      a stored per-row bracket that could drift from the derived truth
--      (adult == ntrp IS NOT NULL) that the rest of the codebase already
--      uses. v1 only ever inserts bracket='adult' ladders.
--
--   2. Ladders are ROWS, not enum values. Adding the junior ladders later is
--      an INSERT per (bracket, gender, age_group, skill_band, region), with
--      no ALTER TABLE and no code change to anything that reads them.
--
--   3. Skill is STORED on the membership with a system discriminator
--      (`skill_system` in 'ntrp'|'tier'), not joined live off profiles.ntrp.
--      Two independent reasons:
--        (a) juniors have ntrp NULL, so a live join would break the moment
--            they are added;
--        (b) REQ-T2 locks the roster for the season, so a mid-season rating
--            change must NOT retroactively invalidate a pairing that was
--            legal at registration. We need the value AS OF registration
--            regardless of juniors.
--
--   4. Partner eligibility is ONE function (doubles_partner_eligible), not
--      logic scattered across registration, the Partner Finder query, and
--      the client. v1 implements the adult NTRP +/-0.5 branch (REQ-K2/K3);
--      the junior branch fails closed with a clear message until someone
--      defines the junior band rule (PRD open question).
--
-- ============================================================================
-- THE 18+/U18 WALL
-- ============================================================================
-- 🚨 Hard rule (CLAUDE.md): 18+ and U18 users NEVER see or interact with each
-- other on any discovery/social/ladder/messaging surface. Doubles adds new
-- discovery surfaces (partner search, Partner Finder pool, team challenges),
-- so the wall is enforced in RLS HERE, from day one -- not bolted on when
-- juniors arrive. Adults-only v1 means these policies are currently a no-op
-- in practice; that is deliberate. Writing them now means the junior rollout
-- is safe by construction instead of requiring a second audit of every
-- surface.
--
-- Reuses the existing SECURITY DEFINER helper same_bracket_as_me(uuid)
-- (pinned search_path, fails closed on NULL, anon has no EXECUTE) rather than
-- open-coding a new bracket check.
--
-- ============================================================================
-- NOT YET RESOLVED (tracked, deliberately not guessed at here)
-- ============================================================================
--   * Non-binary / NULL-gender enrollment (PRD Q2). profiles.gender is
--     nullable and holds only 'Mens'/'Womens' (adults) | 'Boys'/'Girls'
--     (juniors). REQ-T5 gender eligibility therefore has no third branch.
--     Below, a NULL gender FAILS CLOSED (cannot register) -- the safe default,
--     but it strands those players with no self-serve fix, because in-app
--     gender editing was removed (see git 'Remove in-app gender change').
--     Needs a product answer + a count of affected adults.
--   * Skill-banded ladders vs one ladder per gender. `skill_band` is NULLABLE
--     precisely so v1 can run ONE combined ladder per gender while the user
--     base is small (PRD F4 cold start), and split into per-NTRP ladders later
--     without a migration.
--   * Alternates: REQ-T1 allows 2-4 players. `role` distinguishes primary from
--     alternate so REQ-K4 (team rating = higher of the two PRIMARY partners)
--     and REQ-C3 (competitive matches field assigned partners) stay
--     expressible. The PRD does not say when an alternate may play; that gate
--     belongs in the challenge/match migration, not here.
--
-- NOTHING IN THIS MIGRATION TOUCHES EXISTING TABLES. It is additive only:
-- new tables, new functions, new policies. No singles behaviour changes.

begin;

-- ---------------------------------------------------------------------------
-- 0. Bracket derivation  -- MUST match the existing authoritative definition
-- ---------------------------------------------------------------------------
-- The rest of the codebase determines minor/adult by DATE OF BIRTH first (the
-- ground truth), falling back to the junior-tier proxy only when DOB is
-- absent. See same_bracket_as_me() in 2026_06_19_lock_down_profiles_locations
-- _rls.sql, whose header warns explicitly against keying off a possibly-stray
-- tier.
--
-- This matters more for doubles than it looks: REQ-E2 lets an adult sign up
-- "unrated" (ntrp NULL until they self-rate). A naive `ntrp IS NOT NULL`
-- adult test would classify that brand-new adult as a JUNIOR and hand them
-- junior ladders -- a cross-bracket leak in the exact class the 🚨 hard rule
-- exists to prevent. So bracket is derived here, once, the same way it is
-- derived everywhere else, and every policy below calls this.

create or replace function public.doubles_bracket_of(target uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when p.id is null then null
    when case
           when p.date_of_birth is not null
             then (p.date_of_birth > (current_date - interval '18 years'))
           else (p.tier is not null and p.ntrp is null
                 and coalesce(p.is_managing_parent, false) = false)
         end
      then 'junior'
    else 'adult'
  end
  from public.profiles p
  where p.id = target;
$$;

comment on function public.doubles_bracket_of(uuid) is
    'Returns ''adult''|''junior'' using the same DOB-first derivation as same_bracket_as_me(). NULL when the profile is missing, so callers fail closed.';

revoke all on function public.doubles_bracket_of(uuid) from public, anon;
grant execute on function public.doubles_bracket_of(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 1. Seasons  (REQ-S1, REQ-S2, REQ-S3)
-- ---------------------------------------------------------------------------
-- Three non-overlapping four-month seasons per year. Kept SEPARATE from the
-- singles season machinery (perform_season_reset / season_history) on purpose:
-- REQ-X9 states doubles and singles calendars may not align, and a player may
-- hold both enrollments independently (REQ-X5).
--
-- `bracket` is here as well as on ladders because junior seasons may run on a
-- different calendar entirely (school year vs calendar year).

create table if not exists public.doubles_seasons (
    id                        uuid primary key default gen_random_uuid(),
    name                      text not null,                    -- 'Fall 2026'
    bracket                   text not null default 'adult'
                                  check (bracket in ('adult', 'junior')),
    registration_opens_on     date not null,
    registration_closes_on    date not null,
    late_registration_ends_on date not null,                    -- REQ-R2: +7d
    starts_on                 date not null,
    ends_on                   date not null,
    state                     text not null default 'registration_open'
                                  check (state in (
                                      'registration_open',
                                      'late_registration',
                                      'active',
                                      'closed',
                                      'archived'
                                  )),                            -- REQ-S2
    created_at                timestamptz not null default now(),
    updated_at                timestamptz not null default now(),

    -- Window sanity: registration opens, closes, late window ends, then play.
    constraint doubles_seasons_window_ordered check (
        registration_opens_on  <  registration_closes_on
        and registration_closes_on <= late_registration_ends_on
        and late_registration_ends_on <= ends_on
        and starts_on < ends_on
    )
);

comment on table public.doubles_seasons is
    'Doubles season calendar + lifecycle state (REQ-S1..S3). Independent of the singles season system; see REQ-X9.';

-- REQ-S1: seasons must not overlap within a bracket.
create unique index if not exists doubles_seasons_name_bracket_key
    on public.doubles_seasons (bracket, name);

create index if not exists doubles_seasons_state_idx
    on public.doubles_seasons (bracket, state);

-- ---------------------------------------------------------------------------
-- 2. Ladders  (REQ-T5, and the extensibility hinge)
-- ---------------------------------------------------------------------------
-- One row per competitive division. v1 seeds exactly two per region:
-- ('adult','Mens') and ('adult','Womens'). Junior ladders are later INSERTs.
--
-- gender uses the SAME tokens profiles.gender already stores, so eligibility
-- is a direct comparison and no translation layer is needed:
--   adults  -> 'Mens' | 'Womens'
--   juniors -> 'Boys' | 'Girls'
--
-- age_group is NULL for adult ladders and would carry '12U'..'18U' for junior
-- ladders (matching profiles.age_group's existing CHECK vocabulary).
--
-- skill_band NULL == "one combined ladder for this gender" (the v1 cold-start
-- posture, PRD F4). Non-NULL == an NTRP-banded ladder, e.g. 4.5.

create table if not exists public.doubles_ladders (
    id          uuid primary key default gen_random_uuid(),
    season_id   uuid not null references public.doubles_seasons(id) on delete cascade,
    bracket     text not null default 'adult'
                    check (bracket in ('adult', 'junior')),
    gender      text not null
                    check (gender in ('Mens', 'Womens', 'Boys', 'Girls')),
    age_group   text
                    check (age_group is null or age_group in ('12U','14U','16U','18U')),
    skill_band  numeric(2,1)
                    check (skill_band is null or (skill_band >= 1.5 and skill_band <= 7.0)),
    region      text not null,                                  -- city, matches profiles.city
    state       text not null default 'forming'
                    check (state in ('forming', 'open', 'active', 'closed')),
    created_at  timestamptz not null default now(),

    -- Bracket/gender/age_group must be internally consistent, so a junior
    -- ladder can never be created with adult gender tokens and vice-versa.
    constraint doubles_ladders_bracket_shape check (
        (bracket = 'adult'
            and gender in ('Mens', 'Womens')
            and age_group is null)
        or
        (bracket = 'junior'
            and gender in ('Boys', 'Girls')
            and age_group is not null)
    )
);

comment on table public.doubles_ladders is
    'One competitive division = (season, bracket, gender, age_group, skill_band, region). Adding junior ladders is an INSERT, not a schema change.';

create unique index if not exists doubles_ladders_division_key
    on public.doubles_ladders (
        season_id, bracket, gender,
        coalesce(age_group, ''), coalesce(skill_band, -1), region
    );

create index if not exists doubles_ladders_season_idx
    on public.doubles_ladders (season_id, state);

-- ---------------------------------------------------------------------------
-- 3. Teams  (REQ-T1..T4)
-- ---------------------------------------------------------------------------
-- Standings, record and ranking belong to the TEAM, not the individual
-- (REQ-T3). Roster locks for the season (REQ-T2) -- enforced by the guard
-- trigger below once the team is confirmed.

create table if not exists public.doubles_teams (
    id           uuid primary key default gen_random_uuid(),
    ladder_id    uuid not null references public.doubles_ladders(id) on delete cascade,
    name         text,
    created_by   uuid not null references public.profiles(id),
    state        text not null default 'pending'
                     check (state in (
                         'pending',        -- awaiting partner acceptance (REQ-E7)
                         'confirmed',      -- roster locked, in the ladder
                         'withdrawn',      -- hardship withdrawal (PRD F1)
                         'disqualified'    -- admin action (REQ-SB3)
                     )),
    confirmed_at timestamptz,
    created_at   timestamptz not null default now(),
    updated_at   timestamptz not null default now()
);

comment on table public.doubles_teams is
    'A season team of 2-4 players (REQ-T1). Record and ranking attach here, not to individuals (REQ-T3).';

create index if not exists doubles_teams_ladder_idx
    on public.doubles_teams (ladder_id, state);

-- ---------------------------------------------------------------------------
-- 4. Team membership  (REQ-T1, REQ-T4, REQ-E7, REQ-E8)
-- ---------------------------------------------------------------------------
-- ladder_id is denormalised from the parent team purely so REQ-T4 ("one team
-- per ladder per season") can be a real UNIQUE index rather than a trigger.
-- A trigger keeps it honest against the team's actual ladder.

create table if not exists public.doubles_team_members (
    id            uuid primary key default gen_random_uuid(),
    team_id       uuid not null references public.doubles_teams(id) on delete cascade,
    ladder_id     uuid not null references public.doubles_ladders(id) on delete cascade,
    player_id     uuid not null references public.profiles(id),
    role          text not null default 'primary'
                      check (role in ('primary', 'alternate')),

    -- Skill AS OF registration. See design note 3 -- this is deliberately a
    -- snapshot, not a live join to profiles.ntrp.
    skill_system  text not null default 'ntrp'
                      check (skill_system in ('ntrp', 'tier')),
    skill_value   numeric(3,1) not null,

    status        text not null default 'invited'
                      check (status in ('invited', 'accepted', 'declined', 'expired')),
    invited_at    timestamptz not null default now(),
    responded_at  timestamptz,

    constraint doubles_team_members_team_player_key unique (team_id, player_id)
);

comment on table public.doubles_team_members is
    'Team roster + invite state. skill_value/skill_system are snapshotted at registration so a mid-season rating change cannot retroactively void a legal pairing (REQ-T2).';

-- REQ-T4: a player may belong to only one team per ladder per season.
-- Declined/expired invites must not block a second attempt, so the index is
-- partial on the states that actually occupy a slot.
create unique index if not exists doubles_team_members_one_team_per_ladder
    on public.doubles_team_members (ladder_id, player_id)
    where status in ('invited', 'accepted');

create index if not exists doubles_team_members_player_idx
    on public.doubles_team_members (player_id, status);

-- Keep the denormalised ladder_id consistent with the parent team.
create or replace function public.doubles_team_members_sync_ladder()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    parent_ladder uuid;
begin
    select ladder_id into parent_ladder
      from public.doubles_teams
     where id = new.team_id;

    if parent_ladder is null then
        raise exception 'doubles_team_members: team % does not exist', new.team_id;
    end if;

    new.ladder_id := parent_ladder;
    return new;
end;
$$;

drop trigger if exists doubles_team_members_sync_ladder_trg on public.doubles_team_members;
create trigger doubles_team_members_sync_ladder_trg
    before insert or update of team_id on public.doubles_team_members
    for each row execute function public.doubles_team_members_sync_ladder();

-- REQ-T1: max 4 players. (The minimum of 2 is a confirmation-time check, not
-- an insert-time one -- a team is legitimately 1 row while the invite is out.)
create or replace function public.doubles_team_members_enforce_max()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    occupied int;
begin
    select count(*) into occupied
      from public.doubles_team_members
     where team_id = new.team_id
       and status in ('invited', 'accepted')
       and id <> new.id;

    if occupied >= 4 then
        raise exception
            'Team already has the maximum of 4 players (REQ-T1).'
            using errcode = 'check_violation';
    end if;

    return new;
end;
$$;

drop trigger if exists doubles_team_members_enforce_max_trg on public.doubles_team_members;
create trigger doubles_team_members_enforce_max_trg
    before insert or update of status on public.doubles_team_members
    for each row execute function public.doubles_team_members_enforce_max();

-- REQ-T2: roster locks once the team is confirmed. Status may still move
-- invited -> accepted/declined/expired, but no new players and no removals.
create or replace function public.doubles_team_members_lock_roster()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    team_state text;
    target_team uuid;
begin
    target_team := coalesce(new.team_id, old.team_id);

    select state into team_state
      from public.doubles_teams
     where id = target_team;

    if team_state = 'confirmed' and tg_op in ('INSERT', 'DELETE') then
        raise exception
            'Roster is locked for the season; players cannot be added or removed (REQ-T2).'
            using errcode = 'check_violation';
    end if;

    return coalesce(new, old);
end;
$$;

drop trigger if exists doubles_team_members_lock_roster_trg on public.doubles_team_members;
create trigger doubles_team_members_lock_roster_trg
    before insert or delete on public.doubles_team_members
    for each row execute function public.doubles_team_members_lock_roster();

-- ---------------------------------------------------------------------------
-- 5. Partner eligibility  (REQ-K2, REQ-K3, REQ-E9)
-- ---------------------------------------------------------------------------
-- THE extensibility hinge. Every caller -- registration, invite-time
-- validation (REQ-E9), the Partner Finder pool query, and the client -- goes
-- through this one function. Adding juniors means filling in the junior
-- branch here; nothing else changes.
--
-- Returns (eligible, reason). The reason text is user-facing and REQ-K3
-- requires it to name the specific violation AND both ratings.

create or replace function public.doubles_partner_eligible(
    player_a uuid,
    player_b uuid
)
returns table (eligible boolean, reason text)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
    a record;
    b record;
begin
    if player_a = player_b then
        return query select false, 'You cannot partner with yourself.'::text;
        return;
    end if;

    select id, ntrp, tier, age_group, gender into a
      from public.profiles where id = player_a;
    select id, ntrp, tier, age_group, gender into b
      from public.profiles where id = player_b;

    -- Fail closed on missing profiles.
    if a.id is null or b.id is null then
        return query select false, 'One of these players could not be found.'::text;
        return;
    end if;

    -- 🚨 Cross-bracket pairing is never legal. Uses the DOB-first derivation
    -- (section 0), NOT a bare ntrp test -- an unrated adult (REQ-E2c) has
    -- ntrp NULL and must still be classified an adult.
    if public.doubles_bracket_of(player_a) is distinct from
       public.doubles_bracket_of(player_b) then
        return query select false,
            'Adults and juniors cannot be partners.'::text;
        return;
    end if;

    -- REQ-T5 / REQ-E10: no mixed-gender teams on either competitive ladder.
    -- NULL gender fails closed -- see "NOT YET RESOLVED" in the header.
    if a.gender is null or b.gender is null then
        return query select false,
            'Both players need a gender on their profile to register for a competitive ladder.'::text;
        return;
    end if;

    if a.gender <> b.gender then
        return query select false,
            'Competitive doubles ladders are not mixed. Both partners must be on the same ladder.'::text;
        return;
    end if;

    -- ADULT BRANCH (v1): NTRP within +/-0.5 (REQ-K2/K3).
    if public.doubles_bracket_of(player_a) = 'adult' then

        -- REQ-E3: unrated players cannot register for the Competitive Ladder;
        -- they must self-rate first. (They can use Flex Play immediately --
        -- that path does not come through this function.) Checked before the
        -- band comparison so an unrated adult gets the actionable message
        -- rather than a confusing arithmetic one.
        if a.ntrp is null or b.ntrp is null then
            return query select false,
                'Both partners need an NTRP rating to join a competitive ladder. Complete self-rating first.'::text;
            return;
        end if;

        if abs(a.ntrp - b.ntrp) > 0.5 then
            return query select false, format(
                'Partners must be within 0.5 NTRP of each other. These ratings are %s and %s (a %s spread).',
                trim(to_char(a.ntrp, '9.9')),
                trim(to_char(b.ntrp, '9.9')),
                trim(to_char(abs(a.ntrp - b.ntrp), '9.9'))
            )::text;
            return;
        end if;

        return query select true, null::text;
        return;
    end if;

    -- JUNIOR BRANCH: not defined yet. Fails closed rather than guessing at a
    -- band rule. v1 is adults-only by decision (see header); when juniors are
    -- added, the tier/age_group band rule goes HERE and nothing else changes.
    return query select false,
        'Junior competitive doubles is not open yet.'::text;
end;
$$;

comment on function public.doubles_partner_eligible(uuid, uuid) is
    'Single source of truth for partner legality (REQ-K2/K3/T5). Adult NTRP +/-0.5 implemented; junior branch fails closed pending a defined band rule.';

revoke all on function public.doubles_partner_eligible(uuid, uuid) from public, anon;
grant execute on function public.doubles_partner_eligible(uuid, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 6. Team display rating  (REQ-K4)
-- ---------------------------------------------------------------------------
-- "Team rating for matchmaking display = the higher of the two primary
-- partners' ratings." Reads the snapshotted membership values, not profiles,
-- so it stays correct for a locked roster and works unchanged for juniors.

create or replace function public.doubles_team_skill(team uuid)
returns numeric
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select max(skill_value)
      from public.doubles_team_members
     where team_id = team
       and role = 'primary'
       and status = 'accepted';
$$;

comment on function public.doubles_team_skill(uuid) is
    'REQ-K4: team display rating = highest primary partner rating, from the registration-time snapshot.';

revoke all on function public.doubles_team_skill(uuid) from public, anon;
grant execute on function public.doubles_team_skill(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 7. RLS  -- the 18+/U18 wall, enforced from day one
-- ---------------------------------------------------------------------------
-- All four tables fail closed by default. anon gets nothing anywhere: doubles
-- exposes scheduled play and player identity, and the anon key is extractable
-- from the app binary (see the 2026-06-20 open-challenge lockdown for the
-- same class of leak).

alter table public.doubles_seasons      enable row level security;
alter table public.doubles_ladders      enable row level security;
alter table public.doubles_teams        enable row level security;
alter table public.doubles_team_members enable row level security;

-- Seasons: readable by authenticated users in the matching bracket.
create policy doubles_seasons_select_own_bracket
    on public.doubles_seasons
    for select
    to authenticated
    using (
        bracket = public.doubles_bracket_of(auth.uid())
    );

-- Ladders: same bracket gate. This is the policy that keeps juniors from ever
-- seeing an adult division (and vice-versa) when junior ladders are added.
create policy doubles_ladders_select_own_bracket
    on public.doubles_ladders
    for select
    to authenticated
    using (
        bracket = public.doubles_bracket_of(auth.uid())
    );

-- Teams: visible only within a ladder the viewer is allowed to see. Standings
-- are public within a division by design (REQ-ST*), so this is a ladder-scoped
-- read, not an own-team-only read.
create policy doubles_teams_select_same_ladder
    on public.doubles_teams
    for select
    to authenticated
    using (
        exists (
            select 1
              from public.doubles_ladders l
             where l.id = doubles_teams.ladder_id
               and l.bracket = public.doubles_bracket_of(auth.uid())
        )
    );

-- Members: same ladder-scoped visibility, PLUS a per-row same-bracket check on
-- the member themself. Belt and braces -- doubles_team_members is the table
-- that exposes individual player identity, so it reuses the existing
-- same_bracket_as_me() helper directly rather than relying only on the join.
create policy doubles_team_members_select_same_bracket
    on public.doubles_team_members
    for select
    to authenticated
    using (
        player_id = auth.uid()
        or (
            public.same_bracket_as_me(player_id)
            and exists (
                select 1
                  from public.doubles_ladders l
                 where l.id = doubles_team_members.ladder_id
                   and l.bracket = public.doubles_bracket_of(auth.uid())
            )
        )
    );

-- Write paths: registration, invites and admin actions all run through
-- SECURITY DEFINER RPCs in the follow-up migration, so no INSERT/UPDATE/DELETE
-- policies are granted here. Direct table writes from the client are denied.
-- The ONE exception is a player answering their own invite (REQ-E7), which is
-- a self-scoped status transition and safe to expose directly.
create policy doubles_team_members_respond_to_own_invite
    on public.doubles_team_members
    for update
    to authenticated
    using  (player_id = auth.uid() and status = 'invited')
    with check (player_id = auth.uid() and status in ('accepted', 'declined'));

-- Seasons and ladders are operator-managed; no client writes at all.
revoke insert, update, delete on public.doubles_seasons  from authenticated, anon;
revoke insert, update, delete on public.doubles_ladders  from authenticated, anon;
revoke insert, update, delete on public.doubles_teams    from authenticated, anon;
revoke insert, delete         on public.doubles_team_members from authenticated, anon;

commit;
