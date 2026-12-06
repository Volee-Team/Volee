-- 2026_07_30_doubles_partner_availability.sql
--
-- REQ-T4 ("a player may belong to only one team per ladder per season") was
-- enforced in exactly one place that mattered and missing from the two the
-- user actually touches.
--
-- ============================================================================
-- WHAT WAS WRONG
-- ============================================================================
--
--   doubles_register_team          ✅ refuses, per partner, with a clear error
--   doubles_recommended_partners   ✅ filters them out of the default list
--   doubles_friend_candidates      ❌ no availability filter at all
--   doubles_partner_eligible       ❌ ladder-agnostic, so it cannot check
--
-- doubles_friend_candidates is what the picker's SEARCH filters, so searching
-- offered friends who were already on a team. And because the per-tap
-- eligibility probe goes through doubles_partner_eligible -- which takes two
-- player ids and no ladder, so it structurally cannot know -- tapping one
-- succeeded. They went onto the roster, and the refusal only arrived at
-- "Send invites", naming no one:
--
--     "One of those players is already on a team in this ladder."
--
-- That is the exact failure REQ-E9 exists to prevent, and the same shape as
-- the ±0.5 problem: a check that only runs at submit is a check that wastes
-- the user's work.
--
-- ============================================================================
-- THE FIX
-- ============================================================================
--
-- 1. doubles_partner_eligible gains an OPTIONAL ladder. Given one, it also
--    checks REQ-T4 availability for BOTH players and names whoever is taken.
--    Optional rather than required because doubles_register_team's pairwise
--    loop asks a ladder-independent question -- "can these two ever be
--    partners?" -- and does its own per-player availability check with a
--    better message. Passing the ladder there would ask the same question
--    twice and report it worse.
--
-- 2. doubles_friend_candidates returns already_on_team rather than filtering.
--    Deliberate, and consistent with how the rating band already works here:
--    this function exists so an INELIGIBLE friend can still be found and
--    explained. A friend who silently doesn't exist reads as a broken search;
--    a friend marked "On a team" reads as an answer. The default list
--    (doubles_recommended_partners) still excludes them outright -- it's a
--    list of people you can pick, and it should stay that way.
--
-- Neither replaces the server-side guarantee. Availability can change between
-- loading the list and tapping send, so doubles_register_team stays the
-- authority; these just stop the client offering something it shouldn't.

begin;

-- ---------------------------------------------------------------------------
-- 1. Partner eligibility, optionally ladder-aware  (REQ-K2, K3, E9, T4)
-- ---------------------------------------------------------------------------
-- Dropped and recreated rather than overloaded: a 2-arg function plus a 3-arg
-- function with a default is ambiguous at call time. Nothing depends on it
-- structurally -- doubles_register_team resolves it at runtime, and
-- doubles_recommended_partners inlines the same rules rather than calling it.

drop function if exists public.doubles_partner_eligible(uuid, uuid);

create or replace function public.doubles_partner_eligible(
    player_a    uuid,
    player_b    uuid,
    p_ladder_id uuid default null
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
    v_taken text;
begin
    if player_a = player_b then
        return query select false, 'You cannot partner with yourself.'::text;
        return;
    end if;

    select id, ntrp, tier, age_group, gender, display_name into a
      from public.profiles where id = player_a;
    select id, ntrp, tier, age_group, gender, display_name into b
      from public.profiles where id = player_b;

    -- Fail closed on missing profiles.
    if a.id is null or b.id is null then
        return query select false, 'One of these players could not be found.'::text;
        return;
    end if;

    -- 🚨 Cross-bracket pairing is never legal. Uses the DOB-first derivation,
    -- NOT a bare ntrp test -- an unrated adult (REQ-E2c) has ntrp NULL and
    -- must still be classified an adult.
    if public.doubles_bracket_of(player_a) is distinct from
       public.doubles_bracket_of(player_b) then
        return query select false,
            'Adults and juniors cannot be partners.'::text;
        return;
    end if;

    -- REQ-T5 / REQ-E10: no mixed-gender teams on either competitive ladder.
    -- NULL gender fails closed.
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

    -- REQ-T4: one team per ladder per season. Only answerable with a ladder,
    -- so this is the branch the 2-arg form could never reach. Checked BEFORE
    -- the rating band: "they're already taken" is the actionable fact, and a
    -- rating complaint about someone you can't pick anyway is noise.
    if p_ladder_id is not null then
        select p.display_name into v_taken
          from public.doubles_team_members tm
          join public.profiles p on p.id = tm.player_id
         where tm.ladder_id = p_ladder_id
           and tm.player_id in (player_a, player_b)
           and tm.status in ('invited', 'accepted')
         order by case when tm.player_id = player_b then 0 else 1 end
         limit 1;

        if v_taken is not null then
            return query select false, format(
                '%s is already on a team in this ladder for this season.',
                coalesce(v_taken, 'That player')
            )::text;
            return;
        end if;
    end if;

    -- ADULT BRANCH (v1): NTRP within +/-0.5 (REQ-K2/K3).
    if public.doubles_bracket_of(player_a) = 'adult' then

        -- REQ-E3: unrated players cannot register for the Competitive Ladder.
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

    -- JUNIOR BRANCH: not defined yet. Fails closed rather than guessing.
    return query select false,
        'Junior competitive doubles is not open yet.'::text;
end;
$$;

comment on function public.doubles_partner_eligible(uuid, uuid, uuid) is
    'Single source of truth for partner legality (REQ-K2/K3/T5). Given a ladder it also enforces REQ-T4 availability and names whoever is taken. Adult NTRP +/-0.5 implemented; junior branch fails closed.';

revoke all on function public.doubles_partner_eligible(uuid, uuid, uuid) from public, anon;
grant execute on function public.doubles_partner_eligible(uuid, uuid, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 2. Friend candidates report availability  (REQ-T4)
-- ---------------------------------------------------------------------------
-- Return type changes, so drop first.

drop function if exists public.doubles_friend_candidates(uuid);

create or replace function public.doubles_friend_candidates(p_ladder_id uuid)
returns table (
    player_id       uuid,
    display_name    text,
    ntrp            numeric,
    city            text,
    already_on_team boolean
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    with me as (select id, gender from public.profiles where id = auth.uid()),
    ladder as (select gender, bracket from public.doubles_ladders where id = p_ladder_id)
    select p.id, p.display_name, p.ntrp, p.city,
           exists (
               select 1 from public.doubles_team_members tm
                where tm.ladder_id = p_ladder_id
                  and tm.player_id = p.id
                  and tm.status in ('invited', 'accepted')
           ) as already_on_team
    from public.profiles p
    cross join me cross join ladder
    where p.id <> me.id
      and coalesce(p.is_managing_parent, false) = false
      and p.gender = ladder.gender
      and public.doubles_bracket_of(p.id) = ladder.bracket
      and exists (
          select 1 from public.friendships f
           where f.status = 'accepted'
             and ((f.user_id = me.id and f.friend_id = p.id)
               or (f.user_id = p.id and f.friend_id = me.id))
      )
    order by already_on_team, p.display_name;
$$;

comment on function public.doubles_friend_candidates(uuid) is
    'Every friend on the caller''s ladder, with REQ-T4 availability flagged rather than filtered -- searching for a friend who is taken should say so, not return nothing. The rating band is deliberately NOT applied here either; doubles_partner_eligible explains that on selection.';

revoke all on function public.doubles_friend_candidates(uuid) from public, anon;
grant execute on function public.doubles_friend_candidates(uuid) to authenticated;

commit;
