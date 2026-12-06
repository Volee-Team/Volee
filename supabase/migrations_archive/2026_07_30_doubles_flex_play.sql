-- 2026_07_30_doubles_flex_play.sql
--
-- Migration 5: Flex Play (PRD §4).
--
-- The social half of doubles: find a court and four people, with no scores, no
-- standings and no ranking impact (REQ-FP1). Deliberately separate tables from
-- the competitive ladder rather than a flag on it, because almost nothing is
-- shared — Flex has no teams, no season, no roster lock, and lets you play
-- with a different partner every time (REQ-FP2).
--
-- ============================================================================
-- 🚨 THE BRACKET WALL IS THE FIRST DESIGN CONSTRAINT HERE, NOT A FILTER
-- ============================================================================
-- REQ-FP4: "Flex Play is available to all players, including those not
-- enrolled in any ladder." Juniors are players. Combined with REQ-NF2's "Any
-- Level" broadcast, a naive reading of the spec has an adult's open request
-- landing in a 12-year-old's notifications.
--
-- The spec never mentions age at all — its filters are skill and gender only.
-- So the wall is added here as a structural property:
--
--   * every request stores the creator's bracket at insert time;
--   * the feed function filters on it before any other predicate;
--   * RLS enforces it again, so a direct PostgREST call can't bypass the
--     function.
--
-- This makes Flex the widest-reach surface in the product AND keeps 18+ and
-- U18 completely separated, which is the CLAUDE.md hard rule.
--
-- ============================================================================
-- ADDITIONS BEYOND THE SPEC (deliberate — see the deviations doc)
-- ============================================================================
--   * MAX_OPEN_REQUESTS per player. PRD F6 rates notification fatigue as a
--     High risk and lists rate-limiting as the mitigation; without any cap a
--     handful of power users make Flex feel like spam and everyone mutes it,
--     killing the feature's core loop. Three open at once is a starting point,
--     not a researched number.
--   * Blocks honoured in both directions on the feed. The spec doesn't mention
--     blocks, but surfacing someone you blocked as a potential partner is a
--     safety failure rather than a ranking bug.
--   * `filled_at` and a no-show marker, so REQ-FP5's "fill rate, median
--     time-to-fill, no-shows" are actually computable rather than merely
--     promised.

begin;

-- ---------------------------------------------------------------------------
-- 1. Open match requests  (REQ-OM1, REQ-NF1..NF4)
-- ---------------------------------------------------------------------------

create table if not exists public.doubles_flex_requests (
    id               uuid primary key default gen_random_uuid(),

    created_by       uuid not null references public.profiles(id) on delete cascade,
    -- The poster may already have a partner (REQ-OM1 "a player or pair").
    partner_id       uuid references public.profiles(id) on delete set null,

    -- 🚨 Snapshotted at insert so the feed never has to re-derive it, and so a
    -- profile edit can't silently move an existing request across the wall.
    bracket          text not null check (bracket in ('adult', 'junior')),

    scheduled_for    timestamptz not null,
    duration_minutes integer check (duration_minutes is null or duration_minutes between 15 and 480),

    location_name    text,
    location_lat     double precision,
    location_lng     double precision,
    city             text,

    -- REQ-NF1 / REQ-NF2. `any_level` short-circuits the array.
    filter_any_level boolean not null default false,
    filter_levels    numeric(2,1)[] not null default '{}',

    -- REQ-NF3: who should hear about this.
    filter_gender    text not null default 'Both'
                         check (filter_gender in ('Mens', 'Womens', 'Both')),

    -- REQ-NF4: SYSTEM-DERIVED, never user-set. Maintained by the trigger
    -- below. PRD F9 flags that this misfires on null/non-binary gender, so it
    -- resolves to false rather than guessing when either side is unknown.
    is_mixed         boolean not null default false,

    -- REQ-OM3: first-to-fill unless the requester wants to approve.
    approval_mode    text not null default 'first_to_fill'
                         check (approval_mode in ('first_to_fill', 'manual')),

    state            text not null default 'open'
                         check (state in ('open', 'filled', 'cancelled', 'expired')),

    -- REQ-FP5 analytics: time-to-fill is filled_at - created_at.
    filled_at        timestamptz,

    created_at       timestamptz not null default now(),
    updated_at       timestamptz not null default now(),

    constraint doubles_flex_requests_partner_not_self
        check (partner_id is null or partner_id <> created_by),
    -- An "Any Level" request has no explicit levels, and a levels-filtered
    -- request must actually name at least one.
    constraint doubles_flex_requests_levels_shape
        check (filter_any_level or cardinality(filter_levels) > 0)
);

comment on table public.doubles_flex_requests is
    'REQ-OM1: an open invitation to play social doubles. No scores, no standings (REQ-FP1). `bracket` is snapshotted so the 18+/U18 wall cannot be crossed by a later profile edit.';

create index if not exists doubles_flex_requests_feed_idx
    on public.doubles_flex_requests (bracket, state, scheduled_for);
create index if not exists doubles_flex_requests_creator_idx
    on public.doubles_flex_requests (created_by, state);

-- ---------------------------------------------------------------------------
-- 2. Responses  (REQ-OM3, REQ-FP5)
-- ---------------------------------------------------------------------------

create table if not exists public.doubles_flex_responses (
    id             uuid primary key default gen_random_uuid(),
    request_id     uuid not null references public.doubles_flex_requests(id) on delete cascade,

    responder_id   uuid not null references public.profiles(id) on delete cascade,
    -- REQ-FC1 / REQ-FP2: each side brings whoever they like, every time.
    partner_id     uuid references public.profiles(id) on delete set null,

    state          text not null default 'interested'
                       check (state in ('interested', 'accepted', 'declined', 'withdrawn')),

    -- REQ-FP5: no-show tracking. PRD F10 notes that with no scores there is
    -- otherwise zero accountability, so this is the only signal available.
    no_show        boolean not null default false,

    created_at     timestamptz not null default now(),
    responded_at   timestamptz,

    constraint doubles_flex_responses_one_per_player unique (request_id, responder_id),
    constraint doubles_flex_responses_partner_not_self
        check (partner_id is null or partner_id <> responder_id)
);

comment on table public.doubles_flex_responses is
    'REQ-OM3: players offering to fill the other side. First accepted response fills the request unless approval_mode = manual.';

create index if not exists doubles_flex_responses_request_idx
    on public.doubles_flex_responses (request_id, state);
create index if not exists doubles_flex_responses_player_idx
    on public.doubles_flex_responses (responder_id, state);

-- ---------------------------------------------------------------------------
-- 3. Mixed-doubles derivation  (REQ-NF4)
-- ---------------------------------------------------------------------------
-- "If the requesting pair is one man and one woman, the request is
-- automatically labeled Mixed Doubles. This label is system-derived, not
-- user-set." Hence a trigger rather than a client-supplied column.
--
-- PRD F9: gender is nullable and there is no non-binary value, so a pair with
-- an unknown gender resolves to NOT mixed. Guessing would produce a wrong
-- public label on someone else's behalf, which is worse than omitting it.

create or replace function public.doubles_flex_set_derived()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    g_creator text;
    g_partner text;
begin
    -- Bracket always follows the CREATOR, and is set here rather than trusted
    -- from the client.
    new.bracket := public.doubles_bracket_of(new.created_by);
    if new.bracket is null then
        raise exception 'Could not determine your age group — please complete your profile.'
            using errcode = 'check_violation';
    end if;

    if new.partner_id is null then
        new.is_mixed := false;
        return new;
    end if;

    -- 🚨 A Flex pair may not cross the wall either.
    if public.doubles_bracket_of(new.partner_id) is distinct from new.bracket then
        raise exception 'Adults and juniors cannot play together.'
            using errcode = 'check_violation';
    end if;

    select gender into g_creator from public.profiles where id = new.created_by;
    select gender into g_partner from public.profiles where id = new.partner_id;

    new.is_mixed := (
        g_creator is not null and g_partner is not null
        and g_creator <> g_partner
    );

    return new;
end;
$$;

drop trigger if exists doubles_flex_set_derived_trg on public.doubles_flex_requests;
create trigger doubles_flex_set_derived_trg
    before insert or update of created_by, partner_id
    on public.doubles_flex_requests
    for each row execute function public.doubles_flex_set_derived();

-- ---------------------------------------------------------------------------
-- 4. Create a request  (REQ-OM1, REQ-NF1..NF4, PRD F6)
-- ---------------------------------------------------------------------------

create or replace function public.doubles_flex_create_request(
    p_scheduled_for    timestamptz,
    p_partner_id       uuid default null,
    p_duration_minutes integer default 90,
    p_location_name    text default null,
    p_location_lat     double precision default null,
    p_location_lng     double precision default null,
    p_any_level        boolean default false,
    p_levels           numeric[] default '{}',
    p_gender           text default 'Both',
    p_approval_mode    text default 'first_to_fill'
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller uuid := auth.uid();
    v_open   int;
    v_city   text;
    v_id     uuid;
    MAX_OPEN constant int := 3;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;
    if p_scheduled_for <= now() then
        raise exception 'Pick a time in the future.' using errcode = 'check_violation';
    end if;

    -- Naming no levels means "anyone" (REQ-NF2), so normalise rather than
    -- rejecting. Without this the simplest possible call — just a date —
    -- violates the levels_shape constraint, which is a trap for every caller.
    if not coalesce(p_any_level, false)
       and cardinality(coalesce(p_levels, '{}')) = 0 then
        p_any_level := true;
    end if;

    -- PRD F6 mitigation. Without a cap, a few power users turn Flex into spam
    -- and everyone mutes notifications, which kills the feature's core loop.
    select count(*) into v_open
      from public.doubles_flex_requests
     where created_by = v_caller and state = 'open';
    if v_open >= MAX_OPEN then
        raise exception
            'You already have % open match requests. Cancel one before posting another.',
            MAX_OPEN
            using errcode = 'check_violation';
    end if;

    select city into v_city from public.profiles where id = v_caller;

    insert into public.doubles_flex_requests
        (created_by, partner_id, bracket, scheduled_for, duration_minutes,
         location_name, location_lat, location_lng, city,
         filter_any_level, filter_levels, filter_gender, approval_mode)
    values
        (v_caller, p_partner_id, 'adult',   -- overwritten by the trigger
         p_scheduled_for, p_duration_minutes,
         p_location_name, p_location_lat, p_location_lng, v_city,
         p_any_level, coalesce(p_levels, '{}')::numeric(2,1)[],
         p_gender, p_approval_mode)
    returning id into v_id;

    return v_id;
end;
$$;

comment on function public.doubles_flex_create_request is
    'REQ-OM1/NF1-NF4: post an open Flex request. Bracket and the mixed-doubles label are derived server-side; capped at 3 open requests per player (PRD F6).';

revoke all on function public.doubles_flex_create_request(timestamptz, uuid, integer, text, double precision, double precision, boolean, numeric[], text, text) from public, anon;
grant execute on function public.doubles_flex_create_request(timestamptz, uuid, integer, text, double precision, double precision, boolean, numeric[], text, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 5. The feed  (REQ-OM2, REQ-NF1..NF3, REQ-FP4)
-- ---------------------------------------------------------------------------
-- "The system notifies eligible players per the requester's filters." There is
-- no push infrastructure wired to this yet, so eligibility is expressed as a
-- FEED the client pulls. When notifications land, they should target exactly
-- this predicate — which is why it lives in one function rather than in a
-- client-side query that would then need duplicating in the sender.
--
-- REQ-FP4: open to everyone, INCLUDING players on no ladder. So there is
-- deliberately no ladder/team/season requirement anywhere below — the only
-- hard gates are the bracket wall and blocks.

create or replace function public.doubles_flex_feed(p_limit int default 50)
returns table (
    id               uuid,
    created_by       uuid,
    creator_name     text,
    partner_id       uuid,
    partner_name     text,
    scheduled_for    timestamptz,
    duration_minutes integer,
    location_name    text,
    city             text,
    is_mixed         boolean,
    filter_any_level boolean,
    filter_levels    numeric(2,1)[],
    filter_gender    text,
    approval_mode    text,
    response_count   integer,
    i_responded      boolean
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    with me as (
        select p.id, p.ntrp, p.gender, p.city
        from public.profiles p where p.id = auth.uid()
    )
    select
        r.id, r.created_by,
        cp.display_name,
        r.partner_id,
        pp.display_name,
        r.scheduled_for, r.duration_minutes,
        r.location_name, r.city,
        r.is_mixed,
        r.filter_any_level, r.filter_levels, r.filter_gender, r.approval_mode,
        (select count(*)::int from public.doubles_flex_responses x
          where x.request_id = r.id and x.state in ('interested','accepted')),
        exists (select 1 from public.doubles_flex_responses x
                 where x.request_id = r.id and x.responder_id = (select id from me))
    from public.doubles_flex_requests r
    join public.profiles cp on cp.id = r.created_by
    left join public.profiles pp on pp.id = r.partner_id
    cross join me
    where
        r.state = 'open'
        and r.scheduled_for > now()
        -- Neither side of the posting pair is looking for this match: the
        -- creator obviously isn't, and the named partner is already ON it.
        -- Missing the partner check surfaced their own request back to them
        -- as an opportunity to respond to.
        and r.created_by <> me.id
        and (r.partner_id is null or r.partner_id <> me.id)

        -- 🚨 Bracket wall, applied before anything else.
        and r.bracket = public.doubles_bracket_of(me.id)

        -- REQ-NF1 / NF2: the requester's skill filter, matched against the
        -- viewer. An unrated viewer only sees "Any Level" requests, which is
        -- the correct reading of REQ-FP4 (Flex is open to unrated players) —
        -- they simply can't match a specific band.
        and (
            r.filter_any_level
            or (me.ntrp is not null and me.ntrp = any (r.filter_levels))
        )

        -- REQ-NF3: gender filter.
        and (
            r.filter_gender = 'Both'
            or me.gender = r.filter_gender
        )

        -- Blocks, both directions.
        and not exists (
            select 1 from public.blocks b
             where (b.blocker_id = me.id and b.blocked_id = r.created_by)
                or (b.blocker_id = r.created_by and b.blocked_id = me.id)
        )
    order by r.scheduled_for asc
    limit greatest(1, least(coalesce(p_limit, 50), 100));
$$;

comment on function public.doubles_flex_feed(int) is
    'REQ-OM2: requests this player is eligible for. Bracket wall first, then the requester''s skill/gender filters, then blocks. No ladder membership required (REQ-FP4).';

revoke all on function public.doubles_flex_feed(int) from public, anon;
grant execute on function public.doubles_flex_feed(int) to authenticated;

-- ---------------------------------------------------------------------------
-- 6. Respond to a request  (REQ-OM3)
-- ---------------------------------------------------------------------------
-- "First-to-fill wins unless the requester enables manual approval."

create or replace function public.doubles_flex_respond(
    p_request_id uuid,
    p_partner_id uuid default null
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller uuid := auth.uid();
    v_req    record;
    v_state  text;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;

    select * into v_req from public.doubles_flex_requests where id = p_request_id;
    if v_req.id is null then
        raise exception 'That match request no longer exists.' using errcode = 'check_violation';
    end if;
    if v_req.state <> 'open' then
        raise exception 'That match has already been filled.' using errcode = 'check_violation';
    end if;
    if v_req.created_by = v_caller then
        raise exception 'That''s your own request.' using errcode = 'check_violation';
    end if;

    -- 🚨 Wall again — a request id learned some other way still can't be
    -- answered across brackets.
    if v_req.bracket is distinct from public.doubles_bracket_of(v_caller) then
        raise exception 'That match isn''t open to you.' using errcode = '42501';
    end if;

    if p_partner_id is not null
       and public.doubles_bracket_of(p_partner_id) is distinct from v_req.bracket then
        raise exception 'Adults and juniors cannot play together.'
            using errcode = 'check_violation';
    end if;

    -- REQ-OM3: first-to-fill accepts immediately; manual waits for approval.
    v_state := case when v_req.approval_mode = 'first_to_fill'
                    then 'accepted' else 'interested' end;

    insert into public.doubles_flex_responses
        (request_id, responder_id, partner_id, state, responded_at)
    values (p_request_id, v_caller, p_partner_id, v_state,
            case when v_state = 'accepted' then now() else null end)
    on conflict (request_id, responder_id)
    do update set state = excluded.state,
                  partner_id = excluded.partner_id,
                  responded_at = excluded.responded_at;

    if v_state = 'accepted' then
        update public.doubles_flex_requests
           set state = 'filled', filled_at = now(), updated_at = now()
         where id = p_request_id and state = 'open';
        return 'filled';
    end if;

    return 'interested';
end;
$$;

comment on function public.doubles_flex_respond(uuid, uuid) is
    'REQ-OM3: offer to fill a Flex request. first_to_fill accepts and closes it immediately; manual leaves it pending the requester''s approval.';

revoke all on function public.doubles_flex_respond(uuid, uuid) from public, anon;
grant execute on function public.doubles_flex_respond(uuid, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 7. Approve a response (manual mode) / cancel a request
-- ---------------------------------------------------------------------------

create or replace function public.doubles_flex_approve(p_response_id uuid)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller uuid := auth.uid();
    v_resp   record;
    v_req    record;
begin
    select * into v_resp from public.doubles_flex_responses where id = p_response_id;
    if v_resp.id is null then
        raise exception 'That response no longer exists.' using errcode = 'check_violation';
    end if;

    select * into v_req from public.doubles_flex_requests where id = v_resp.request_id;
    if v_req.created_by <> v_caller then
        raise exception 'Only the person who posted this can approve responses.'
            using errcode = '42501';
    end if;
    if v_req.state <> 'open' then
        raise exception 'That match has already been filled.' using errcode = 'check_violation';
    end if;

    update public.doubles_flex_responses
       set state = 'accepted', responded_at = now() where id = p_response_id;
    update public.doubles_flex_requests
       set state = 'filled', filled_at = now(), updated_at = now()
     where id = v_req.id;

    -- Everyone else who offered is declined, so nobody is left hanging.
    update public.doubles_flex_responses
       set state = 'declined', responded_at = now()
     where request_id = v_req.id and id <> p_response_id and state = 'interested';

    return 'filled';
end;
$$;

revoke all on function public.doubles_flex_approve(uuid) from public, anon;
grant execute on function public.doubles_flex_approve(uuid) to authenticated;

create or replace function public.doubles_flex_cancel(p_request_id uuid)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare v_caller uuid := auth.uid();
begin
    update public.doubles_flex_requests
       set state = 'cancelled', updated_at = now()
     where id = p_request_id
       and created_by = v_caller
       and state in ('open', 'filled');
    if not found then
        raise exception 'That request isn''t yours, or it''s already closed.'
            using errcode = '42501';
    end if;
    return 'cancelled';
end;
$$;

revoke all on function public.doubles_flex_cancel(uuid) from public, anon;
grant execute on function public.doubles_flex_cancel(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 8. RLS
-- ---------------------------------------------------------------------------
-- Reads go through doubles_flex_feed for the browse case, but a player must
-- also be able to see their OWN requests and the responses on them. These
-- policies cover that directly, still bracket-gated so a raw PostgREST call
-- cannot walk the table across the wall.

alter table public.doubles_flex_requests  enable row level security;
alter table public.doubles_flex_responses enable row level security;

-- `create policy` has no IF NOT EXISTS, so drop first — otherwise re-running
-- this migration (e.g. after editing the feed function above) aborts here.
drop policy if exists doubles_flex_requests_select_same_bracket on public.doubles_flex_requests;
drop policy if exists doubles_flex_responses_select_involved   on public.doubles_flex_responses;

create policy doubles_flex_requests_select_same_bracket
    on public.doubles_flex_requests
    for select
    to authenticated
    using (
        created_by = auth.uid()
        or partner_id = auth.uid()
        or bracket = public.doubles_bracket_of(auth.uid())
    );

create policy doubles_flex_responses_select_involved
    on public.doubles_flex_responses
    for select
    to authenticated
    using (
        responder_id = auth.uid()
        or partner_id = auth.uid()
        or exists (
            select 1 from public.doubles_flex_requests r
             where r.id = doubles_flex_responses.request_id
               and (r.created_by = auth.uid() or r.partner_id = auth.uid())
        )
    );

revoke insert, update, delete on public.doubles_flex_requests  from authenticated, anon;
revoke insert, update, delete on public.doubles_flex_responses from authenticated, anon;

commit;
