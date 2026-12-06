-- 2026_09_09_doubles_season_lifecycle.sql
--
-- REQ-S1/S2, F15, R3, R4. John 2026-09-09: "Get the framework for this
-- working but don't have it start the season or anything until the update
-- comes out … it should be super easy to start once the update releases.
-- This should just be like the pre-season."
--
-- HOW IT WORKS
--   * A season row with lifecycle_managed = true is driven by the calendar.
--     Once a day doubles_season_tick() moves it:
--         upcoming -> registration_open -> late_registration -> active
--                  -> closed -> archived
--     purely from today's date against its own columns, and runs the
--     REQ-R3 drip for whichever registration stage it's in.
--   * The season that exists today (the one testers are on) is NOT managed.
--     The tick never touches it. Nothing changes for testers.
--   * To start for real:  select doubles_season_launch('Fall 2026', '2026-10-05');
--     That creates the season in 'upcoming' (the pre-season), with the PRD's
--     calendar derived from the start date -- registration opens 30 days
--     before, closes on the start date, late window 7 days in, four months
--     long -- plus a Mens and a Womens ladder per region the current season
--     has. From then on the tick does everything.
--
-- WHAT CLOSING DOES (F15)
--   The day after ends_on: unanswered challenges expire, agreed-but-unplayed
--   ones are cancelled, and both sides are told. Scores already reported but
--   unconfirmed are left to the 24-hour auto-confirm. Thirty days after
--   closing, the season is archived (REQ-S3: read-only history).
--
-- CALENDAR RULES (REQ-S1/R1/R2) are now enforced for managed seasons:
--   no overlap within a bracket, registration opens 30 days before the start,
--   closes on the start, late window ends 7 days in, and the season is
--   3-5 months long (the PRD says four; a little give for real calendars).

begin;

-- 1. State vocabulary: 'upcoming' is the pre-season.
alter table public.doubles_seasons drop constraint if exists doubles_seasons_state_check;
alter table public.doubles_seasons add constraint doubles_seasons_state_check check (state in (
    'upcoming', 'registration_open', 'late_registration', 'active', 'closed', 'archived'));

alter table public.doubles_seasons
    add column if not exists lifecycle_managed boolean not null default false,
    add column if not exists closed_at timestamptz;

comment on column public.doubles_seasons.lifecycle_managed is
    'true: doubles_season_tick() moves this season through its states by date. false: hand-driven (the pre-launch test season).';

-- 2. Calendar rules for managed seasons.
create or replace function public.doubles_seasons_calendar_guard()
returns trigger
language plpgsql
as $$
begin
    if not new.lifecycle_managed then
        return new;
    end if;
    if new.registration_opens_on <> new.starts_on - 30 then
        raise exception 'Registration opens 30 days before the season starts (REQ-R1).';
    end if;
    if new.registration_closes_on <> new.starts_on then
        raise exception 'Registration closes on the day the season starts (REQ-R1).';
    end if;
    if new.late_registration_ends_on <> new.starts_on + 7 then
        raise exception 'Late registration runs 7 days into the season (REQ-R2).';
    end if;
    if new.ends_on < new.starts_on + interval '3 months'
       or new.ends_on > new.starts_on + interval '5 months' then
        raise exception 'A season runs about four months (REQ-S1).';
    end if;
    if exists (
        select 1 from public.doubles_seasons s
         where s.bracket = new.bracket
           and s.id <> new.id
           and s.lifecycle_managed
           and daterange(s.starts_on, s.ends_on, '[]')
               && daterange(new.starts_on, new.ends_on, '[]'))
    then
        raise exception 'Seasons in the same bracket must not overlap (REQ-S1).';
    end if;
    return new;
end;
$$;

drop trigger if exists doubles_seasons_calendar_guard_trg on public.doubles_seasons;
create trigger doubles_seasons_calendar_guard_trg
    before insert or update on public.doubles_seasons
    for each row execute function public.doubles_seasons_calendar_guard();

-- 3. REQ-R4: "Remind me when the next season opens."
create table if not exists public.doubles_season_reminders (
    player_id  uuid not null references public.profiles(id) on delete cascade,
    bracket    text not null default 'adult' check (bracket in ('adult', 'junior')),
    created_at timestamptz not null default now(),
    primary key (player_id, bracket)
);
alter table public.doubles_season_reminders enable row level security;
revoke all on public.doubles_season_reminders from public, anon, authenticated;

create or replace function public.doubles_remind_next_season()
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare v_caller uuid := auth.uid(); v_bracket text;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;
    v_bracket := coalesce(public.doubles_bracket_of(v_caller), 'adult');
    insert into public.doubles_season_reminders (player_id, bracket)
    values (v_caller, v_bracket)
    on conflict (player_id, bracket) do nothing;
    return true;
end;
$$;

create or replace function public.doubles_has_season_reminder()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select exists (select 1 from public.doubles_season_reminders where player_id = auth.uid());
$$;

revoke all on function public.doubles_remind_next_season() from public, anon;
grant execute on function public.doubles_remind_next_season() to authenticated;
revoke all on function public.doubles_has_season_reminder() from public, anon;
grant execute on function public.doubles_has_season_reminder() to authenticated;

-- 4. The tick.
create or replace function public.doubles_season_tick()
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    s        record;
    v_new    text;
    v_moves  jsonb := '[]'::jsonb;
    v_exp    int;
    v_can    int;
    v_drip   int := 0;
    v_remind int := 0;
    r        record;
begin
    for s in select * from public.doubles_seasons where lifecycle_managed order by starts_on loop
        v_new := case
            when current_date > s.ends_on + 30                     then 'archived'
            when current_date > s.ends_on                          then 'closed'
            when current_date >= s.starts_on                       then 'active'
            when current_date >= s.registration_closes_on          then 'late_registration'
            when current_date >= s.registration_opens_on           then 'registration_open'
            else 'upcoming'
        end;

        -- Never move backwards: an admin can hand-close a season early.
        if v_new = s.state
           or (s.state = 'closed'   and v_new not in ('archived'))
           or (s.state = 'archived') then
            continue;
        end if;

        update public.doubles_seasons
           set state = v_new,
               closed_at = case when v_new = 'closed' then now() else closed_at end,
               updated_at = now()
         where id = s.id;

        update public.doubles_ladders
           set state = case v_new
                           when 'upcoming'          then 'forming'
                           when 'registration_open' then 'open'
                           when 'late_registration' then 'open'
                           when 'active'            then 'active'
                           else 'closed' end
         where season_id = s.id;

        -- REQ-R4: people who asked to be told.
        if v_new = 'registration_open' then
            for r in select player_id from public.doubles_season_reminders where bracket = s.bracket loop
                perform public.doubles_notify(r.player_id, 'season_reg_open',
                    'Doubles registration is open',
                    s.name || ' is open for team registration — you asked us to let you know.',
                    jsonb_build_object('type','season','seasonId', s.id), false);
                v_remind := v_remind + 1;
            end loop;
            delete from public.doubles_season_reminders where bracket = s.bracket;
        end if;

        -- F15: close out what's still open.
        if v_new = 'closed' then
            with e as (
                update public.doubles_challenges c
                   set state = 'expired', updated_at = now()
                  from public.doubles_ladders l
                 where l.id = c.ladder_id and l.season_id = s.id and c.state = 'sent'
                returning c.id, c.challenger_team_id, c.challenged_team_id)
            select count(*) into v_exp from e;

            with x as (
                update public.doubles_challenges c
                   set state = 'cancelled', updated_at = now()
                  from public.doubles_ladders l
                 where l.id = c.ladder_id and l.season_id = s.id
                   and c.state in ('accepted', 'scheduled', 'played')
                   and not exists (select 1 from public.doubles_matches m where m.challenge_id = c.id)
                returning c.id, c.challenger_team_id, c.challenged_team_id)
            select count(*) into v_can from x;

            for r in
                select distinct t.id as team_id
                  from public.doubles_teams t
                  join public.doubles_ladders l on l.id = t.ladder_id
                 where l.season_id = s.id and t.state = 'confirmed'
            loop
                perform public.doubles_notify_team(r.team_id, 'challenge_declined',
                    s.name || ' has ended',
                    'The season is over. Any unplayed challenges were closed and the final standings are in.',
                    jsonb_build_object('type','season','seasonId', s.id));
            end loop;
        end if;

        v_moves := v_moves || jsonb_build_object(
            'season', s.name, 'from', s.state, 'to', v_new,
            'expired', coalesce(v_exp, 0), 'cancelled', coalesce(v_can, 0));
        v_exp := null; v_can := null;
    end loop;

    -- REQ-R3: the drip only fires for seasons in a registration state, and
    -- the unmanaged test season is 'active', so this reaches nobody until a
    -- managed season opens.
    if exists (select 1 from public.doubles_seasons
                where lifecycle_managed and state in ('registration_open','late_registration')) then
        v_drip := public.doubles_run_season_drip();
    end if;

    return jsonb_build_object('moves', v_moves, 'drip_sent', v_drip, 'reminders_sent', v_remind);
end;
$$;

comment on function public.doubles_season_tick() is
    'Daily: advance every lifecycle_managed season by date (REQ-S2), close out challenges at season end (F15), run the registration drip (REQ-R3) and the "remind me" list (REQ-R4). Ignores unmanaged seasons.';

revoke all on function public.doubles_season_tick() from public, anon, authenticated;

-- 5. Launch: the one call to make when the update is out.
create or replace function public.doubles_season_launch(
    p_name      text,
    p_starts_on date,
    p_bracket   text default 'adult',
    p_regions   text[] default null,
    p_months    int default 4
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_id      uuid;
    v_regions text[];
    v_region  text;
    v_gender  text;
begin
    v_regions := coalesce(p_regions, (
        select array_agg(distinct l.region)
          from public.doubles_ladders l
          join public.doubles_seasons s on s.id = l.season_id
         where s.bracket = p_bracket));
    if v_regions is null or array_length(v_regions, 1) is null then
        raise exception 'No regions: pass p_regions (e.g. array[''Charlotte'']).';
    end if;

    insert into public.doubles_seasons
        (name, bracket, registration_opens_on, registration_closes_on,
         late_registration_ends_on, starts_on, ends_on, state, lifecycle_managed)
    values (p_name, p_bracket, p_starts_on - 30, p_starts_on, p_starts_on + 7,
            p_starts_on, (p_starts_on + (p_months || ' months')::interval)::date,
            'upcoming', true)
    returning id into v_id;

    foreach v_region in array v_regions loop
        foreach v_gender in array (case when p_bracket = 'adult'
                                        then array['Mens','Womens'] else array['Boys','Girls'] end) loop
            insert into public.doubles_ladders (season_id, bracket, gender, region, state)
            values (v_id, p_bracket, v_gender, v_region, 'forming');
        end loop;
    end loop;

    -- Bring it to today's correct state immediately rather than waiting for
    -- the next tick.
    perform public.doubles_season_tick();
    return v_id;
end;
$$;

comment on function public.doubles_season_launch(text, date, text, text[], int) is
    'Create a lifecycle-managed season from a start date (calendar per REQ-R1/R2/S1) with a ladder per gender per region, then tick it. The single call to make on release day.';

revoke all on function public.doubles_season_launch(text, date, text, text[], int) from public, anon, authenticated;

commit;

-- 6. Schedule the tick. Daily at 09:15 UTC (early morning US). A no-op until
-- a managed season exists.
select cron.unschedule('doubles_season_tick')
 where exists (select 1 from cron.job where jobname = 'doubles_season_tick');
select cron.schedule('doubles_season_tick', '15 9 * * *', $$select public.doubles_season_tick();$$);
