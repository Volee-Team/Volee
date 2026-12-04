-- 2026_07_30_doubles_write_rpcs.sql
--
-- Migration 3 of the doubles build: the write path.
--
-- Migrations 1 and 2 created the schema and REVOKED all direct client
-- INSERT/UPDATE/DELETE on every doubles table. That was deliberate: these
-- rules (registration windows, skill bands, gender eligibility, roster locks,
-- both-teams score confirmation) cannot be expressed as RLS predicates, and a
-- client that can write rows directly can violate every one of them. So every
-- mutation goes through a SECURITY DEFINER function here, and the client's
-- only capability is to call them.
--
-- All functions:
--   * act as auth.uid() -- never take an actor id as a parameter, so a caller
--     cannot act on someone else's behalf;
--   * pin search_path;
--   * are revoked from public/anon and granted only to authenticated;
--   * raise a user-facing message on rejection (the client surfaces these
--     directly, so they are written to be read by a player, not a developer).
--
-- ============================================================================
-- ASSUMPTIONS FLAGGED FOR PRODUCT
-- ============================================================================
--   * REQ-K2 says "partners must be within +/-0.5 of each other" but the team
--     may hold 2-4 players (REQ-T1). Whether the band applies to every pair or
--     only to the two primaries is unstated. This enforces it across EVERY
--     pair -- the strict reading, which fails closed. If alternates are meant
--     to be exempt, relax it in doubles_register_team.
--   * REQ-C3 ("competitive matches require both teams to field their assigned
--     season partners") is a match-DAY fact that no database can observe. It
--     is not enforced here; it belongs in the reporting UI, which should ask
--     who actually played.
--   * REQ-R5 says unconfirmed registrations expire at registration close.
--     There is no cron doing that yet -- doubles_respond_to_invite refuses
--     late acceptances, so an expired invite is inert rather than swept. A
--     sweeper job can come with the notification work.
--
-- Additive only.

begin;

-- ---------------------------------------------------------------------------
-- 0. Membership helper
-- ---------------------------------------------------------------------------

create or replace function public.doubles_is_team_member(p_team_id uuid, p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1 from public.doubles_team_members
         where team_id = p_team_id
           and player_id = p_user
           and status = 'accepted'
    );
$$;

comment on function public.doubles_is_team_member(uuid, uuid) is
    'True if the user is an ACCEPTED member of the team. REQ-T1: any member may act for the team.';

revoke all on function public.doubles_is_team_member(uuid, uuid) from public, anon;
grant execute on function public.doubles_is_team_member(uuid, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 1. Register a team  (REQ-R1, R2, R5, E3, E5..E11, K2, K3, T1, T4, T5)
-- ---------------------------------------------------------------------------
-- Creates a PENDING team with the caller accepted and every named partner
-- invited. The team only becomes 'confirmed' (and its roster locked) once
-- enough invitees accept -- see doubles_respond_to_invite.

create or replace function public.doubles_register_team(
    p_ladder_id   uuid,
    p_partner_ids uuid[],
    p_team_name   text default null
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller     uuid := auth.uid();
    v_ladder     record;
    v_season     record;
    v_caller_p   record;
    v_team_id    uuid;
    v_partner    uuid;
    v_all        uuid[];
    i            int;
    j            int;
    v_ok         boolean;
    v_reason     text;
    v_ntrp       numeric;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;

    if p_partner_ids is null or array_length(p_partner_ids, 1) is null then
        raise exception 'Pick at least one partner to register a team.'
            using errcode = 'check_violation';
    end if;

    -- REQ-T1: 2-4 players total = caller + 1..3 partners.
    if array_length(p_partner_ids, 1) > 3 then
        raise exception 'A team can have at most 4 players (REQ-T1).'
            using errcode = 'check_violation';
    end if;

    select * into v_ladder from public.doubles_ladders where id = p_ladder_id;
    if v_ladder.id is null then
        raise exception 'That ladder does not exist.' using errcode = 'check_violation';
    end if;

    -- 🚨 Bracket wall. Belt-and-braces with the RLS read policy: a caller who
    -- somehow learned a ladder id from the other bracket still cannot join it.
    if v_ladder.bracket is distinct from public.doubles_bracket_of(v_caller) then
        raise exception 'That ladder is not open to you.' using errcode = '42501';
    end if;

    select * into v_season from public.doubles_seasons where id = v_ladder.season_id;

    -- REQ-R1 / REQ-R2: registration and the 7-day late window only.
    if v_season.state not in ('registration_open', 'late_registration') then
        raise exception
            'Registration for % is closed. We''ll let you know when the next season opens.',
            v_season.name
            using errcode = 'check_violation';
    end if;

    select id, ntrp, gender into v_caller_p
      from public.profiles where id = v_caller;

    -- REQ-E10 / REQ-T5: gender eligibility, checked at ladder selection.
    if v_caller_p.gender is null then
        raise exception 'Add your ladder to your profile before registering.'
            using errcode = 'check_violation';
    end if;
    if v_caller_p.gender <> v_ladder.gender then
        raise exception 'That is the % ladder — you can only register for the % ladder.',
            v_ladder.gender, v_caller_p.gender
            using errcode = 'check_violation';
    end if;

    -- REQ-E3: unrated players cannot register for the competitive ladder.
    if v_ladder.bracket = 'adult' and v_caller_p.ntrp is null then
        raise exception 'You need an NTRP rating to join a competitive ladder. Complete self-rating first.'
            using errcode = 'check_violation';
    end if;

    -- REQ-T4: one team per ladder per season.
    if exists (
        select 1 from public.doubles_team_members
         where ladder_id = p_ladder_id
           and player_id = v_caller
           and status in ('invited', 'accepted')
    ) then
        raise exception 'You are already on a team in this ladder for this season.'
            using errcode = 'unique_violation';
    end if;

    v_all := array_prepend(v_caller, p_partner_ids);

    -- REQ-E9 / REQ-K2 / REQ-K3: validate the skill band at INVITE time, not
    -- just at submit, so nobody wastes an invite. Every pair is checked --
    -- see the assumptions note in this file's header.
    for i in 1 .. array_length(v_all, 1) loop
        for j in i + 1 .. array_length(v_all, 1) loop
            select eligible, reason into v_ok, v_reason
              from public.doubles_partner_eligible(v_all[i], v_all[j]);
            if not coalesce(v_ok, false) then
                raise exception '%', v_reason using errcode = 'check_violation';
            end if;
        end loop;
    end loop;

    -- Each partner must also be free for this ladder (REQ-T4).
    foreach v_partner in array p_partner_ids loop
        if exists (
            select 1 from public.doubles_team_members
             where ladder_id = p_ladder_id
               and player_id = v_partner
               and status in ('invited', 'accepted')
        ) then
            raise exception 'One of those players is already on a team in this ladder.'
                using errcode = 'unique_violation';
        end if;
    end loop;

    insert into public.doubles_teams (ladder_id, name, created_by, state)
    values (p_ladder_id, p_team_name, v_caller, 'pending')
    returning id into v_team_id;

    -- Caller joins accepted. skill_value is SNAPSHOTTED here (REQ-T2) so a
    -- later rating change cannot retroactively void a legal pairing.
    select ntrp into v_ntrp from public.profiles where id = v_caller;
    insert into public.doubles_team_members
        (team_id, ladder_id, player_id, role, skill_system, skill_value, status, responded_at)
    values (v_team_id, p_ladder_id, v_caller, 'primary', 'ntrp', v_ntrp, 'accepted', now());

    -- REQ-K4 anchors the team rating on TWO primaries, so the first partner is
    -- primary and any beyond that are alternates.
    for i in 1 .. array_length(p_partner_ids, 1) loop
        select ntrp into v_ntrp from public.profiles where id = p_partner_ids[i];
        insert into public.doubles_team_members
            (team_id, ladder_id, player_id, role, skill_system, skill_value, status)
        values (v_team_id, p_ladder_id, p_partner_ids[i],
                case when i = 1 then 'primary' else 'alternate' end,
                'ntrp', v_ntrp, 'invited');
    end loop;

    return v_team_id;
end;
$$;

comment on function public.doubles_register_team(uuid, uuid[], text) is
    'REQ-E5..E11: create a pending team, caller accepted, partners invited. Validates window, gender, rating, skill band and one-team-per-ladder.';

revoke all on function public.doubles_register_team(uuid, uuid[], text) from public, anon;
grant execute on function public.doubles_register_team(uuid, uuid[], text) to authenticated;

-- ---------------------------------------------------------------------------
-- 2. Respond to a partner invite  (REQ-E7, REQ-E8, REQ-T1)
-- ---------------------------------------------------------------------------
-- Registration is incomplete until the invitee accepts. Once at least two
-- members have accepted, the team is confirmed and the roster locks (REQ-T2).

create or replace function public.doubles_respond_to_invite(
    p_team_id uuid,
    p_accept  boolean
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller   uuid := auth.uid();
    v_member   record;
    v_team     record;
    v_season   record;
    v_accepted int;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;

    select * into v_member
      from public.doubles_team_members
     where team_id = p_team_id and player_id = v_caller;

    if v_member.id is null then
        raise exception 'You have no invitation to that team.' using errcode = '42501';
    end if;
    if v_member.status <> 'invited' then
        raise exception 'You have already responded to that invitation.'
            using errcode = 'check_violation';
    end if;

    select * into v_team from public.doubles_teams where id = p_team_id;
    select s.* into v_season
      from public.doubles_seasons s
      join public.doubles_ladders l on l.season_id = s.id
     where l.id = v_team.ladder_id;

    -- REQ-E8: invitations expire at the close of late registration.
    if v_season.state not in ('registration_open', 'late_registration') then
        update public.doubles_team_members
           set status = 'expired', responded_at = now()
         where id = v_member.id;
        raise exception 'That invitation has expired — registration for % is closed.',
            v_season.name
            using errcode = 'check_violation';
    end if;

    if not p_accept then
        update public.doubles_team_members
           set status = 'declined', responded_at = now()
         where id = v_member.id;
        return 'declined';
    end if;

    update public.doubles_team_members
       set status = 'accepted', responded_at = now()
     where id = v_member.id;

    select count(*) into v_accepted
      from public.doubles_team_members
     where team_id = p_team_id and status = 'accepted';

    -- REQ-T1 minimum of 2. Confirming locks the roster (REQ-T2), so any
    -- outstanding invites to a 3rd/4th player must be resolved first --
    -- otherwise the lock trigger would strand them as permanently 'invited'.
    if v_accepted >= 2
       and not exists (
           select 1 from public.doubles_team_members
            where team_id = p_team_id and status = 'invited'
       )
    then
        update public.doubles_teams
           set state = 'confirmed', confirmed_at = now(), updated_at = now()
         where id = p_team_id and state = 'pending';
        return 'accepted_team_confirmed';
    end if;

    return 'accepted';
end;
$$;

comment on function public.doubles_respond_to_invite(uuid, boolean) is
    'REQ-E7/E8: accept or decline a partner invite. Confirms the team (locking the roster) once >=2 accepted and no invites remain outstanding.';

revoke all on function public.doubles_respond_to_invite(uuid, boolean) from public, anon;
grant execute on function public.doubles_respond_to_invite(uuid, boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- 3. Send a challenge  (REQ-C1, REQ-C2)
-- ---------------------------------------------------------------------------

create or replace function public.doubles_send_challenge(
    p_challenged_team_id uuid,
    p_match_kind         text default 'competitive',
    p_scheduled_for      timestamptz default null,
    p_location_name      text default null,
    p_location_lat       double precision default null,
    p_location_lng       double precision default null,
    p_message            text default null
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

    select * into v_season
      from public.doubles_seasons s
      join public.doubles_ladders l on l.season_id = s.id
     where l.id = v_ladder;

    if v_season.state <> 'active' then
        raise exception 'The % season is not currently running.', v_season.name
            using errcode = 'check_violation';
    end if;

    -- REQ-C1: no positional restriction. Any team may challenge any other.
    insert into public.doubles_challenges
        (ladder_id, challenger_team_id, challenged_team_id, match_kind,
         state, message, scheduled_for, location_name, location_lat,
         location_lng, created_by)
    values (v_ladder, v_my_team, p_challenged_team_id, p_match_kind,
            'sent', p_message, p_scheduled_for, p_location_name,
            p_location_lat, p_location_lng, v_caller)
    returning id into v_challenge;

    return v_challenge;
end;
$$;

comment on function public.doubles_send_challenge(uuid, text, timestamptz, text, double precision, double precision, text) is
    'REQ-C1/C2: challenge any confirmed team on your ladder, choosing competitive or flex. No positional restriction by design.';

revoke all on function public.doubles_send_challenge(uuid, text, timestamptz, text, double precision, double precision, text) from public, anon;
grant execute on function public.doubles_send_challenge(uuid, text, timestamptz, text, double precision, double precision, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 4. Respond to a challenge  (REQ-C4, REQ-T1)
-- ---------------------------------------------------------------------------

create or replace function public.doubles_respond_to_challenge(
    p_challenge_id uuid,
    p_action       text          -- 'accept' | 'decline' | 'schedule' | 'cancel'
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller uuid := auth.uid();
    v_c      record;
    v_mine   boolean;
    v_theirs boolean;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;

    select * into v_c from public.doubles_challenges where id = p_challenge_id;
    if v_c.id is null then
        raise exception 'That challenge no longer exists.' using errcode = 'check_violation';
    end if;

    -- REQ-T1: any member of the team may act for it.
    v_mine   := public.doubles_is_team_member(v_c.challenger_team_id, v_caller);
    v_theirs := public.doubles_is_team_member(v_c.challenged_team_id, v_caller);

    if not (v_mine or v_theirs) then
        raise exception 'That challenge does not involve your team.' using errcode = '42501';
    end if;

    if p_action in ('accept', 'decline') then
        if not v_theirs then
            raise exception 'Only the challenged team can accept or decline.'
                using errcode = '42501';
        end if;
        if v_c.state <> 'sent' then
            raise exception 'That challenge has already been answered.'
                using errcode = 'check_violation';
        end if;

        update public.doubles_challenges
           set state = case when p_action = 'accept' then 'accepted' else 'declined' end,
               responded_by = v_caller, responded_at = now(), updated_at = now()
         where id = p_challenge_id;
        return p_action || 'ed';

    elsif p_action = 'cancel' then
        if not v_mine then
            raise exception 'Only the challenging team can cancel.' using errcode = '42501';
        end if;
        if v_c.state not in ('sent', 'accepted', 'scheduled') then
            raise exception 'That challenge can no longer be cancelled.'
                using errcode = 'check_violation';
        end if;

        update public.doubles_challenges
           set state = 'cancelled', updated_at = now()
         where id = p_challenge_id;
        return 'cancelled';

    elsif p_action = 'schedule' then
        if v_c.state <> 'accepted' then
            raise exception 'Both teams need to agree to the match first.'
                using errcode = 'check_violation';
        end if;
        update public.doubles_challenges
           set state = 'scheduled', updated_at = now()
         where id = p_challenge_id;
        return 'scheduled';
    end if;

    raise exception 'Unknown action "%".', p_action using errcode = 'check_violation';
end;
$$;

comment on function public.doubles_respond_to_challenge(uuid, text) is
    'REQ-C4 state transitions. Any accepted member of the relevant team may act (REQ-T1).';

revoke all on function public.doubles_respond_to_challenge(uuid, text) from public, anon;
grant execute on function public.doubles_respond_to_challenge(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 5. Report a score  (REQ-C5, REQ-M1, REQ-M2, REQ-M3)
-- ---------------------------------------------------------------------------
-- p_sets is a JSON array, one object per set, challenger's games first:
--   [{"challenger_games":6,"challenged_games":4},
--    {"challenger_games":3,"challenged_games":6},
--    {"challenger_games":10,"challenged_games":8,"is_match_tiebreak":true}]
-- Omit p_sets entirely for a default (no-show/withdrawal), in which case
-- p_default_reason and p_defaulting_team_id are required.

create or replace function public.doubles_report_score(
    p_challenge_id       uuid,
    p_sets               jsonb default null,
    p_default_reason     text  default null,
    p_defaulting_team_id uuid  default null
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller     uuid := auth.uid();
    v_c          record;
    v_match      uuid;
    v_set        jsonb;
    v_n          int := 0;
    v_cg         int;
    v_dg         int;
    v_challenger_sets int := 0;
    v_challenged_sets int := 0;
    v_winner     uuid;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;

    select * into v_c from public.doubles_challenges where id = p_challenge_id;
    if v_c.id is null then
        raise exception 'That challenge no longer exists.' using errcode = 'check_violation';
    end if;

    if not (public.doubles_is_team_member(v_c.challenger_team_id, v_caller)
         or public.doubles_is_team_member(v_c.challenged_team_id, v_caller)) then
        raise exception 'That match does not involve your team.' using errcode = '42501';
    end if;

    -- REQ-FP1: flex matches are never scored and never touch standings.
    if v_c.match_kind = 'flex' then
        raise exception 'Flex matches do not need a score.'
            using errcode = 'check_violation';
    end if;

    if v_c.state not in ('accepted', 'scheduled', 'played') then
        raise exception 'That match is not ready to be scored.'
            using errcode = 'check_violation';
    end if;

    if exists (select 1 from public.doubles_matches where challenge_id = p_challenge_id) then
        raise exception 'A score has already been reported for this match.'
            using errcode = 'unique_violation';
    end if;

    -- ---- Default path (REQ-M2) -------------------------------------------
    if p_default_reason is not null then
        if p_defaulting_team_id not in (v_c.challenger_team_id, v_c.challenged_team_id) then
            raise exception 'The defaulting team must be one of the two teams.'
                using errcode = 'check_violation';
        end if;
        v_winner := case when p_defaulting_team_id = v_c.challenger_team_id
                         then v_c.challenged_team_id else v_c.challenger_team_id end;

        insert into public.doubles_matches
            (challenge_id, ladder_id, winner_team_id, status,
             default_reason, defaulting_team_id, reported_by, reported_at)
        values (p_challenge_id, v_c.ladder_id, v_winner, 'pending_confirm',
                p_default_reason, p_defaulting_team_id, v_caller, now())
        returning id into v_match;

        update public.doubles_challenges
           set state = 'reported', updated_at = now() where id = p_challenge_id;
        return v_match;
    end if;

    -- ---- Scored path (REQ-M1, REQ-M3) ------------------------------------
    if p_sets is null or jsonb_array_length(p_sets) = 0 then
        raise exception 'Enter the set scores.' using errcode = 'check_violation';
    end if;
    if jsonb_array_length(p_sets) > 3 then
        raise exception 'A match is at most 3 sets (REQ-M1).' using errcode = 'check_violation';
    end if;

    insert into public.doubles_matches
        (challenge_id, ladder_id, status, reported_by, reported_at)
    values (p_challenge_id, v_c.ladder_id, 'pending_confirm', v_caller, now())
    returning id into v_match;

    for v_set in select * from jsonb_array_elements(p_sets) loop
        v_n := v_n + 1;
        v_cg := (v_set ->> 'challenger_games')::int;
        v_dg := (v_set ->> 'challenged_games')::int;

        if v_cg is null or v_dg is null then
            raise exception 'Set % is missing a score.', v_n using errcode = 'check_violation';
        end if;

        insert into public.doubles_match_sets
            (match_id, set_number, challenger_games, challenged_games,
             challenger_tiebreak, challenged_tiebreak, is_match_tiebreak)
        values (v_match, v_n, v_cg, v_dg,
                (v_set ->> 'challenger_tiebreak')::int,
                (v_set ->> 'challenged_tiebreak')::int,
                coalesce((v_set ->> 'is_match_tiebreak')::boolean, false));

        if v_cg > v_dg then v_challenger_sets := v_challenger_sets + 1;
                       else v_challenged_sets := v_challenged_sets + 1; end if;
    end loop;

    if v_challenger_sets = v_challenged_sets then
        raise exception 'A match cannot end level — check the set scores.'
            using errcode = 'check_violation';
    end if;

    v_winner := case when v_challenger_sets > v_challenged_sets
                     then v_c.challenger_team_id else v_c.challenged_team_id end;

    update public.doubles_matches set winner_team_id = v_winner where id = v_match;
    update public.doubles_challenges
       set state = 'reported', updated_at = now() where id = p_challenge_id;

    return v_match;
end;
$$;

comment on function public.doubles_report_score(uuid, jsonb, text, uuid) is
    'REQ-M1/M2/M3: report a doubles result. Winner is DERIVED from the set rows, never taken from the caller. Defaults record no sets (PRD Q6).';

revoke all on function public.doubles_report_score(uuid, jsonb, text, uuid) from public, anon;
grant execute on function public.doubles_report_score(uuid, jsonb, text, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 6. Confirm or dispute a reported score  (REQ-C5)
-- ---------------------------------------------------------------------------
-- Only the team that did NOT report may confirm -- otherwise "both teams
-- confirm" is satisfiable by one team acting twice.
--
-- NOTE: a dispute currently has nowhere to go. There is no admin console in
-- this product, so 'disputed' parks the match out of standings and waits.
-- See PRD Q-F; deliberately not inventing an adjudication mechanism.

create or replace function public.doubles_settle_score(
    p_match_id uuid,
    p_confirm  boolean
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller uuid := auth.uid();
    v_m      record;
    v_c      record;
    v_reporter_side uuid;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;

    select * into v_m from public.doubles_matches where id = p_match_id;
    if v_m.id is null then
        raise exception 'That match no longer exists.' using errcode = 'check_violation';
    end if;
    if v_m.status <> 'pending_confirm' then
        raise exception 'That score has already been settled.' using errcode = 'check_violation';
    end if;

    select * into v_c from public.doubles_challenges where id = v_m.challenge_id;

    v_reporter_side := case
        when public.doubles_is_team_member(v_c.challenger_team_id, v_m.reported_by)
            then v_c.challenger_team_id
        else v_c.challenged_team_id
    end;

    -- The confirming player must be on the OTHER team.
    if not public.doubles_is_team_member(
            case when v_reporter_side = v_c.challenger_team_id
                 then v_c.challenged_team_id else v_c.challenger_team_id end,
            v_caller) then
        raise exception 'The other team has to confirm this score.' using errcode = '42501';
    end if;

    if p_confirm then
        update public.doubles_matches
           set status = 'confirmed', confirmed_by = v_caller, confirmed_at = now()
         where id = p_match_id;
        update public.doubles_challenges
           set state = 'confirmed', updated_at = now() where id = v_m.challenge_id;
        return 'confirmed';
    end if;

    update public.doubles_matches
       set status = 'disputed', disputed_at = now() where id = p_match_id;
    return 'disputed';
end;
$$;

comment on function public.doubles_settle_score(uuid, boolean) is
    'REQ-C5: the non-reporting team confirms or disputes. Disputed matches park out of standings; no adjudication path exists yet (PRD Q-F).';

revoke all on function public.doubles_settle_score(uuid, boolean) from public, anon;
grant execute on function public.doubles_settle_score(uuid, boolean) to authenticated;

commit;
