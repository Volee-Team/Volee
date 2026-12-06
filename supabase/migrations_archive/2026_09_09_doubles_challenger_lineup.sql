-- 2026_09_09_doubles_challenger_lineup.sql
--
-- REQ-C3, John 2026-09-09: "The team who sends the challenge should have to
-- select the 2 people that are playing." Until now only the challenged team
-- named a pair (on accept); the challenger_players column existed but was
-- never written, and a 4-player team could send a challenge with nobody
-- committed to playing it.
--
-- Two changes:
--
--   1. doubles_send_challenge takes p_players. Same doubles_check_lineup as
--      accept: a roster of two needs nothing, three or four must name two.
--      The old 7-argument signature is DROPPED, not superseded -- keeping
--      both makes a 7-arg call ambiguous and Postgres refuses it.
--
--   2. doubles_set_lineup lets EITHER team change its pair while the match
--      is still unplayed -- "subs", for when one of the two can't make it.
--      Allowed states: sent (challenger only, the other side hasn't seen it
--      yet), accepted, scheduled, played-but-unreported. Once a score is in,
--      the lineup is history and stays put. The other team is told.

drop function if exists public.doubles_send_challenge(uuid, text, timestamptz, text, double precision, double precision, text);

create or replace function public.doubles_send_challenge(
    p_challenged_team_id uuid,
    p_match_kind         text,
    p_scheduled_for      timestamptz default null,
    p_location_name      text default null,
    p_location_lat       double precision default null,
    p_location_lng       double precision default null,
    p_message            text default null,
    p_players            uuid[] default null
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller     uuid := auth.uid();
    v_my_team    uuid;
    v_ladder     uuid;
    v_them       record;
    v_season     record;
    v_challenge  uuid;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;
    if p_match_kind not in ('competitive', 'flex') then
        raise exception 'Pick either a competitive or a flex match.'
            using errcode = 'check_violation';
    end if;

    select tm.team_id, tm.ladder_id into v_my_team, v_ladder
      from public.doubles_team_members tm
      join public.doubles_teams t on t.id = tm.team_id
     where tm.player_id = v_caller
       and tm.status = 'accepted'
       and t.state = 'confirmed'
       and t.ladder_id = (select ladder_id from public.doubles_teams
                           where id = p_challenged_team_id)
     limit 1;

    if v_my_team is null then
        raise exception 'You are not on a confirmed team in that ladder.'
            using errcode = '42501';
    end if;

    select * into v_them from public.doubles_teams where id = p_challenged_team_id;
    if v_them.id is null or v_them.state <> 'confirmed' then
        raise exception 'That team is not available to challenge.'
            using errcode = 'check_violation';
    end if;
    if v_them.id = v_my_team then
        raise exception 'You cannot challenge your own team.'
            using errcode = 'check_violation';
    end if;

    select s.* into v_season
      from public.doubles_seasons s
      join public.doubles_ladders l on l.season_id = s.id
     where l.id = v_ladder;

    if v_season.state <> 'active' then
        raise exception 'The % season is not currently running.', v_season.name
            using errcode = 'check_violation';
    end if;

    -- REQ-C3: the challenger names its pair. No-op for a two-player roster.
    if p_match_kind = 'competitive' then
        perform public.doubles_check_lineup(v_my_team, p_players);
    end if;

    insert into public.doubles_challenges
        (ladder_id, challenger_team_id, challenged_team_id, match_kind,
         state, message, scheduled_for, location_name, location_lat,
         location_lng, created_by, challenger_players)
    values (v_ladder, v_my_team, p_challenged_team_id, p_match_kind,
            'sent', p_message, p_scheduled_for, p_location_name,
            p_location_lat, p_location_lng, v_caller,
            case when p_match_kind = 'competitive' then p_players end)
    returning id into v_challenge;

    return v_challenge;
end;
$$;

comment on function public.doubles_send_challenge(uuid, text, timestamptz, text, double precision, double precision, text, uuid[]) is
    'REQ-C1/C3: challenge any confirmed team on your ladder, naming the two players you are fielding (rosters of 3-4 must; pairs need not).';

revoke all on function public.doubles_send_challenge(uuid, text, timestamptz, text, double precision, double precision, text, uuid[]) from public, anon;
grant execute on function public.doubles_send_challenge(uuid, text, timestamptz, text, double precision, double precision, text, uuid[]) to authenticated;

-- ---------------------------------------------------------------------------
-- Subs: change who is playing before the match is scored.
-- ---------------------------------------------------------------------------

create or replace function public.doubles_set_lineup(
    p_challenge_id uuid,
    p_players      uuid[]
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller uuid := auth.uid();
    v_c      record;
    v_mine   uuid;
    v_theirs uuid;
    v_names  text;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;

    select * into v_c from public.doubles_challenges where id = p_challenge_id;
    if v_c.id is null then
        raise exception 'That challenge no longer exists.' using errcode = 'check_violation';
    end if;

    if public.doubles_is_team_member(v_c.challenger_team_id, v_caller) then
        v_mine := v_c.challenger_team_id; v_theirs := v_c.challenged_team_id;
    elsif public.doubles_is_team_member(v_c.challenged_team_id, v_caller) then
        v_mine := v_c.challenged_team_id; v_theirs := v_c.challenger_team_id;
    else
        raise exception 'That match does not involve your team.' using errcode = '42501';
    end if;

    if v_c.match_kind <> 'competitive' then
        raise exception 'Flex matches don''t have a fixed lineup.' using errcode = 'check_violation';
    end if;

    -- The challenged team has no lineup to change until it has accepted.
    if v_c.state = 'sent' and v_mine <> v_c.challenger_team_id then
        raise exception 'Accept the challenge first — you''ll pick your pair then.'
            using errcode = 'check_violation';
    end if;
    if v_c.state not in ('sent', 'accepted', 'scheduled', 'played') then
        raise exception 'The lineup can''t change once a score has been reported.'
            using errcode = 'check_violation';
    end if;
    if exists (select 1 from public.doubles_matches where challenge_id = p_challenge_id) then
        raise exception 'The lineup can''t change once a score has been reported.'
            using errcode = 'check_violation';
    end if;

    perform public.doubles_check_lineup(v_mine, p_players);

    if v_mine = v_c.challenger_team_id then
        update public.doubles_challenges
           set challenger_players = p_players, updated_at = now()
         where id = p_challenge_id;
    else
        update public.doubles_challenges
           set challenged_players = p_players, updated_at = now()
         where id = p_challenge_id;
    end if;

    -- Tell the other side who they're now playing, unless nobody has seen
    -- the challenge yet.
    if v_c.state <> 'sent' then
        select string_agg(display_name, ' & ') into v_names
          from public.profiles where id = any (p_players);
        perform public.doubles_notify_team(
            v_theirs, 'challenge_accepted',
            'Lineup changed',
            coalesce(v_names, 'The other team') || ' will be playing your match.',
            jsonb_build_object('type','challenge','challengeId', p_challenge_id));
    end if;
end;
$$;

comment on function public.doubles_set_lineup(uuid, uuid[]) is
    'REQ-C3 subs: either team swaps its pair while the match is unscored. Same validation as send/accept.';

revoke all on function public.doubles_set_lineup(uuid, uuid[]) from public, anon;
grant execute on function public.doubles_set_lineup(uuid, uuid[]) to authenticated;
