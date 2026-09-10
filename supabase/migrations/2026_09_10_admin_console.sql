-- 2026_09_10_admin_console.sql
--
-- John 2026-09-10: "we should have [an admin console] … especially to manage
-- the seasons and I think it would make testing much easier. Can be super
-- duper simple."
--
-- Simple it is: a table of admin user ids, one predicate, and a handful of
-- admin_* RPCs that the app's Settings → Admin screen calls. Every RPC
-- checks app_is_admin() first and raises otherwise, so there is nothing to
-- get wrong at the RLS layer -- the underlying tables stay locked.
--
-- What it manages:
--   * seasons: list, force a state, toggle lifecycle management, shift the
--     whole calendar by N days (for testing a lifecycle in minutes rather
--     than months), launch a new one, run the daily tick now;
--   * sandbagger review: the summary and the alert inbox, with acknowledge.

begin;

create table if not exists public.app_admins (
    user_id    uuid primary key references auth.users(id) on delete cascade,
    note       text,
    created_at timestamptz not null default now()
);
alter table public.app_admins enable row level security;
revoke all on public.app_admins from public, anon, authenticated;

-- John's real account and the test account he demos with.
insert into public.app_admins (user_id, note) values
    ('b9731d64-77fc-4db7-8e3b-1bdfce8c271c', 'John — jdsouza_07@outlook.com'),
    ('1252dc7d-eefe-45bf-beda-0dbed4d73eac', 'John — test34654@volee.test'),
    -- Shared admin test account (created 2026-09-10, the usual test password).
    ('b064084f-8abd-484f-bef8-a0953e1e7313', 'admin@volee.test — shared admin test account')
on conflict (user_id) do nothing;

create or replace function public.app_is_admin()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select exists (select 1 from public.app_admins where user_id = auth.uid());
$$;
revoke all on function public.app_is_admin() from public, anon;
grant execute on function public.app_is_admin() to authenticated;

create or replace function public.app_require_admin()
returns void
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
begin
    if not public.app_is_admin() then
        raise exception 'Admins only.' using errcode = '42501';
    end if;
end;
$$;
revoke all on function public.app_require_admin() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Season close-out, shared by the daily tick and the admin "force closed".
-- ---------------------------------------------------------------------------

create or replace function public.doubles_close_season(p_season uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    s      record;
    v_exp  int := 0;
    v_can  int := 0;
    r      record;
begin
    select * into s from public.doubles_seasons where id = p_season;
    if s.id is null then return '{}'::jsonb; end if;

    with e as (
        update public.doubles_challenges c
           set state = 'expired', updated_at = now()
          from public.doubles_ladders l
         where l.id = c.ladder_id and l.season_id = s.id and c.state = 'sent'
        returning c.id)
    select count(*) into v_exp from e;

    with x as (
        update public.doubles_challenges c
           set state = 'cancelled', updated_at = now()
          from public.doubles_ladders l
         where l.id = c.ladder_id and l.season_id = s.id
           and c.state in ('accepted', 'scheduled', 'played')
           and not exists (select 1 from public.doubles_matches m where m.challenge_id = c.id)
        returning c.id)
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

    update public.doubles_seasons
       set state = 'closed', closed_at = coalesce(closed_at, now()), updated_at = now()
     where id = s.id;
    update public.doubles_ladders set state = 'closed' where season_id = s.id;

    return jsonb_build_object('expired', v_exp, 'cancelled', v_can);
end;
$$;
revoke all on function public.doubles_close_season(uuid) from public, anon, authenticated;

-- Tick, now delegating the close-out.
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
    v_close  jsonb;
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

        if v_new = s.state
           or (s.state = 'closed' and v_new <> 'archived')
           or s.state = 'archived' then
            continue;
        end if;

        v_close := null;
        if v_new = 'closed' then
            v_close := public.doubles_close_season(s.id);
        else
            update public.doubles_seasons set state = v_new, updated_at = now() where id = s.id;
            update public.doubles_ladders
               set state = case v_new
                               when 'upcoming'          then 'forming'
                               when 'registration_open' then 'open'
                               when 'late_registration' then 'open'
                               when 'active'            then 'active'
                               else 'closed' end
             where season_id = s.id;
        end if;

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

        v_moves := v_moves || (jsonb_build_object('season', s.name, 'from', s.state, 'to', v_new)
                               || coalesce(v_close, '{}'::jsonb));
    end loop;

    if exists (select 1 from public.doubles_seasons
                where lifecycle_managed and state in ('registration_open','late_registration')) then
        v_drip := public.doubles_run_season_drip();
    end if;

    return jsonb_build_object('moves', v_moves, 'drip_sent', v_drip, 'reminders_sent', v_remind);
end;
$$;

-- ---------------------------------------------------------------------------
-- Admin RPCs
-- ---------------------------------------------------------------------------

create or replace function public.admin_seasons()
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select case when public.app_is_admin() then coalesce((
        select jsonb_agg(jsonb_build_object(
            'id', s.id, 'name', s.name, 'bracket', s.bracket, 'state', s.state,
            'lifecycle_managed', s.lifecycle_managed,
            'registration_opens_on', s.registration_opens_on,
            'registration_closes_on', s.registration_closes_on,
            'late_registration_ends_on', s.late_registration_ends_on,
            'starts_on', s.starts_on, 'ends_on', s.ends_on,
            'ladders', (select count(*) from public.doubles_ladders l where l.season_id = s.id),
            'teams', (select count(*) from public.doubles_teams t
                       join public.doubles_ladders l on l.id = t.ladder_id
                      where l.season_id = s.id and t.state = 'confirmed'),
            'open_challenges', (select count(*) from public.doubles_challenges c
                                 join public.doubles_ladders l on l.id = c.ladder_id
                                where l.season_id = s.id
                                  and c.state in ('sent','accepted','scheduled','played','reported'))
        ) order by s.starts_on desc)
        from public.doubles_seasons s), '[]'::jsonb)
    else null end;
$$;
revoke all on function public.admin_seasons() from public, anon;
grant execute on function public.admin_seasons() to authenticated;

-- Force a state. 'closed' runs the full close-out; anything else just sets
-- it (and the ladders to match). For testing and for the odd emergency.
create or replace function public.admin_set_season_state(p_season uuid, p_state text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare v_out jsonb := '{}'::jsonb;
begin
    perform public.app_require_admin();
    if p_state not in ('upcoming','registration_open','late_registration','active','closed','archived') then
        raise exception 'Unknown state %', p_state using errcode = 'check_violation';
    end if;
    if p_state = 'closed' then
        v_out := public.doubles_close_season(p_season);
    else
        update public.doubles_seasons
           set state = p_state,
               closed_at = case when p_state = 'archived' then coalesce(closed_at, now()) else null end,
               updated_at = now()
         where id = p_season;
        update public.doubles_ladders
           set state = case p_state
                           when 'upcoming'          then 'forming'
                           when 'registration_open' then 'open'
                           when 'late_registration' then 'open'
                           when 'active'            then 'active'
                           else 'closed' end
         where season_id = p_season;
    end if;
    return v_out || jsonb_build_object('state', p_state);
end;
$$;
revoke all on function public.admin_set_season_state(uuid, text) from public, anon;
grant execute on function public.admin_set_season_state(uuid, text) to authenticated;

create or replace function public.admin_set_season_managed(p_season uuid, p_managed boolean)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    perform public.app_require_admin();
    update public.doubles_seasons set lifecycle_managed = p_managed, updated_at = now()
     where id = p_season;
end;
$$;
revoke all on function public.admin_set_season_managed(uuid, boolean) from public, anon;
grant execute on function public.admin_set_season_managed(uuid, boolean) to authenticated;

-- Slide the whole calendar by N days (negative = earlier). Lets a tester
-- walk a season through its life in an afternoon: shift -31, tick, shift
-- -7, tick, and so on. The calendar guard still holds for managed seasons
-- because every column moves together.
create or replace function public.admin_shift_season(p_season uuid, p_days int)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    perform public.app_require_admin();
    update public.doubles_seasons
       set registration_opens_on     = registration_opens_on + p_days,
           registration_closes_on    = registration_closes_on + p_days,
           late_registration_ends_on = late_registration_ends_on + p_days,
           starts_on                 = starts_on + p_days,
           ends_on                   = ends_on + p_days,
           updated_at                = now()
     where id = p_season;
end;
$$;
revoke all on function public.admin_shift_season(uuid, int) from public, anon;
grant execute on function public.admin_shift_season(uuid, int) to authenticated;

create or replace function public.admin_launch_season(p_name text, p_starts_on date, p_regions text[] default null)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    perform public.app_require_admin();
    return public.doubles_season_launch(p_name, p_starts_on, 'adult', p_regions, 4);
end;
$$;
revoke all on function public.admin_launch_season(text, date, text[]) from public, anon;
grant execute on function public.admin_launch_season(text, date, text[]) to authenticated;

create or replace function public.admin_run_season_tick()
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    perform public.app_require_admin();
    return public.doubles_season_tick();
end;
$$;
revoke all on function public.admin_run_season_tick() from public, anon;
grant execute on function public.admin_run_season_tick() to authenticated;

create or replace function public.admin_sandbag_summary()
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select case when public.app_is_admin() then coalesce((
        select jsonb_agg(to_jsonb(s) order by s.flags_weighted desc, s.last_flagged_at desc)
          from public.doubles_sandbag_summary s), '[]'::jsonb)
    else null end;
$$;
revoke all on function public.admin_sandbag_summary() from public, anon;
grant execute on function public.admin_sandbag_summary() to authenticated;

create or replace function public.admin_alerts()
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select case when public.app_is_admin() then coalesce((
        select jsonb_agg(jsonb_build_object(
            'id', a.id, 'kind', a.kind, 'detail', a.detail,
            'created_at', a.created_at, 'acknowledged_at', a.acknowledged_at)
            order by a.acknowledged_at nulls first, a.created_at desc)
          from public.doubles_admin_alerts a), '[]'::jsonb)
    else null end;
$$;
revoke all on function public.admin_alerts() from public, anon;
grant execute on function public.admin_alerts() to authenticated;

create or replace function public.admin_ack_alert(p_alert uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    perform public.app_require_admin();
    update public.doubles_admin_alerts set acknowledged_at = now()
     where id = p_alert and acknowledged_at is null;
end;
$$;
revoke all on function public.admin_ack_alert(uuid) from public, anon;
grant execute on function public.admin_ack_alert(uuid) to authenticated;

commit;
