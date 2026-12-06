-- 2026_08_11_doubles_late_registration_and_lineups.sql
--
-- Three of John's 2026-08-11 items, together because they all touch the same
-- two ideas: what a team is allowed to change, and who actually plays.
--
-- ============================================================================
-- 1. THE REGISTRATION CALENDAR WAS THE WRONG SHAPE  (REQ-R1, REQ-R2)
-- ============================================================================
-- The spec:
--
--   REQ-R1 — "Registration window is open for one month prior to season start."
--   REQ-R2 — "Late registration is permitted for 7 days after registration
--             close. Teams entering late join at the standard starting
--             position with no penalty."
--
-- Read together: registration CLOSES AT SEASON START, and the late window is
-- the first seven days OF THE SEASON. Our seeds had registration closing days
-- BEFORE the season began, which put the late window entirely in the
-- pre-season and left no way to join once play started — the opposite of what
-- REQ-R2 is for.
--
-- doubles_seasons_window_ordered allowed that shape because it only required
-- closes <= late_end <= ends_on; it never tied either to starts_on. It does
-- now, so a season can't be created in the broken shape again.
--
-- ============================================================================
-- 2. ROSTERS ARE EDITABLE DURING LATE REGISTRATION  (REQ-T2, relaxed)
-- ============================================================================
-- REQ-T2 locks the roster "for the season", and the trigger enforced that from
-- the moment a team confirmed. But if teams can still JOIN during the late
-- window (REQ-R2), a team that formed on day one being frozen while a team
-- formed on day six is still assembling is just an accident of timing.
--
-- So the lock now begins when late registration ENDS, not when the team
-- confirms. Inside the window a team may add, drop and rename; after it, the
-- roster is sealed exactly as before.
--
-- The guards that were never about timing all still apply: 2-4 players
-- (REQ-T1), every pair within ±0.5 (REQ-K2), one team per ladder (REQ-T4), and
-- you cannot drop below two.
--
-- ============================================================================
-- 3. WHO ACTUALLY PLAYS  (REQ-C3)
-- ============================================================================
-- "Competitive challenges require both teams to field their assigned season
-- partners." With 2-4 on a roster, a match is still played by two of them, and
-- nothing recorded which two — the deviations doc listed this as not built
-- because who turned up is a match-day fact.
--
-- It isn't unknowable at ACCEPT time though, which is when both sides commit.
-- Each side now names its pair, and it's REQUIRED only when the roster is
-- bigger than two — a pair has no choice to make and shouldn't be asked.
--
-- Stored as two uuid[] columns rather than a join table: it's always exactly
-- two per side, always read with the challenge, and never queried on its own.

begin;

-- ---------------------------------------------------------------------------
-- 1. Calendar shape
-- ---------------------------------------------------------------------------

alter table public.doubles_seasons
    drop constraint if exists doubles_seasons_window_ordered;

alter table public.doubles_seasons
    add constraint doubles_seasons_window_ordered check (
        registration_opens_on  <  registration_closes_on
        -- REQ-R1: registration runs up to the start, not past it.
        and registration_closes_on <= starts_on
        -- REQ-R2: the late window opens where registration closed and runs
        -- into the season.
        and starts_on <= late_registration_ends_on
        and late_registration_ends_on <= ends_on
        and starts_on < ends_on
    );

-- Every existing season, moved to the spec's shape: open a month before the
-- start, close AT the start, late window seven days into it.
--
-- Unconditional, not "only the broken ones". A season whose dates merely
-- satisfied the old looser constraint is still the wrong shape — the one
-- that's running right now had its late window ending the day before play
-- began, which is precisely the case REQ-R2 exists to prevent. Idempotent, so
-- re-running changes nothing.
update public.doubles_seasons
   set registration_opens_on     = starts_on - 30,
       registration_closes_on    = starts_on,
       late_registration_ends_on = starts_on + 7,
       updated_at                = now();

-- ---------------------------------------------------------------------------
-- 1b. A RUNNING season still takes late registrations
-- ---------------------------------------------------------------------------
-- The predicate required state in ('registration_open','late_registration').
-- But REQ-R2's late window is the first seven days OF THE SEASON, by which
-- time the season is 'active' — so the state test and the date test
-- contradicted each other and late registration could never actually happen.
--
-- Date-driven now: registration is open until late_registration_ends_on
-- passes, for any season that hasn't finished. 'closed' and 'archived' are
-- still hard stops regardless of dates.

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
           and s.state in ('registration_open', 'late_registration', 'active')
           and current_date <= s.late_registration_ends_on
    );
$$;

comment on function public.doubles_season_accepts_registrations(uuid) is
    'REQ-R1/R2: true while a season still takes registrations. Date-driven, because REQ-R2''s late window falls inside a RUNNING season — a state-only test made late registration unreachable.';

revoke all on function public.doubles_season_accepts_registrations(uuid) from public, anon;
grant execute on function public.doubles_season_accepts_registrations(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 2. The roster lock now starts when late registration ends
-- ---------------------------------------------------------------------------

create or replace function public.doubles_team_members_lock_roster()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    target_team uuid;
    v_season    uuid;
    v_state     text;
begin
    target_team := coalesce(new.team_id, old.team_id);

    select t.state, l.season_id into v_state, v_season
      from public.doubles_teams t
      join public.doubles_ladders l on l.id = t.ladder_id
     where t.id = target_team;

    -- REQ-T2, relaxed per REQ-R2: a confirmed team is still editable while the
    -- season is taking registrations, because teams are still forming. Once
    -- that window shuts, the roster is sealed for the rest of the season.
    if v_state = 'confirmed'
       and tg_op in ('INSERT', 'DELETE')
       and not public.doubles_season_accepts_registrations(v_season)
    then
        raise exception
            'Registration has closed, so the roster is locked for the season (REQ-T2).'
            using errcode = 'check_violation';
    end if;

    return coalesce(new, old);
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. Editing a team during the window
-- ---------------------------------------------------------------------------
-- Direct writes are revoked on every doubles table, so each edit is an RPC
-- that re-checks the rules rather than trusting the client.

create or replace function public.doubles_add_team_member(
    p_team_id   uuid,
    p_player_id uuid
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller uuid := auth.uid();
    v_team   record;
    v_season uuid;
    v_ok     boolean;
    v_reason text;
    v_ntrp   numeric;
    r        record;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;

    select * into v_team from public.doubles_teams where id = p_team_id;
    if v_team.id is null then
        raise exception 'That team no longer exists.' using errcode = 'check_violation';
    end if;
    if not public.doubles_is_team_member(p_team_id, v_caller) then
        raise exception 'Only someone on the team can change its roster.' using errcode = '42501';
    end if;

    select season_id into v_season from public.doubles_ladders where id = v_team.ladder_id;
    if not public.doubles_season_accepts_registrations(v_season) then
        raise exception 'Registration has closed — your roster is locked for the season.'
            using errcode = 'check_violation';
    end if;

    -- REQ-T4, for the person being added.
    if exists (
        select 1 from public.doubles_team_members
         where ladder_id = v_team.ladder_id and player_id = p_player_id
           and status in ('invited', 'accepted')
    ) then
        raise exception 'That player is already on a team in this ladder.'
            using errcode = 'unique_violation';
    end if;

    -- REQ-K2 against every current member, same strict reading as registration.
    for r in select player_id from public.doubles_team_members
              where team_id = p_team_id and status in ('invited','accepted') loop
        select eligible, reason into v_ok, v_reason
          from public.doubles_partner_eligible(r.player_id, p_player_id);
        if not coalesce(v_ok, false) then
            raise exception '%', v_reason using errcode = 'check_violation';
        end if;
    end loop;

    -- REQ-T1's ceiling is enforced by doubles_team_members_enforce_max.
    -- Added players are alternates: REQ-K4 anchors the rating on the two
    -- primaries chosen at registration, and a late addition shouldn't silently
    -- move the team's published rating.
    select ntrp into v_ntrp from public.profiles where id = p_player_id;
    insert into public.doubles_team_members
        (team_id, ladder_id, player_id, role, skill_system, skill_value, status)
    values (p_team_id, v_team.ladder_id, p_player_id, 'alternate', 'ntrp', v_ntrp, 'invited');
end;
$$;

comment on function public.doubles_add_team_member(uuid, uuid) is
    'REQ-R2 late window: invite another player onto a confirmed team. Re-checks REQ-T1/T4/K2. Joins as an alternate so the REQ-K4 rating doesn''t move.';

revoke all on function public.doubles_add_team_member(uuid, uuid) from public, anon;
grant execute on function public.doubles_add_team_member(uuid, uuid) to authenticated;

create or replace function public.doubles_remove_team_member(
    p_team_id   uuid,
    p_player_id uuid
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller   uuid := auth.uid();
    v_team     record;
    v_season   uuid;
    v_accepted int;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;

    select * into v_team from public.doubles_teams where id = p_team_id;
    if v_team.id is null then
        raise exception 'That team no longer exists.' using errcode = 'check_violation';
    end if;

    -- Anyone on the team can drop someone, and anyone can drop THEMSELVES --
    -- "new teams can join and leave" (REQ-R2) has to include leaving a team
    -- you're on without needing the organiser to do it for you.
    if not public.doubles_is_team_member(p_team_id, v_caller)
       and v_caller <> p_player_id then
        raise exception 'Only someone on the team can change its roster.' using errcode = '42501';
    end if;

    select season_id into v_season from public.doubles_ladders where id = v_team.ladder_id;
    if not public.doubles_season_accepts_registrations(v_season) then
        raise exception 'Registration has closed — your roster is locked for the season.'
            using errcode = 'check_violation';
    end if;

    select count(*) into v_accepted
      from public.doubles_team_members
     where team_id = p_team_id and status = 'accepted' and player_id <> p_player_id;

    -- REQ-T1's floor. Dissolving instead would be a different, bigger action
    -- than "remove this person", so it refuses and says what to do.
    if v_accepted < 2 then
        raise exception 'A team needs at least two players. Add someone else first, or withdraw the team.'
            using errcode = 'check_violation';
    end if;

    delete from public.doubles_team_members
     where team_id = p_team_id and player_id = p_player_id;
end;
$$;

comment on function public.doubles_remove_team_member(uuid, uuid) is
    'REQ-R2 late window: drop a player from a confirmed team, or leave it yourself. Refuses below REQ-T1''s minimum of two.';

revoke all on function public.doubles_remove_team_member(uuid, uuid) from public, anon;
grant execute on function public.doubles_remove_team_member(uuid, uuid) to authenticated;

create or replace function public.doubles_rename_team(p_team_id uuid, p_name text)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare v_caller uuid := auth.uid();
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;
    if not public.doubles_is_team_member(p_team_id, v_caller) then
        raise exception 'Only someone on the team can rename it.' using errcode = '42501';
    end if;
    update public.doubles_teams
       set name = nullif(btrim(coalesce(p_name, '')), ''), updated_at = now()
     where id = p_team_id;
end;
$$;

comment on function public.doubles_rename_team(uuid, text) is
    'Rename a team. Not window-limited: the name is cosmetic and carries no competitive meaning.';

revoke all on function public.doubles_rename_team(uuid, text) from public, anon;
grant execute on function public.doubles_rename_team(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 4. Lineups  (REQ-C3)
-- ---------------------------------------------------------------------------

alter table public.doubles_challenges
    add column if not exists challenger_players uuid[],
    add column if not exists challenged_players uuid[];

comment on column public.doubles_challenges.challenger_players is
    'REQ-C3: the two players the challenging side is fielding. NULL on a 2-player team, where there is no choice to make.';
comment on column public.doubles_challenges.challenged_players is
    'REQ-C3: the two players the challenged side is fielding.';

-- Validates a proposed pair against a team: exactly two, distinct, both
-- accepted members. One function so send and respond can't disagree.
create or replace function public.doubles_check_lineup(p_team_id uuid, p_players uuid[])
returns void
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
    v_roster int;
    v_valid  int;
begin
    select count(*) into v_roster
      from public.doubles_team_members
     where team_id = p_team_id and status = 'accepted';

    -- A pair has no lineup to choose, so nothing is required of it.
    if v_roster <= 2 then
        return;
    end if;

    if p_players is null or array_length(p_players, 1) <> 2 then
        raise exception 'Pick which two players are playing this match.'
            using errcode = 'check_violation';
    end if;
    if p_players[1] = p_players[2] then
        raise exception 'Pick two different players.' using errcode = 'check_violation';
    end if;

    select count(*) into v_valid
      from public.doubles_team_members
     where team_id = p_team_id and status = 'accepted'
       and player_id = any (p_players);

    if v_valid <> 2 then
        raise exception 'Both players have to be on your team.' using errcode = 'check_violation';
    end if;
end;
$$;

revoke all on function public.doubles_check_lineup(uuid, uuid[]) from public, anon;
grant execute on function public.doubles_check_lineup(uuid, uuid[]) to authenticated;

-- Respond to a challenge, naming your lineup on accept.
--
-- The 2-arg version has to GO, not just be superseded: a 2-arg call against
-- both it and the 3-arg-with-default form is ambiguous, and Postgres refuses
-- with "function ... is not unique" rather than picking one.
drop function if exists public.doubles_respond_to_challenge(uuid, text);

create or replace function public.doubles_respond_to_challenge(
    p_challenge_id uuid,
    p_action       text,
    p_players      uuid[] default null
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller uuid := auth.uid();
    v_c      record;
    v_new    text;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;

    select * into v_c from public.doubles_challenges where id = p_challenge_id;
    if v_c.id is null then
        raise exception 'That challenge no longer exists.' using errcode = 'check_violation';
    end if;

    if p_action = 'cancel' then
        if not public.doubles_is_team_member(v_c.challenger_team_id, v_caller) then
            raise exception 'Only the team that sent it can cancel it.' using errcode = '42501';
        end if;
        if v_c.state <> 'sent' then
            raise exception 'That challenge has already been answered.'
                using errcode = 'check_violation';
        end if;
        update public.doubles_challenges
           set state = 'cancelled', responded_by = v_caller, responded_at = now(),
               updated_at = now()
         where id = p_challenge_id;
        return 'cancelled';
    end if;

    -- REQ-C4: only the challenged team may accept or decline.
    if not public.doubles_is_team_member(v_c.challenged_team_id, v_caller) then
        raise exception 'Only the team that was challenged can answer it.' using errcode = '42501';
    end if;
    if v_c.state <> 'sent' then
        raise exception 'That challenge has already been answered.'
            using errcode = 'check_violation';
    end if;

    if p_action = 'decline' then
        v_new := 'declined';
    elsif p_action = 'accept' then
        v_new := 'accepted';
        -- REQ-C3: name the pair. No-op for a two-player roster.
        perform public.doubles_check_lineup(v_c.challenged_team_id, p_players);
    else
        raise exception 'Unknown action.' using errcode = 'check_violation';
    end if;

    update public.doubles_challenges
       set state = v_new,
           responded_by = v_caller,
           responded_at = now(),
           challenged_players = case when v_new = 'accepted' then p_players
                                     else challenged_players end,
           updated_at = now()
     where id = p_challenge_id;

    return v_new;
end;
$$;

comment on function public.doubles_respond_to_challenge(uuid, text, uuid[]) is
    'REQ-C4 accept/decline/cancel. On accept, REQ-C3: a roster bigger than two must name the pair it is fielding.';

revoke all on function public.doubles_respond_to_challenge(uuid, text, uuid[]) from public, anon;
grant execute on function public.doubles_respond_to_challenge(uuid, text, uuid[]) to authenticated;

-- ---------------------------------------------------------------------------
-- 5. Flex gender: Mens / Womens / Mixed
-- ---------------------------------------------------------------------------
-- 'Both' described the AUDIENCE ("anyone may respond"), which isn't a thing a
-- player wants to express — they want men's, women's, or mixed. The feed
-- behaviour is unchanged (a mixed match needs both genders to see it); only
-- the vocabulary now matches the intent.

-- Constraint first: the old one only permits ('Mens','Womens','Both'), so
-- rewriting the rows while it's still in place fails on its own new value.
alter table public.doubles_flex_requests
    drop constraint if exists doubles_flex_requests_filter_gender_check;

update public.doubles_flex_requests set filter_gender = 'Mixed' where filter_gender = 'Both';

alter table public.doubles_flex_requests
    add constraint doubles_flex_requests_filter_gender_check
    check (filter_gender in ('Mens', 'Womens', 'Mixed'));

alter table public.doubles_flex_requests
    alter column filter_gender set default 'Mixed';

-- doubles_flex_feed and doubles_flex_create_request both hardcode the old
-- token. Rewriting the literal in place rather than restating ~80 lines of
-- each function: this is a vocabulary rename, and a hand-copied body is how
-- you silently lose an unrelated line. It RAISES if the expected text isn't
-- found, so a future edit that moves it can't let this pass quietly.
do $$
declare
    src text;
    out_src text;
begin
    -- 1. The feed's gender predicate.
    select pg_get_functiondef(p.oid) into src
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = 'doubles_flex_feed';

    if src is null then
        raise exception 'doubles_flex_feed not found';
    end if;
    if position('filter_gender = ''Both''' in src) = 0 then
        raise exception 'doubles_flex_feed no longer contains the Both predicate — check it by hand';
    end if;

    out_src := replace(src, 'filter_gender = ''Both''', 'filter_gender = ''Mixed''');
    execute out_src;

    -- 2. The create RPC's default argument.
    select pg_get_functiondef(p.oid) into src
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = 'doubles_flex_create_request';

    if src is null then
        raise exception 'doubles_flex_create_request not found';
    end if;
    -- pg_get_functiondef normalises defaults to `DEFAULT 'Both'::text`, not
    -- the lowercase, uncast form the source was written in.
    if position('DEFAULT ''Both''::text' in src) = 0 then
        raise exception 'doubles_flex_create_request no longer defaults to Both — check it by hand';
    end if;

    out_src := replace(src, 'DEFAULT ''Both''::text', 'DEFAULT ''Mixed''::text');
    execute out_src;
end $$;

commit;
