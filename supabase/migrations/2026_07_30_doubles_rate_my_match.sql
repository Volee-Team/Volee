-- 2026_07_30_doubles_rate_my_match.sql
--
-- REQ-F1: "Rate My Match ships in v1: post-match feedback on the match
-- experience."
-- REQ-F2: "Rate My Opponent is a future feature, not in v1 scope. Data model
-- should anticipate it."
--
-- That is the entire specification, so most of this file is decisions. They
-- are written down because none of them are recoverable from the spec.
--
-- ============================================================================
-- 1. WHAT IS BEING RATED: the match, never a person
-- ============================================================================
-- F1 and F2 draw the line themselves -- the experience now, the opponent
-- later -- so nothing collected here describes another player. The tag
-- vocabulary is deliberately about the OCCASION: level fit, closeness, how
-- easy it was to arrange, the court, and whether it started on time. No tag
-- names or characterises a person, because the moment one does, v1 has
-- shipped REQ-F2 by accident and without the moderation and appeal thinking
-- that a player-visible reputation signal needs.
--
-- ============================================================================
-- 2. WHICH OCCASIONS: the two the system knows actually happened
-- ============================================================================
-- "Post-match" needs a match. Three shapes exist in doubles:
--
--   doubles_matches            competitive; both teams confirmed a score, so
--                              there is proof it was played          -> RATEABLE
--   doubles_flex_requests      open Flex; state 'filled' plus a scheduled_for
--                              in the past                           -> RATEABLE
--   doubles_flex_challenges    direct player-to-player Flex          -> not yet
--
-- The third is left out rather than guessed at: it has no fill or completion
-- record, so "did this happen?" is unanswerable and prompting would collect
-- feedback on matches that never took place. Adding it later is one nullable
-- column and a widened check, not a rewrite -- which is why the occasion is
-- modelled as exactly-one-of nullable FKs rather than a single match_id.
--
-- Competitive rating opens on CONFIRMATION, not on report: until the other
-- team agrees, the match officially didn't happen (REQ-C5).
--
-- ============================================================================
-- 3. HOW REQ-F2 IS ANTICIPATED
-- ============================================================================
-- `about_player_id`:  NULL = this rating is about the match (REQ-F1)
--                     set  = this rating is about that player (REQ-F2)
--
-- One table, one nullable column, and the uniqueness rule already reads "one
-- rating per occasion per rater per subject". Rate My Opponent becomes a write
-- path and a UI, with no migration of existing rows.
--
-- ============================================================================
-- 4. RATINGS ARE PRIVATE TO THE RATER
-- ============================================================================
-- RLS grants SELECT on your own rows and nothing else. No aggregate is exposed
-- to players in v1. Two reasons, and the second is the load-bearing one:
--
--   * F2 is explicitly out of scope, and a visible per-match average is one
--     join away from being a per-player average.
--   * Volee has 12U users. A free-text box whose contents other players can
--     read is a harassment surface that needs a moderation and reporting
--     policy behind it. Feedback that only the operator can read needs none.
--
-- The operator reads doubles_match_rating_summary, which is granted to nobody
-- -- owner access only, the same posture as any other back-office query.

begin;

-- ---------------------------------------------------------------------------
-- 1. The table
-- ---------------------------------------------------------------------------

create table if not exists public.doubles_match_ratings (
    id              uuid primary key default gen_random_uuid(),
    rater_id        uuid not null references public.profiles(id) on delete cascade,

    -- Exactly one occasion. See note 2 -- nullable FKs rather than one column
    -- so the third shape is an ALTER, and so each FK stays a real FK.
    match_id        uuid references public.doubles_matches(id) on delete cascade,
    flex_request_id uuid references public.doubles_flex_requests(id) on delete cascade,

    -- REQ-F2 hook. NULL = about the match. See note 3.
    about_player_id uuid references public.profiles(id) on delete cascade,

    stars           smallint not null check (stars between 1 and 5),

    -- Fixed vocabulary, validated here rather than in the client so a stale
    -- build can't write a tag nothing can read.
    tags            text[] not null default '{}',

    comment         text check (comment is null or length(comment) <= 500),

    created_at      timestamptz not null default now(),
    updated_at      timestamptz not null default now(),

    constraint doubles_match_ratings_one_occasion check (
        (match_id is not null)::int + (flex_request_id is not null)::int = 1
    ),
    -- Nothing here describes a person -- see note 1.
    constraint doubles_match_ratings_tags_known check (
        tags <@ array[
            'good_level',        -- well matched
            'close_match',
            'easy_to_arrange',
            'great_court',
            'started_late',
            'mismatched_level',
            'court_problem'
        ]::text[]
    )
);

comment on table public.doubles_match_ratings is
    'REQ-F1 Rate My Match: post-match feedback on the OCCASION, never on a player. about_player_id is the REQ-F2 hook and is always NULL in v1. Private to the rater by RLS.';

-- One rating per occasion per rater per subject. Expression indexes because a
-- plain UNIQUE treats NULL about_player_id as distinct, which would let the
-- same person rate the same match repeatedly.
create unique index if not exists doubles_match_ratings_one_per_match
    on public.doubles_match_ratings
       (match_id, rater_id, coalesce(about_player_id, '00000000-0000-0000-0000-000000000000'::uuid))
    where match_id is not null;

create unique index if not exists doubles_match_ratings_one_per_flex
    on public.doubles_match_ratings
       (flex_request_id, rater_id, coalesce(about_player_id, '00000000-0000-0000-0000-000000000000'::uuid))
    where flex_request_id is not null;

create index if not exists doubles_match_ratings_rater_idx
    on public.doubles_match_ratings (rater_id, created_at desc);

-- ---------------------------------------------------------------------------
-- 2. RLS -- read your own, write only through the RPC
-- ---------------------------------------------------------------------------

alter table public.doubles_match_ratings enable row level security;

drop policy if exists doubles_match_ratings_select_own on public.doubles_match_ratings;
create policy doubles_match_ratings_select_own
    on public.doubles_match_ratings
    for select
    to authenticated
    using (rater_id = auth.uid());

-- No insert/update/delete policy on purpose: every write goes through
-- doubles_rate_match, which is where eligibility lives. A direct PostgREST
-- insert fails closed.

-- ---------------------------------------------------------------------------
-- 3. Who may rate what
-- ---------------------------------------------------------------------------
-- Split out so the RPC and any future "can I rate this?" read agree.

create or replace function public.doubles_can_rate_match(p_match_id uuid, p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select exists (
        select 1
          from public.doubles_matches m
          join public.doubles_challenges c on c.id = m.challenge_id
          join public.doubles_team_members tm
            on tm.team_id in (c.challenger_team_id, c.challenged_team_id)
         where m.id = p_match_id
           -- REQ-C5: not a match until the other team agreed it happened.
           and m.status = 'confirmed'
           and tm.player_id = p_user
           and tm.status = 'accepted'
    );
$$;

revoke all on function public.doubles_can_rate_match(uuid, uuid) from public, anon;
grant execute on function public.doubles_can_rate_match(uuid, uuid) to authenticated;

create or replace function public.doubles_can_rate_flex(p_request_id uuid, p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select exists (
        select 1
          from public.doubles_flex_requests r
         where r.id = p_request_id
           and r.state = 'filled'
           -- Nothing records that a Flex match was played (REQ-FP1 removes
           -- score reporting), so the start time passing is the only evidence
           -- available that there is anything to rate.
           and r.scheduled_for < now()
           and (
                r.created_by = p_user
             or r.partner_id = p_user
             or exists (
                    select 1 from public.doubles_flex_responses fr
                     where fr.request_id = r.id
                       and fr.state = 'accepted'
                       and (fr.responder_id = p_user or fr.partner_id = p_user)
                )
           )
    );
$$;

revoke all on function public.doubles_can_rate_flex(uuid, uuid) from public, anon;
grant execute on function public.doubles_can_rate_flex(uuid, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 4. Submit a rating  (REQ-F1)
-- ---------------------------------------------------------------------------
-- Upsert rather than insert-or-fail: a second submission is far more likely to
-- be a retry or a change of mind than an attack, and "you already rated this"
-- is a worse outcome than simply taking the newer answer.

create or replace function public.doubles_rate_match(
    p_stars           smallint,
    p_match_id        uuid default null,
    p_flex_request_id uuid default null,
    p_tags            text[] default '{}',
    p_comment         text default null
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller uuid := auth.uid();
    v_id     uuid;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;

    if (p_match_id is not null)::int + (p_flex_request_id is not null)::int <> 1 then
        raise exception 'Rate exactly one match.' using errcode = 'check_violation';
    end if;

    if p_stars is null or p_stars < 1 or p_stars > 5 then
        raise exception 'Pick a rating from 1 to 5.' using errcode = 'check_violation';
    end if;

    if p_match_id is not null then
        if not public.doubles_can_rate_match(p_match_id, v_caller) then
            raise exception 'You can only rate a match you played once it''s been confirmed.'
                using errcode = '42501';
        end if;

        select id into v_id from public.doubles_match_ratings
         where match_id = p_match_id and rater_id = v_caller and about_player_id is null;
    else
        if not public.doubles_can_rate_flex(p_flex_request_id, v_caller) then
            raise exception 'You can only rate a Flex match you were part of, after it starts.'
                using errcode = '42501';
        end if;

        select id into v_id from public.doubles_match_ratings
         where flex_request_id = p_flex_request_id and rater_id = v_caller
           and about_player_id is null;
    end if;

    if v_id is not null then
        update public.doubles_match_ratings
           set stars = p_stars,
               tags = coalesce(p_tags, '{}'),
               comment = nullif(btrim(coalesce(p_comment, '')), ''),
               updated_at = now()
         where id = v_id;
        return v_id;
    end if;

    insert into public.doubles_match_ratings
        (rater_id, match_id, flex_request_id, stars, tags, comment)
    values (v_caller, p_match_id, p_flex_request_id, p_stars,
            coalesce(p_tags, '{}'),
            nullif(btrim(coalesce(p_comment, '')), ''))
    returning id into v_id;

    return v_id;
end;
$$;

comment on function public.doubles_rate_match(smallint, uuid, uuid, text[], text) is
    'REQ-F1: rate the match experience. Competitive matches once confirmed, Flex requests once filled and started. Upserts, so re-rating replaces. about_player_id (REQ-F2) is never written by this function.';

revoke all on function public.doubles_rate_match(smallint, uuid, uuid, text[], text) from public, anon;
grant execute on function public.doubles_rate_match(smallint, uuid, uuid, text[], text) to authenticated;

-- ---------------------------------------------------------------------------
-- 5. What the caller still owes a rating for
-- ---------------------------------------------------------------------------
-- Drives the prompt. Returns both shapes in one list so a "How was it?" nudge
-- can live anywhere without the client reimplementing eligibility.

create or replace function public.doubles_pending_ratings()
returns table (
    kind            text,        -- 'competitive' | 'flex'
    match_id        uuid,
    flex_request_id uuid,
    played_at       timestamptz,
    title           text
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    with me as (select auth.uid() as id)
    select 'competitive'::text,
           m.id,
           null::uuid,
           coalesce(m.confirmed_at, m.played_at),
           (select string_agg(p.display_name, ' & ' order by p.display_name)
              from public.doubles_team_members tm2
              join public.profiles p on p.id = tm2.player_id
             where tm2.status = 'accepted'
               and tm2.team_id = case
                     when public.doubles_is_team_member(c.challenger_team_id, (select id from me))
                     then c.challenged_team_id else c.challenger_team_id end)
      from public.doubles_matches m
      join public.doubles_challenges c on c.id = m.challenge_id
     where m.status = 'confirmed'
       and public.doubles_can_rate_match(m.id, (select id from me))
       and not exists (
           select 1 from public.doubles_match_ratings r
            where r.match_id = m.id
              and r.rater_id = (select id from me)
              and r.about_player_id is null
       )

    union all

    select 'flex'::text,
           null::uuid,
           r.id,
           r.scheduled_for,
           coalesce(nullif(r.location_name, ''), r.city, 'Flex match')
      from public.doubles_flex_requests r
     where public.doubles_can_rate_flex(r.id, (select id from me))
       and not exists (
           select 1 from public.doubles_match_ratings mr
            where mr.flex_request_id = r.id
              and mr.rater_id = (select id from me)
              and mr.about_player_id is null
       )

    order by 4 desc;
$$;

comment on function public.doubles_pending_ratings() is
    'REQ-F1: occasions the caller played and hasn''t rated, newest first. Competitive matches and filled Flex requests in one list.';

revoke all on function public.doubles_pending_ratings() from public, anon;
grant execute on function public.doubles_pending_ratings() to authenticated;

-- ---------------------------------------------------------------------------
-- 6. Operator summary
-- ---------------------------------------------------------------------------
-- Granted to nobody -- owner access only. See note 4: the point of collecting
-- this is that the operator can read it, not that players can.

create or replace view public.doubles_match_rating_summary as
select
    case when match_id is not null then 'competitive' else 'flex' end as kind,
    date_trunc('week', created_at)                                     as week,
    count(*)                                                           as ratings,
    round(avg(stars), 2)                                               as avg_stars,
    count(*) filter (where stars <= 2)                                 as poor,
    count(*) filter (where 'mismatched_level' = any(tags))             as mismatched_level,
    count(*) filter (where 'started_late'     = any(tags))             as started_late,
    count(*) filter (where 'court_problem'    = any(tags))             as court_problem,
    count(*) filter (where comment is not null)                        as with_comment
  from public.doubles_match_ratings
 where about_player_id is null
 group by 1, 2;

comment on view public.doubles_match_rating_summary is
    'REQ-F1 operator view. Not granted to authenticated -- player-visible aggregates would be REQ-F2 by the back door.';

revoke all on public.doubles_match_rating_summary from public, anon, authenticated;

commit;
