-- 2026_07_30_doubles_registration_settlement.sql
--
-- Fixes the dead end documented in docs/doubles-spec-deviations.md §5.1: a
-- doubles team that never reaches 'confirmed' locks everyone on it out of the
-- season with no way out.
--
-- ============================================================================
-- THE BUG
-- ============================================================================
-- doubles_respond_to_invite confirms a team only when ">=2 accepted AND no
-- invites outstanding". Until then the team is 'pending', and 'pending' is a
-- trap: it is absent from doubles_standings, doubles_send_challenge refuses it
-- ("You are not on a confirmed team in that ladder"), there is no cancel RPC,
-- and every accepted/invited row still occupies its owner's REQ-T4 slot via
-- doubles_team_members_one_team_per_ladder. Three verified ways in:
--
--   1. every invited partner declines a 3-4 player team  -> organiser stuck
--   2. a PAIR's single partner declines                  -> organiser stuck
--   3. anyone simply never answers   -> organiser AND everyone who accepted
--
-- (3) is the one that matters, and it needs nobody to do anything wrong:
-- REQ-E8 expiry ran on READ inside doubles_respond_to_invite, so an invitee
-- who never opened the app never expired; nothing swept it (cron.job held only
-- auto_accept_stale_scores and weekly_activity_decay); and the invitee may
-- never have been told at all, because notifications are in-app only until
-- send-push is deployed.
--
-- ============================================================================
-- THE FIX, AND THE DECISIONS INSIDE IT
-- ============================================================================
--
-- 1. SETTLEMENT IS ONE FUNCTION. doubles_settle_team decides pending ->
--    confirmed | dissolved, and every caller goes through it: the invite RPC
--    (so paths 1 and 2 resolve on the last answer, instantly) and the sweep
--    (so path 3 resolves at the close of registration). Two implementations
--    of "is this team viable yet" would drift.
--
-- 2. A TEAM WITH >=2 ACCEPTED CONFIRMS WITHOUT THE SILENT MEMBER.
--    (John, 2026-08-07.) REQ-T1's minimum is 2, so a team that has two real
--    players is a legal team. Dissolving it would punish the people who
--    answered for the one who didn't. The silent invite expires and they are
--    simply not on the team.
--
-- 3. CONFIRMING PROMOTES AN ALTERNATE IF EXPIRY LEFT FEWER THAN TWO PRIMARIES.
--    REQ-K4 anchors the team's rating on the two primaries. If the silent
--    member WAS the primary partner, confirming without promoting would leave
--    a team whose rating is one player's -- so an accepted alternate is
--    promoted, oldest invite first. Legal: the roster lock only blocks INSERT
--    and DELETE, and this runs while the team is still pending anyway.
--
-- 4. DISSOLVED IS A STATE, NOT A DELETE. Deleting a pending team is permitted
--    and would leave no debris, but it also leaves no trace: a player asking
--    "I registered, why am I not on a team?" would have nothing to look at.
--    The reader surface is small -- doubles_standings already filters to
--    state in ('confirmed','withdrawn') and every play path requires
--    'confirmed' -- so the state costs little and explains a lot.
--
-- 5. REGISTRATION NOW ACTUALLY CLOSES ON ITS STATED DATE.
--    The sweep needs a trigger point, and season STATE alone isn't one: a
--    season left in 'registration_open' past late_registration_ends_on would
--    strand teams indefinitely. But keying the sweep on the DATE while the
--    RPCs keyed on STATE would race -- the sweep expiring an invite the accept
--    path still considered live. So both now go through one predicate,
--    doubles_season_accepts_registrations, which requires state AND date.
--    This is a real behaviour change: a season sitting in 'registration_open'
--    past its own close date no longer accepts registrations. That is what the
--    date is for, and the refusal text already reads "Registration for X is
--    closed."
--
-- 6. team_confirmed WAS AN ALLOWED NOTIFICATION KIND THAT NOTHING EVER SENT.
--    The client even has an icon for it. Only whoever tapped last learned the
--    team was set; the rest of the roster got nothing. Settlement sends it.
--
-- Idempotent throughout: settling a settled team is a no-op, and the sweep can
-- run every hour forever without doing anything until a season closes.

begin;

-- ---------------------------------------------------------------------------
-- 0. New states and notification kinds
-- ---------------------------------------------------------------------------

alter table public.doubles_teams
    drop constraint if exists doubles_teams_state_check;
alter table public.doubles_teams
    add constraint doubles_teams_state_check
    check (state in (
        'pending',        -- awaiting partner acceptance (REQ-E7)
        'confirmed',      -- roster locked, in the ladder
        'withdrawn',      -- hardship withdrawal (PRD F1)
        'disqualified',   -- admin action (REQ-SB3)
        'dissolved'       -- never reached two accepted members; see note 4
    ));

comment on table public.doubles_teams is
    'A season team of 2-4 players (REQ-T1). Record and ranking attach here, not to individuals (REQ-T3). A team that never reached two accepted members ends up ''dissolved'' rather than pending forever.';

alter table public.doubles_notifications
    drop constraint if exists doubles_notifications_kind_check;
alter table public.doubles_notifications
    add constraint doubles_notifications_kind_check
    check (kind in (
        'partner_invite',       -- REQ-E7
        'partner_accepted',
        'partner_declined',
        'team_confirmed',
        'team_dissolved',       -- registration closed without a viable team
        'invite_expired',       -- you never answered and registration closed
        'challenge_received',   -- REQ-C4
        'challenge_accepted',
        'challenge_declined',
        'score_reported',       -- REQ-C5, needs your confirmation
        'score_confirmed',
        'score_disputed',
        'flex_request',         -- REQ-OM2 broadcast
        'flex_response',
        'flex_filled',
        'season_reg_open',      -- REQ-R3 drip
        'season_reg_midpoint',
        'season_reg_closing',
        'season_reg_closed'
    ));

-- ---------------------------------------------------------------------------
-- 1. One registration-window predicate  (REQ-R1, REQ-R2, REQ-E8)
-- ---------------------------------------------------------------------------
-- See note 5. Every window check -- registering, answering an invite, and the
-- sweep's decision that a season is done -- reads this, so they cannot
-- disagree about whether an invite is still live.

create or replace function public.doubles_season_accepts_registrations(p_season uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select exists (
        select 1 from public.doubles_seasons s
         where s.id = p_season
           and s.state in ('registration_open', 'late_registration')
           and current_date <= s.late_registration_ends_on
    );
$$;

comment on function public.doubles_season_accepts_registrations(uuid) is
    'REQ-R1/R2/E8: true while a season still takes registrations -- state AND the late-registration close date. Single source of truth so the accept path and the settlement sweep cannot disagree.';

revoke all on function public.doubles_season_accepts_registrations(uuid) from public, anon;
grant execute on function public.doubles_season_accepts_registrations(uuid) to authenticated;

-- Convenience: the season behind a ladder, for callers that only have a team.
create or replace function public.doubles_season_of_team(p_team uuid)
returns uuid
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select l.season_id
      from public.doubles_teams t
      join public.doubles_ladders l on l.id = t.ladder_id
     where t.id = p_team;
$$;

revoke all on function public.doubles_season_of_team(uuid) from public, anon;
grant execute on function public.doubles_season_of_team(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 2. Settle one team  (REQ-T1, REQ-T2, REQ-K4)
-- ---------------------------------------------------------------------------
-- pending -> confirmed | dissolved, or left alone. The ONLY place that
-- decision is made. Returns the resulting state.
--
-- Refuses to act while an invite is still outstanding: a team with an
-- unanswered invite is legitimately waiting, not stuck. The sweep expires
-- those first and then calls this.

create or replace function public.doubles_settle_team(p_team_id uuid)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_team      record;
    v_accepted  int;
    v_primaries int;
    v_ladder    record;
begin
    select * into v_team from public.doubles_teams where id = p_team_id for update;
    if v_team.id is null then
        return null;
    end if;
    if v_team.state <> 'pending' then
        return v_team.state;       -- already settled; idempotent
    end if;

    -- Still waiting on someone: not this function's business yet.
    if exists (
        select 1 from public.doubles_team_members
         where team_id = p_team_id and status = 'invited'
    ) then
        return 'pending';
    end if;

    select count(*) into v_accepted
      from public.doubles_team_members
     where team_id = p_team_id and status = 'accepted';

    if v_accepted >= 2 then
        -- REQ-K4 wants two primaries. Expiry may have taken the primary
        -- partner, so promote accepted alternates, oldest invite first.
        select count(*) into v_primaries
          from public.doubles_team_members
         where team_id = p_team_id and status = 'accepted' and role = 'primary';

        if v_primaries < 2 then
            update public.doubles_team_members
               set role = 'primary'
             where id in (
                 select id from public.doubles_team_members
                  where team_id = p_team_id
                    and status = 'accepted'
                    and role = 'alternate'
                  order by invited_at, id
                  limit (2 - v_primaries)
             );
        end if;

        update public.doubles_teams
           set state = 'confirmed', confirmed_at = now(), updated_at = now()
         where id = p_team_id;

        -- See note 6: nothing ever sent this, so only whoever answered last
        -- found out the team was set.
        select l.gender, l.region into v_ladder
          from public.doubles_ladders l where l.id = v_team.ladder_id;

        perform public.doubles_notify_team(
            p_team_id,
            'team_confirmed',
            'Your team is set',
            coalesce(v_team.name, 'Your team') || ' is confirmed for the ' ||
                coalesce(v_ladder.gender, '') || ' ladder. Your roster is locked for the season.',
            jsonb_build_object('type', 'team_confirmed', 'teamId', p_team_id)
        );

        return 'confirmed';
    end if;

    -- Fewer than two accepted, and nobody left to answer. Free every slot --
    -- this is the whole point: an 'accepted' row on a dead team is what was
    -- locking the organiser out of the season.
    update public.doubles_team_members
       set status = 'expired',
           responded_at = coalesce(responded_at, now())
     where team_id = p_team_id
       and status in ('invited', 'accepted');

    update public.doubles_teams
       set state = 'dissolved', updated_at = now()
     where id = p_team_id;

    perform public.doubles_notify(
        v_team.created_by,
        'team_dissolved',
        'Registration didn''t go through',
        coalesce(v_team.name, 'Your team') ||
            ' didn''t get enough players, so it wasn''t entered. You''re free to register with someone else.',
        jsonb_build_object('type', 'team_dissolved', 'teamId', p_team_id)
    );

    return 'dissolved';
end;
$$;

comment on function public.doubles_settle_team(uuid) is
    'Single decision point for pending -> confirmed | dissolved. Confirms on >=2 accepted (promoting an alternate if expiry left fewer than two primaries, REQ-K4); otherwise dissolves and frees every REQ-T4 slot. Idempotent.';

revoke all on function public.doubles_settle_team(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. Answering an invite now settles through the same function
-- ---------------------------------------------------------------------------
-- Paths 1 and 2 resolve the moment the last person answers, so an organiser
-- whose partner declines can go straight back and pick someone else instead of
-- being stuck until the sweep runs.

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
    v_outcome  text;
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

    -- REQ-E8: invitations expire at the close of late registration. Same
    -- predicate the sweep uses (note 5), so an invite can't be live here and
    -- expired there.
    if not public.doubles_season_accepts_registrations(v_season.id) then
        update public.doubles_team_members
           set status = 'expired', responded_at = now()
         where id = v_member.id;
        -- Answering late can be the event that leaves the team unviable, so
        -- settle before returning rather than leaving it for the sweep.
        perform public.doubles_settle_team(p_team_id);
        raise exception 'That invitation has expired — registration for % is closed.',
            v_season.name
            using errcode = 'check_violation';
    end if;

    update public.doubles_team_members
       set status = case when p_accept then 'accepted' else 'declined' end,
           responded_at = now()
     where id = v_member.id;

    -- REQ-T1 minimum of 2, and confirming locks the roster (REQ-T2), so this
    -- only fires once every outstanding invite has been answered.
    v_outcome := public.doubles_settle_team(p_team_id);

    if not p_accept then
        return case when v_outcome = 'dissolved' then 'declined_team_dissolved'
                    else 'declined' end;
    end if;
    return case when v_outcome = 'confirmed' then 'accepted_team_confirmed'
                else 'accepted' end;
end;
$$;

comment on function public.doubles_respond_to_invite(uuid, boolean) is
    'REQ-E7/E8: accept or decline a partner invite, then settle the team through doubles_settle_team. Returns declined | declined_team_dissolved | accepted | accepted_team_confirmed.';

revoke all on function public.doubles_respond_to_invite(uuid, boolean) from public, anon;
grant execute on function public.doubles_respond_to_invite(uuid, boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- 4. Registration reads the same predicate
-- ---------------------------------------------------------------------------
-- Only the window check changes; everything else is the 2026_07_30 original.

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

    -- 🚨 Bracket wall. Belt-and-braces with the RLS read policy.
    if v_ladder.bracket is distinct from public.doubles_bracket_of(v_caller) then
        raise exception 'That ladder is not open to you.' using errcode = '42501';
    end if;

    select * into v_season from public.doubles_seasons where id = v_ladder.season_id;

    -- REQ-R1 / REQ-R2: registration and the 7-day late window only. Shared
    -- predicate (note 5) -- state AND date.
    if not public.doubles_season_accepts_registrations(v_season.id) then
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

    -- REQ-E9 / REQ-K2 / REQ-K3: every pair, at invite time.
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

    -- Caller joins accepted. skill_value is SNAPSHOTTED here (REQ-T2).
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
    'REQ-E5..E11: create a pending team, caller accepted, partners invited. Validates window (state AND close date), gender, rating, skill band and one-team-per-ladder.';

revoke all on function public.doubles_register_team(uuid, uuid[], text) from public, anon;
grant execute on function public.doubles_register_team(uuid, uuid[], text) to authenticated;

-- ---------------------------------------------------------------------------
-- 5. The sweep  (REQ-E8, REQ-R5)
-- ---------------------------------------------------------------------------
-- This is what actually covers path 3. Everything above only fires when
-- someone taps; a person who never opens the app never taps.
--
-- Exception-safe per team, mirroring auto_accept_stale_scores (2026_05_21):
-- one wedged team must not block the rest of the season's settlement.

create or replace function public.doubles_settle_stale_registrations()
returns table (invites_expired int, teams_confirmed int, teams_dissolved int)
language plpgsql
security definer
set search_path = public, pg_temp
set row_security to 'off'
as $$
declare
    r         record;
    n_exp     int := 0;
    n_conf    int := 0;
    n_diss    int := 0;
    v_expired int;
    v_result  text;
begin
    for r in
        select t.id, l.season_id
          from public.doubles_teams t
          join public.doubles_ladders l on l.id = t.ladder_id
         where t.state = 'pending'
           and not public.doubles_season_accepts_registrations(l.season_id)
    loop
        begin
            -- REQ-E8: the invite is dead once registration closes. Doing this
            -- here rather than on read is the entire fix for path 3.
            with expired as (
                update public.doubles_team_members
                   set status = 'expired', responded_at = coalesce(responded_at, now())
                 where team_id = r.id and status = 'invited'
                returning player_id
            )
            select count(*) into v_expired from expired;

            n_exp := n_exp + coalesce(v_expired, 0);

            v_result := public.doubles_settle_team(r.id);
            if v_result = 'confirmed' then
                n_conf := n_conf + 1;
            elsif v_result = 'dissolved' then
                n_diss := n_diss + 1;
            end if;
        exception when others then
            raise warning 'doubles_settle_stale_registrations failed for team %: %',
                r.id, sqlerrm;
        end;
    end loop;

    return query select n_exp, n_conf, n_diss;
end;
$$;

comment on function public.doubles_settle_stale_registrations() is
    'Sweeps teams left pending past the close of registration: expires outstanding invites (REQ-E8), then confirms teams with >=2 accepted and dissolves the rest. Idempotent and exception-safe per team.';

revoke all on function public.doubles_settle_stale_registrations() from public, anon, authenticated;

commit;

-- ---------------------------------------------------------------------------
-- 6. Schedule it
-- ---------------------------------------------------------------------------
-- Outside the transaction: cron.schedule is not something to roll back into a
-- half state. Hourly at :07 -- registration closes on a DATE, so nothing here
-- is time-critical to the minute, and the run is a no-op until a season
-- actually closes.
--
-- To turn it off:  select cron.unschedule('doubles_settle_registrations');

select cron.unschedule('doubles_settle_registrations')
 where exists (select 1 from cron.job where jobname = 'doubles_settle_registrations');

select cron.schedule(
    'doubles_settle_registrations',
    '7 * * * *',
    $$select public.doubles_settle_stale_registrations();$$
);
