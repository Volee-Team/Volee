-- 2026_07_30_doubles_recommended_partners.sql
--
-- Suggests eligible partners so a player doesn't have to already know who to
-- search for. This is the pragmatic half of REQ-E6c (Partner Finder): it
-- surfaces people you COULD legally partner with, without the opt-in pool and
-- "seeking a partner" state that the full feature needs.
--
-- Server-side on purpose. The client could in principle filter a search
-- result, but every rule below would then exist twice and be free to drift
-- from doubles_partner_eligible / doubles_register_team:
--
--   * same bracket as the caller (🚨 the 18+/U18 wall)
--   * gender matches the ladder (REQ-T5 — no mixed teams)
--   * NTRP within +/-0.5 (REQ-K2)
--   * rated at all (REQ-E3 — unrated players can't join a competitive team)
--   * not already on a team in this ladder this season (REQ-T4)
--   * not a managing parent (they have no tennis identity)
--
-- It also honours blocks in BOTH directions. A recommendation engine that
-- surfaces someone you blocked — or someone who blocked you — is a safety
-- failure, not a ranking bug, so it is enforced here rather than filtered in
-- the UI.
--
-- Ordering: closest rating first (a 3.5 sees other 3.5s before 3.0s), then
-- same city, then name. Rating closeness beats geography deliberately —
-- REQ-K2 is a hard rule and proximity is only a convenience.
--
-- Returns nothing rather than raising when the caller is ineligible (unrated,
-- no gender, wrong ladder). The UI already has a dedicated "you can't
-- register yet" state from doubles_register_team's errors; an empty list here
-- keeps the picker from having to handle two failure vocabularies.

begin;

create or replace function public.doubles_recommended_partners(
    p_ladder_id uuid,
    p_limit     int default 20
)
returns table (
    player_id     uuid,
    display_name  text,
    ntrp          numeric,
    city          text,
    avatar_url    text,
    rating_gap    numeric
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    with me as (
        select p.id, p.ntrp, p.gender, p.city
        from public.profiles p
        where p.id = auth.uid()
    ),
    ladder as (
        select l.id, l.gender, l.bracket
        from public.doubles_ladders l
        where l.id = p_ladder_id
    )
    select
        p.id,
        p.display_name,
        p.ntrp,
        p.city,
        p.avatar_url,
        abs(p.ntrp - (select ntrp from me)) as rating_gap
    from public.profiles p
    cross join me
    cross join ladder
    where
        -- Caller must themselves be eligible; if not, this yields no rows.
        me.ntrp is not null
        and me.gender is not null
        and me.gender = ladder.gender
        and ladder.bracket = public.doubles_bracket_of(me.id)

        and p.id <> me.id
        and coalesce(p.is_managing_parent, false) = false

        -- REQ-E3 + REQ-K2
        and p.ntrp is not null
        and abs(p.ntrp - me.ntrp) <= 0.5

        -- REQ-T5 / 🚨 bracket wall
        and p.gender = ladder.gender
        and public.doubles_bracket_of(p.id) = ladder.bracket

        -- REQ-T4: already spoken for on this ladder
        and not exists (
            select 1 from public.doubles_team_members tm
             where tm.ladder_id = p_ladder_id
               and tm.player_id = p.id
               and tm.status in ('invited', 'accepted')
        )

        -- Blocks, both directions.
        and not exists (
            select 1 from public.blocks b
             where (b.blocker_id = me.id and b.blocked_id = p.id)
                or (b.blocker_id = p.id and b.blocked_id = me.id)
        )
    order by
        abs(p.ntrp - me.ntrp) asc,
        (p.city is not distinct from me.city) desc,
        p.display_name asc
    limit greatest(1, least(coalesce(p_limit, 20), 50));
$$;

comment on function public.doubles_recommended_partners(uuid, int) is
    'Eligible partner suggestions for the caller on a ladder. Applies the same rules as doubles_partner_eligible plus REQ-T4 availability and two-way blocks. Empty when the caller is not eligible.';

revoke all on function public.doubles_recommended_partners(uuid, int) from public, anon;
grant execute on function public.doubles_recommended_partners(uuid, int) to authenticated;

commit;
