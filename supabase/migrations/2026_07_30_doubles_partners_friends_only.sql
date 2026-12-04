-- 2026_07_30_doubles_partners_friends_only.sql
--
-- Migration 9: partner suggestions are limited to accepted friends.
--
-- WHY
-- ---
-- doubles_recommended_partners previously returned every eligible player in
-- the region — which on the live database meant showing a new registrant the
-- names of ~20 strangers, and growing. Registration is not a directory, and
-- surfacing a list of real names to someone who has no relationship with any
-- of them is more exposure than the feature needs.
--
-- Friends-only is a tighter default and matches how partnering actually works:
-- you play doubles with people you know. The competitive ladder still shows
-- team rosters publicly (REQ-ST* standings are inherently public), so this
-- restricts DISCOVERY, not the ladder itself.
--
-- Friendship is directional in the schema (user_id -> friend_id) but a
-- friendship is mutual once accepted, so this matches on either column.
--
-- TRADE-OFF worth stating: a player with no friends yet sees an empty
-- recommendation list. That is deliberate — the alternative is showing them
-- strangers. The picker's copy points them at adding friends first, and
-- REQ-E6b (invite a non-member by email/SMS) would be the other route, which
-- is unbuilt pending a product/privacy decision.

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

        -- FRIENDS ONLY. Registration shouldn't hand a new player a list of
        -- strangers' names. Friendship is stored directionally but is mutual
        -- once accepted, hence matching on either column.
        and exists (
            select 1 from public.friendships f
             where f.status = 'accepted'
               and ((f.user_id = me.id and f.friend_id = p.id)
                 or (f.user_id = p.id and f.friend_id = me.id))
        )

        -- REQ-T4: already spoken for on this ladder
        and not exists (
            select 1 from public.doubles_team_members tm
             where tm.ladder_id = p_ladder_id
               and tm.player_id = p.id
               and tm.status in ('invited', 'accepted')
        )

        -- Blocks, both directions. Redundant with friends-only in practice
        -- (you wouldn't be friends), but kept so the rule survives if the
        -- friends restriction is ever relaxed.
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
    'Eligible partner suggestions, limited to ACCEPTED FRIENDS. Registration is not a directory — it should not surface strangers'' names. Also applies bracket, gender, +/-0.5, availability and two-way blocks.';

-- Friends who could partner the caller, for the registration search box. Same
-- restriction as above but without the rating band, so the picker can still
-- explain WHY an ineligible friend can't be chosen rather than hiding them.
create or replace function public.doubles_friend_candidates(p_ladder_id uuid)
returns table (
    player_id    uuid,
    display_name text,
    ntrp         numeric,
    city         text
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    with me as (select id, gender from public.profiles where id = auth.uid()),
    ladder as (select gender, bracket from public.doubles_ladders where id = p_ladder_id)
    select p.id, p.display_name, p.ntrp, p.city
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
    order by p.display_name;
$$;

revoke all on function public.doubles_friend_candidates(uuid) from public, anon;
grant execute on function public.doubles_friend_candidates(uuid) to authenticated;

commit;
