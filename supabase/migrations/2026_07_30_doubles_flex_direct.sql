-- 2026_07_30_doubles_flex_direct.sql
--
-- Migration 7: direct Flex challenges (PRD §4.2, REQ-FC1 / REQ-FC2).
--
--   "A player may challenge a specific player and designate the match as Flex.
--    On acceptance, each side selects any partner they wish."     — REQ-FC1
--   "Flex challenges are available both from within the ladder UI and from
--    general player search."                                      — REQ-FC2
--
-- ============================================================================
-- WHY THIS ISN'T doubles_challenges WITH match_kind='flex'
-- ============================================================================
-- That table already exists and already has a 'flex' kind — but it is
-- TEAM-to-TEAM and both sides must be confirmed teams on the same ladder in an
-- active season. REQ-FP4 opens Flex to "all players, including those not
-- enrolled in any ladder", so the existing table can't carry this: most of the
-- people who should be able to use it have no team at all.
--
-- The shapes differ in three more ways that matter:
--
--   * the unit is a PLAYER, not a team;
--   * partners are chosen AFTER acceptance, and either side may change theirs
--     right up to the match (REQ-FP2 — a different partner every time);
--   * there is NO SKILL BAND. §6's own worked example pairs a 4.5 with a 2.5
--     and calls it legal in Flex while illegal on the ladder. Applying
--     doubles_partner_eligible here would be wrong.
--
-- ============================================================================
-- WHAT IS STILL ENFORCED
-- ============================================================================
--   * 🚨 the 18+/U18 wall, on the challenge AND on every partner slot;
--   * blocks in both directions;
--   * no challenging yourself, and no duplicate live challenge to the same
--     person.
-- Nothing about ratings, ladders, teams or seasons — by design.

begin;

create table if not exists public.doubles_flex_challenges (
    id             uuid primary key default gen_random_uuid(),

    from_player    uuid not null references public.profiles(id) on delete cascade,
    to_player      uuid not null references public.profiles(id) on delete cascade,

    -- REQ-FC1: each side's partner, chosen after acceptance. NULL means
    -- "not picked yet", which is a normal state right up until the match.
    from_partner   uuid references public.profiles(id) on delete set null,
    to_partner     uuid references public.profiles(id) on delete set null,

    -- 🚨 Snapshotted from the challenger, same as doubles_flex_requests, so a
    -- later profile edit can't move a live challenge across the wall.
    bracket        text not null check (bracket in ('adult','junior')),

    scheduled_for  timestamptz,
    duration_minutes integer check (duration_minutes is null or duration_minutes between 15 and 480),
    location_name  text,
    location_lat   double precision,
    location_lng   double precision,
    message        text,

    state          text not null default 'sent'
                       check (state in ('sent','accepted','declined','expired','cancelled')),

    -- REQ-NF4's label, derived once all four are known. Same rule as the open
    -- requests: unknown gender resolves to NOT mixed rather than guessing.
    is_mixed       boolean not null default false,

    created_at     timestamptz not null default now(),
    responded_at   timestamptz,
    updated_at     timestamptz not null default now(),

    constraint doubles_flex_challenges_not_self check (from_player <> to_player)
);

comment on table public.doubles_flex_challenges is
    'REQ-FC1: player-to-player Flex challenge. No skill band, no ladder or team requirement (REQ-FP4/FP2); partners are chosen after acceptance and may change.';

-- One live challenge between a given pair at a time — a second is just noise.
create unique index if not exists doubles_flex_challenges_one_live
    on public.doubles_flex_challenges (least(from_player,to_player), greatest(from_player,to_player))
    where state in ('sent','accepted');

create index if not exists doubles_flex_challenges_to_idx
    on public.doubles_flex_challenges (to_player, state);
create index if not exists doubles_flex_challenges_from_idx
    on public.doubles_flex_challenges (from_player, state);

-- ---------------------------------------------------------------------------
-- Derived fields: bracket + the mixed label
-- ---------------------------------------------------------------------------

create or replace function public.doubles_flex_challenge_derive()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    g1 text; g2 text; g3 text; g4 text;
    genders text[];
begin
    new.bracket := public.doubles_bracket_of(new.from_player);
    if new.bracket is null then
        raise exception 'Could not determine your age group — please complete your profile.'
            using errcode = 'check_violation';
    end if;

    -- 🚨 Every participant must be in the challenger's bracket.
    if public.doubles_bracket_of(new.to_player) is distinct from new.bracket
       or (new.from_partner is not null
           and public.doubles_bracket_of(new.from_partner) is distinct from new.bracket)
       or (new.to_partner is not null
           and public.doubles_bracket_of(new.to_partner) is distinct from new.bracket)
    then
        raise exception 'Adults and juniors cannot play together.'
            using errcode = 'check_violation';
    end if;

    -- REQ-NF4: only meaningful once all four are known.
    if new.from_partner is null or new.to_partner is null then
        new.is_mixed := false;
    else
        select gender into g1 from public.profiles where id = new.from_player;
        select gender into g2 from public.profiles where id = new.to_player;
        select gender into g3 from public.profiles where id = new.from_partner;
        select gender into g4 from public.profiles where id = new.to_partner;
        if g1 is null or g2 is null or g3 is null or g4 is null then
            new.is_mixed := false;                    -- PRD F9: never guess
        else
            genders := array[g1,g2,g3,g4];
            new.is_mixed := exists (
                select 1 from unnest(genders) x where x <> genders[1]);
        end if;
    end if;

    new.updated_at := now();
    return new;
end;
$$;

drop trigger if exists doubles_flex_challenge_derive_trg on public.doubles_flex_challenges;
create trigger doubles_flex_challenge_derive_trg
    before insert or update of from_player, to_player, from_partner, to_partner
    on public.doubles_flex_challenges
    for each row execute function public.doubles_flex_challenge_derive();

-- ---------------------------------------------------------------------------
-- Send  (REQ-FC1, REQ-FC2)
-- ---------------------------------------------------------------------------
-- Deliberately takes a PLAYER id, so the same RPC serves both entry points the
-- spec asks for: the ladder UI and general player search.

create or replace function public.doubles_flex_challenge_player(
    p_to_player       uuid,
    p_scheduled_for   timestamptz default null,
    p_duration_minutes integer default 90,
    p_location_name   text default null,
    p_location_lat    double precision default null,
    p_location_lng    double precision default null,
    p_message         text default null,
    p_my_partner      uuid default null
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
    if p_to_player = v_caller then
        raise exception 'You can''t challenge yourself.' using errcode = 'check_violation';
    end if;
    if not exists (select 1 from public.profiles where id = p_to_player) then
        raise exception 'That player could not be found.' using errcode = 'check_violation';
    end if;

    -- Blocks, both directions.
    if exists (select 1 from public.blocks b
                where (b.blocker_id = v_caller and b.blocked_id = p_to_player)
                   or (b.blocker_id = p_to_player and b.blocked_id = v_caller)) then
        raise exception 'You can''t challenge this player.' using errcode = '42501';
    end if;

    if exists (select 1 from public.doubles_flex_challenges
                where state in ('sent','accepted')
                  and ((from_player = v_caller and to_player = p_to_player)
                    or (from_player = p_to_player and to_player = v_caller))) then
        raise exception 'You already have a match going with this player.'
            using errcode = 'unique_violation';
    end if;

    -- NOTE: no rating check. Flex has no skill band (§6 worked example).
    insert into public.doubles_flex_challenges
        (from_player, to_player, from_partner, bracket, scheduled_for,
         duration_minutes, location_name, location_lat, location_lng, message)
    values (v_caller, p_to_player, p_my_partner, 'adult',   -- bracket set by trigger
            p_scheduled_for, p_duration_minutes,
            p_location_name, p_location_lat, p_location_lng, p_message)
    returning id into v_id;

    return v_id;
end;
$$;

revoke all on function public.doubles_flex_challenge_player(uuid, timestamptz, integer, text, double precision, double precision, text, uuid) from public, anon;
grant execute on function public.doubles_flex_challenge_player(uuid, timestamptz, integer, text, double precision, double precision, text, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Respond
-- ---------------------------------------------------------------------------

create or replace function public.doubles_flex_challenge_respond(
    p_challenge_id uuid,
    p_accept       boolean,
    p_my_partner   uuid default null
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller uuid := auth.uid();
    v_c      record;
begin
    select * into v_c from public.doubles_flex_challenges where id = p_challenge_id;
    if v_c.id is null then
        raise exception 'That match no longer exists.' using errcode = 'check_violation';
    end if;
    if v_c.to_player <> v_caller then
        raise exception 'Only the player who was challenged can answer.'
            using errcode = '42501';
    end if;
    if v_c.state <> 'sent' then
        raise exception 'You''ve already answered this.' using errcode = 'check_violation';
    end if;

    update public.doubles_flex_challenges
       set state = case when p_accept then 'accepted' else 'declined' end,
           to_partner = coalesce(p_my_partner, to_partner),
           responded_at = now(), updated_at = now()
     where id = p_challenge_id;

    return case when p_accept then 'accepted' else 'declined' end;
end;
$$;

revoke all on function public.doubles_flex_challenge_respond(uuid, boolean, uuid) from public, anon;
grant execute on function public.doubles_flex_challenge_respond(uuid, boolean, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Pick / change your partner  (REQ-FC1, REQ-FP2)
-- ---------------------------------------------------------------------------
-- Either side, any time before the match. REQ-FP2 is explicit that Flex means
-- a different partner every time, so this is editable rather than locked the
-- way a ladder roster is (REQ-T2).

create or replace function public.doubles_flex_challenge_set_partner(
    p_challenge_id uuid,
    p_partner      uuid
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller uuid := auth.uid();
    v_c      record;
begin
    select * into v_c from public.doubles_flex_challenges where id = p_challenge_id;
    if v_c.id is null then
        raise exception 'That match no longer exists.' using errcode = 'check_violation';
    end if;
    if v_c.state not in ('sent','accepted') then
        raise exception 'That match is no longer open.' using errcode = 'check_violation';
    end if;
    if p_partner is not null and p_partner in (v_c.from_player, v_c.to_player) then
        raise exception 'That player is already in this match.' using errcode = 'check_violation';
    end if;

    if v_caller = v_c.from_player then
        update public.doubles_flex_challenges
           set from_partner = p_partner, updated_at = now() where id = p_challenge_id;
    elsif v_caller = v_c.to_player then
        update public.doubles_flex_challenges
           set to_partner = p_partner, updated_at = now() where id = p_challenge_id;
    else
        raise exception 'You''re not in this match.' using errcode = '42501';
    end if;

    return 'ok';
end;
$$;

revoke all on function public.doubles_flex_challenge_set_partner(uuid, uuid) from public, anon;
grant execute on function public.doubles_flex_challenge_set_partner(uuid, uuid) to authenticated;

create or replace function public.doubles_flex_challenge_cancel(p_challenge_id uuid)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare v_caller uuid := auth.uid();
begin
    update public.doubles_flex_challenges
       set state = 'cancelled', updated_at = now()
     where id = p_challenge_id
       and state in ('sent','accepted')
       and (from_player = v_caller or to_player = v_caller);
    if not found then
        raise exception 'That match isn''t yours, or it''s already closed.'
            using errcode = '42501';
    end if;
    return 'cancelled';
end;
$$;

revoke all on function public.doubles_flex_challenge_cancel(uuid) from public, anon;
grant execute on function public.doubles_flex_challenge_cancel(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Read
-- ---------------------------------------------------------------------------

create or replace function public.doubles_flex_challenges_mine()
returns table (
    id             uuid,
    from_player    uuid,
    from_name      text,
    to_player      uuid,
    to_name        text,
    from_partner   uuid,
    from_partner_name text,
    to_partner     uuid,
    to_partner_name   text,
    scheduled_for  timestamptz,
    location_name  text,
    message        text,
    state          text,
    is_mixed       boolean,
    i_am_challenger boolean,
    created_at     timestamptz
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select c.id,
           c.from_player, fp.display_name,
           c.to_player,   tp.display_name,
           c.from_partner, fpp.display_name,
           c.to_partner,   tpp.display_name,
           c.scheduled_for, c.location_name, c.message, c.state, c.is_mixed,
           (c.from_player = auth.uid()),
           c.created_at
    from public.doubles_flex_challenges c
    join public.profiles fp  on fp.id  = c.from_player
    join public.profiles tp  on tp.id  = c.to_player
    left join public.profiles fpp on fpp.id = c.from_partner
    left join public.profiles tpp on tpp.id = c.to_partner
    where (c.from_player = auth.uid() or c.to_player = auth.uid())
      and c.state in ('sent','accepted')
    order by c.created_at desc;
$$;

revoke all on function public.doubles_flex_challenges_mine() from public, anon;
grant execute on function public.doubles_flex_challenges_mine() to authenticated;

-- ---------------------------------------------------------------------------
-- Notifications
-- ---------------------------------------------------------------------------

create or replace function public.doubles_notify_on_flex_challenge()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare v_who text;
begin
    if tg_op = 'INSERT' then
        select display_name into v_who from public.profiles where id = new.from_player;
        perform public.doubles_notify(
            new.to_player, 'flex_request', 'Doubles match invite',
            coalesce(v_who,'Someone') || ' wants to play doubles with you.',
            jsonb_build_object('type','flex_challenge','challengeId',new.id));
        return new;
    end if;

    if old.state = 'sent' and new.state in ('accepted','declined') then
        select display_name into v_who from public.profiles where id = new.to_player;
        perform public.doubles_notify(
            new.from_player,
            case when new.state='accepted' then 'flex_filled' else 'flex_response' end,
            case when new.state='accepted' then 'You''re on' else 'Match declined' end,
            coalesce(v_who,'They') ||
              case when new.state='accepted' then ' is in. Pick your partners.'
                   else ' can''t make it.' end,
            jsonb_build_object('type','flex_challenge','challengeId',new.id));
    end if;
    return new;
end;
$$;

drop trigger if exists doubles_notify_on_flex_challenge_trg on public.doubles_flex_challenges;
create trigger doubles_notify_on_flex_challenge_trg
    after insert or update of state on public.doubles_flex_challenges
    for each row execute function public.doubles_notify_on_flex_challenge();

-- ---------------------------------------------------------------------------
-- RLS
-- ---------------------------------------------------------------------------

alter table public.doubles_flex_challenges enable row level security;

drop policy if exists doubles_flex_challenges_select_involved on public.doubles_flex_challenges;
create policy doubles_flex_challenges_select_involved
    on public.doubles_flex_challenges
    for select
    to authenticated
    using (
        from_player = auth.uid() or to_player = auth.uid()
        or from_partner = auth.uid() or to_partner = auth.uid()
    );

revoke insert, update, delete on public.doubles_flex_challenges from authenticated, anon;

commit;
