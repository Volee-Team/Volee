-- ============================================================================
-- Doubles PRD gaps (John 2026-09-29: "build all the ones not built yet")
-- ============================================================================
--   1. Invites are answered only through doubles_respond_to_invite. A direct
--      table update skipped the expiry check and team settlement.
--   2. REQ-T2 / F13: cancel a registration that hasn't confirmed yet.
--   3. REQ-E2c / E3: "not sure yet" adults. They start provisionally at 3.0
--      with ntrp_source 'pending' (the app treats "has an NTRP" as "is an
--      adult", so a NULL can't be used), are refused by the competitive
--      ladder, can use Flex, and rate themselves later with rate_myself().
--   4. REQ-E12 / X6: Flex alert preferences. No row = alerts as before, so
--      nobody who gets Flex alerts today stops getting them.

begin;

-- ---------------------------------------------------------------------------
-- 1. Answer invites through the RPC only
-- ---------------------------------------------------------------------------
drop policy if exists doubles_team_members_respond_to_own_invite on public.doubles_team_members;

-- ---------------------------------------------------------------------------
-- 2. Cancel a registration before the team is confirmed
-- ---------------------------------------------------------------------------
-- The organiser withdraws the whole team. Anyone else who accepted can step
-- out, and the team then settles the same way it would if they'd declined.
-- A confirmed roster is locked for the season (REQ-T2), so this refuses one.
create or replace function public.doubles_cancel_registration(p_team_id uuid)
returns text
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $$
declare
    v_caller uuid := auth.uid();
    v_team   record;
    v_member record;
    r        record;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;
    select * into v_team from doubles_teams where id = p_team_id for update;
    if v_team.id is null then
        raise exception 'That team doesn''t exist.' using errcode = 'check_violation';
    end if;
    select * into v_member from doubles_team_members
     where team_id = p_team_id and player_id = v_caller and status = 'accepted';
    if v_member.id is null then
        raise exception 'You''re not on that team.' using errcode = '42501';
    end if;
    if v_team.state <> 'pending' then
        raise exception 'Your team is confirmed, so the roster is locked for the season.'
            using errcode = 'check_violation';
    end if;

    if v_team.created_by = v_caller then
        for r in select player_id from doubles_team_members
                  where team_id = p_team_id and status in ('invited', 'accepted')
                    and player_id <> v_caller
        loop
            perform doubles_notify(r.player_id, 'team_dissolved',
                'Registration cancelled',
                coalesce(v_team.name, 'That team') || ' was withdrawn by the organiser. You''re free to register with someone else.',
                jsonb_build_object('type', 'team_dissolved', 'teamId', p_team_id), false);
        end loop;
        update doubles_team_members
           set status = 'expired', responded_at = coalesce(responded_at, now())
         where team_id = p_team_id and status in ('invited', 'accepted');
        update doubles_teams set state = 'dissolved', updated_at = now() where id = p_team_id;
        return 'dissolved';
    end if;

    update doubles_team_members
       set status = 'declined', responded_at = now()
     where id = v_member.id;
    perform doubles_notify(v_team.created_by, 'partner_declined',
        'A player left your registration',
        coalesce((select display_name from profiles where id = v_caller), 'A player') ||
            ' stepped out of ' || coalesce(v_team.name, 'your team') || '.',
        jsonb_build_object('type', 'team', 'teamId', p_team_id), false);
    return coalesce(doubles_settle_team(p_team_id), 'left');
end;
$$;

revoke all on function public.doubles_cancel_registration(uuid) from public, anon;
grant execute on function public.doubles_cancel_registration(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 3. Unrated adults
-- ---------------------------------------------------------------------------
create or replace function public.doubles_partner_eligible(player_a uuid, player_b uuid, p_ladder_id uuid default null::uuid)
returns table(eligible boolean, reason text)
language plpgsql
stable security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
    a record;
    b record;
    v_taken text;
begin
    if player_a = player_b then
        return query select false, 'You cannot partner with yourself.'::text;
        return;
    end if;

    select id, ntrp, ntrp_source, tier, age_group, gender, display_name into a
      from public.profiles where id = player_a;
    select id, ntrp, ntrp_source, tier, age_group, gender, display_name into b
      from public.profiles where id = player_b;

    if a.id is null or b.id is null then
        return query select false, 'One of these players could not be found.'::text;
        return;
    end if;

    -- 🚨 Cross-bracket pairing is never legal.
    if public.doubles_bracket_of(player_a) is distinct from
       public.doubles_bracket_of(player_b) then
        return query select false,
            'Adults and juniors cannot be partners.'::text;
        return;
    end if;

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

    if public.doubles_bracket_of(player_a) = 'adult' then

        -- REQ-E3: unrated players (no NTRP, or "not sure yet") can't join a
        -- competitive ladder until they rate themselves.
        if a.ntrp is null or a.ntrp_source = 'pending' then
            return query select false, format(
                '%s needs to rate themselves before joining a competitive ladder.',
                coalesce(a.display_name, 'This player'))::text;
            return;
        end if;
        if b.ntrp is null or b.ntrp_source = 'pending' then
            return query select false, format(
                '%s hasn''t rated themselves yet, so they can''t join a competitive ladder.',
                coalesce(b.display_name, 'That player'))::text;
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

    return query select false,
        'Junior competitive doubles is not open yet.'::text;
end;
$function$;

-- The caller's own check in doubles_register_team runs before the pairwise
-- loop, so it needs the same "pending counts as unrated" rule. The pairwise
-- loop (above) already covers every partner.
do $$
declare
    v_src text := pg_get_functiondef('public.doubles_register_team(uuid, uuid[], text)'::regprocedure);
    v_old text := 'if v_ladder.bracket = ''adult'' and v_caller_p.ntrp is null then';
    v_new text := 'if v_ladder.bracket = ''adult'' and (v_caller_p.ntrp is null or v_caller_p.ntrp_source = ''pending'') then';
begin
    if position(v_old in v_src) = 0 then
        raise exception 'doubles_register_team changed shape; update this migration';
    end if;
    v_src := replace(v_src, v_old, v_new);
    v_src := replace(v_src, 'select id, ntrp, gender into v_caller_p', 'select id, ntrp, ntrp_source, gender into v_caller_p');
    execute v_src;
end $$;

-- "Not sure yet" -> a real self-rating. Only for players still unrated;
-- everyone else changes NTRP through Settings (sticky until next season).
create or replace function public.rate_myself(p_ntrp numeric)
returns void
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $$
declare
    v_uid uuid := auth.uid();
begin
    if v_uid is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;
    if p_ntrp is null or p_ntrp not in (2.0, 2.5, 3.0, 3.5, 4.0, 4.5, 5.0) then
        raise exception 'Pick your NTRP level.' using errcode = 'check_violation';
    end if;
    update profiles
       set ntrp = p_ntrp,
           ntrp_source = 'self_rated',
           rating = round(p_ntrp * 100)::int,
           updated_at = now()
     where id = v_uid and ntrp_source = 'pending';
    if not found then
        raise exception 'You already have a rating. Change it in Settings.' using errcode = 'check_violation';
    end if;
end;
$$;

revoke all on function public.rate_myself(numeric) from public, anon;
grant execute on function public.rate_myself(numeric) to authenticated;

-- ---------------------------------------------------------------------------
-- 4. Flex alert preferences (REQ-E12, REQ-X6)
-- ---------------------------------------------------------------------------
create table if not exists public.doubles_flex_prefs (
    player_id    uuid primary key references public.profiles(id) on delete cascade,
    alerts_on    boolean not null default true,
    -- Host NTRP levels to hear about. NULL = any level.
    levels       numeric[] check (levels is null or levels <@ array[2.0,2.5,3.0,3.5,4.0,4.5,5.0]::numeric[]),
    -- Kinds of match: Mens / Womens / Mixed. NULL = all.
    match_types  text[] check (match_types is null or match_types <@ array['Mens','Womens','Mixed']),
    -- Distance from the court (or the host, when no court was pinned). NULL = any.
    radius_miles int check (radius_miles is null or radius_miles between 1 and 500),
    -- Days of week, 0 = Sunday. NULL = any day.
    days         int[] check (days is null or days <@ array[0,1,2,3,4,5,6]),
    -- morning (before 12) / afternoon (12-5) / evening (after 5). NULL = any.
    dayparts     text[] check (dayparts is null or dayparts <@ array['morning','afternoon','evening']),
    -- The player's time zone, so "evening" means their evening.
    tz           text not null default 'America/New_York',
    -- REQ-E4: how this player wants to play doubles.
    track        text check (track is null or track in ('competitive','flex','both')),
    updated_at   timestamptz not null default now()
);

alter table public.doubles_flex_prefs enable row level security;
drop policy if exists doubles_flex_prefs_own on public.doubles_flex_prefs;
create policy doubles_flex_prefs_own on public.doubles_flex_prefs
    for all to authenticated
    using (player_id = auth.uid())
    with check (player_id = auth.uid());
grant select, insert, update, delete on public.doubles_flex_prefs to authenticated;

-- Does this player want to hear about this request? No row = yes (today's
-- behaviour). Kept separate so the fan-out and any future "why didn't I get
-- this" check use the same answer.
create or replace function public.doubles_flex_wants(p_player uuid, p_request public.doubles_flex_requests)
returns boolean
language plpgsql
stable security definer
set search_path to 'public', 'pg_temp'
as $$
declare
    pr        record;
    v_host    record;
    v_type    text;
    v_local   timestamp;
    v_hour    int;
    v_part    text;
    v_point   geography;
    v_mine    geography;
begin
    select * into pr from doubles_flex_prefs where player_id = p_player;
    if pr.player_id is null then
        return true;
    end if;
    if not pr.alerts_on then
        return false;
    end if;

    select ntrp, gender into v_host from profiles where id = p_request.created_by;

    if pr.levels is not null and (v_host.ntrp is null or not (v_host.ntrp = any (pr.levels))) then
        return false;
    end if;

    v_type := case when p_request.is_mixed then 'Mixed' else coalesce(v_host.gender, 'Mixed') end;
    if pr.match_types is not null and not (v_type = any (pr.match_types)) then
        return false;
    end if;

    v_local := p_request.scheduled_for at time zone coalesce(nullif(pr.tz, ''), 'America/New_York');
    if pr.days is not null and not (extract(dow from v_local)::int = any (pr.days)) then
        return false;
    end if;
    v_hour := extract(hour from v_local)::int;
    v_part := case when v_hour < 12 then 'morning' when v_hour < 17 then 'afternoon' else 'evening' end;
    if pr.dayparts is not null and not (v_part = any (pr.dayparts)) then
        return false;
    end if;

    if pr.radius_miles is not null then
        if p_request.location_lat is not null and p_request.location_lng is not null then
            v_point := ST_SetSRID(ST_MakePoint(p_request.location_lng, p_request.location_lat), 4326)::geography;
        else
            select location::geography into v_point from player_locations where user_id = p_request.created_by limit 1;
        end if;
        select location::geography into v_mine from player_locations where user_id = p_player limit 1;
        -- Unknown on either side: don't guess, let it through.
        if v_point is not null and v_mine is not null
           and ST_Distance(v_point, v_mine) / 1609.344 > pr.radius_miles then
            return false;
        end if;
    end if;

    return true;
end;
$$;

revoke all on function public.doubles_flex_wants(uuid, public.doubles_flex_requests) from public, anon, authenticated;

create or replace function public.doubles_notify_on_flex_request()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
    v_host  text;
    v_when  text;
    r       record;
    v_sent  int := 0;
    FAN_OUT_CAP constant int := 200;
begin
    select string_agg(display_name, ' & ')
      into v_host
      from public.profiles
     where id = new.created_by or (new.partner_id is not null and id = new.partner_id);

    v_when := to_char(new.scheduled_for, 'Dy DD Mon at HH12:MIam');

    for r in
        select p.id
        from public.profiles p
        where p.id <> new.created_by
          and (new.partner_id is null or p.id <> new.partner_id)
          and coalesce(p.is_managing_parent,false) = false
          -- 🚨 bracket wall, first
          and public.doubles_bracket_of(p.id) = new.bracket
          -- REQ-NF1 / NF2
          and (new.filter_any_level
               or (p.ntrp is not null and p.ntrp = any (new.filter_levels)))
          -- REQ-NF3
          and (new.filter_gender = 'Mixed' or p.gender = new.filter_gender)
          -- blocks, both directions
          and not exists (
              select 1 from public.blocks b
               where (b.blocker_id = p.id and b.blocked_id = new.created_by)
                  or (b.blocker_id = new.created_by and b.blocked_id = p.id))
          -- REQ-E12: the recipient's own alert preferences
          and public.doubles_flex_wants(p.id, new)
        limit FAN_OUT_CAP
    loop
        if public.doubles_notify(
              r.id, 'flex_request',
              case when new.is_mixed then 'Mixed doubles match' else 'Doubles match' end,
              coalesce(v_host,'Someone') || ' is looking for players — ' || v_when || '.',
              jsonb_build_object('type','flex','requestId',new.id),
              true   -- broadcast: subject to the daily ceiling (PRD F6)
           ) is not null
        then
            v_sent := v_sent + 1;
        end if;
    end loop;

    return new;
end;
$function$;

commit;
