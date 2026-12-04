-- ============================================================================
-- Admin website: full control (John 2026-10-24)
-- ============================================================================
-- "I should have full control over everything on the app and be able to view
-- everything easily and manage things." Every function here checks
-- app_is_admin() and writes a row to admin_actions, so there is a record of
-- who changed what.
--
--   1. admin_actions — the audit log
--   2. Singles seasons become records (singles_seasons). singles_season_start()
--      reads them, so the junior→adult rule follows admin-set dates; the app
--      reads current_singles_season() from build 6 on.
--   3. Players — edit, suspend (can't sign in, hidden) / unsuspend, grant admin
--   4. Matches & challenges — list, cancel, void, settle a disputed score
--   5. Doubles & Flex — create/edit seasons with any dates, add ladders,
--      rename/withdraw teams, remove a player from a roster, cancel Flex
--   6. Announcements — push + in-app message to an audience

begin;

-- ---------------------------------------------------------------------------
-- 1. Audit log
-- ---------------------------------------------------------------------------
create table if not exists public.admin_actions (
    id         uuid primary key default gen_random_uuid(),
    admin_id   uuid references auth.users(id) on delete set null,
    action     text not null,
    target     text,
    detail     jsonb not null default '{}'::jsonb,
    created_at timestamptz not null default now()
);
alter table public.admin_actions enable row level security;
revoke all on public.admin_actions from anon, authenticated;

create or replace function public.admin_guard()
returns void language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
    if not app_is_admin() then
        raise exception 'Admins only.' using errcode = '42501';
    end if;
end; $$;

create or replace function public.admin_log(p_action text, p_target text, p_detail jsonb default '{}'::jsonb)
returns void language sql security definer set search_path to 'public', 'pg_temp' as $$
    insert into public.admin_actions (admin_id, action, target, detail)
    values (auth.uid(), p_action, p_target, coalesce(p_detail, '{}'::jsonb));
$$;

create or replace function public.admin_activity()
returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
    perform admin_guard();
    return coalesce((select jsonb_agg(row_to_json(x) order by x.created_at desc) from (
        select a.created_at, a.action, a.target, a.detail,
               coalesce((select display_name from profiles where id = a.admin_id), 'system') as admin
          from admin_actions a order by a.created_at desc limit 200) x), '[]'::jsonb);
end; $$;

-- ---------------------------------------------------------------------------
-- 2. Singles seasons
-- ---------------------------------------------------------------------------
create table if not exists public.singles_seasons (
    id         uuid primary key default gen_random_uuid(),
    name       text not null,
    starts_on  date not null unique,
    ends_on    date not null,           -- exclusive: the next season's start
    created_at timestamptz not null default now(),
    check (ends_on > starts_on)
);
alter table public.singles_seasons enable row level security;
drop policy if exists singles_seasons_read on public.singles_seasons;
create policy singles_seasons_read on public.singles_seasons for select to authenticated using (true);
grant select on public.singles_seasons to authenticated;

insert into public.singles_seasons (name, starts_on, ends_on) values
    ('Season 1', '2026-03-01', '2026-07-01'),
    ('Season 2', '2026-07-01', '2026-11-01'),
    ('Season 3', '2026-11-01', '2027-03-01')
on conflict (starts_on) do nothing;

-- Start of the season containing d. Falls back to the old four-month
-- calendar if no season has been entered that far.
create or replace function public.singles_season_start(d date default current_date)
returns date language sql stable set search_path = '' as $$
  select coalesce(
    (select s.starts_on from public.singles_seasons s where s.starts_on <= d order by s.starts_on desc limit 1),
    ('2026-03-01'::date + make_interval(months =>
        (floor(((extract(year from age(d, '2026-03-01'::date)) * 12
               + extract(month from age(d, '2026-03-01'::date))) / 4.0)) * 4)::int))::date);
$$;

-- What the app shows: "Season N · Xd left".
create or replace function public.current_singles_season()
returns jsonb language sql stable security definer set search_path to 'public', 'pg_temp' as $$
    select (select jsonb_build_object(
                'id', s.id, 'name', s.name, 'starts_on', s.starts_on, 'ends_on', s.ends_on,
                'number', (select count(*) from singles_seasons s2 where s2.starts_on <= s.starts_on))
              from singles_seasons s
             where s.starts_on <= current_date
             order by s.starts_on desc limit 1);
$$;
grant execute on function public.current_singles_season() to authenticated;

create or replace function public.admin_singles_seasons()
returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
    perform admin_guard();
    return coalesce((select jsonb_agg(jsonb_build_object(
        'id', s.id, 'name', s.name, 'starts_on', s.starts_on, 'ends_on', s.ends_on,
        'number', (select count(*) from singles_seasons s2 where s2.starts_on <= s.starts_on),
        'status', case when current_date < s.starts_on then 'upcoming'
                       when current_date >= s.ends_on then 'finished' else 'current' end)
        order by s.starts_on) from singles_seasons s), '[]'::jsonb);
end; $$;

create or replace function public.admin_save_singles_season(p_id uuid, p_name text, p_starts_on date, p_ends_on date)
returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_id uuid;
begin
    perform admin_guard();
    if coalesce(trim(p_name), '') = '' or p_starts_on is null or p_ends_on is null or p_ends_on <= p_starts_on then
        raise exception 'A season needs a name and an end after its start.' using errcode = 'check_violation';
    end if;
    if exists (select 1 from singles_seasons s
                where (p_id is null or s.id <> p_id)
                  and daterange(s.starts_on, s.ends_on) && daterange(p_starts_on, p_ends_on)) then
        raise exception 'Those dates overlap another singles season.' using errcode = 'check_violation';
    end if;
    if p_id is null then
        insert into singles_seasons (name, starts_on, ends_on) values (trim(p_name), p_starts_on, p_ends_on) returning id into v_id;
    else
        update singles_seasons set name = trim(p_name), starts_on = p_starts_on, ends_on = p_ends_on where id = p_id returning id into v_id;
        if v_id is null then raise exception 'That season no longer exists.'; end if;
    end if;
    perform admin_log('singles_season.save', p_name, jsonb_build_object('starts_on', p_starts_on, 'ends_on', p_ends_on));
    return v_id;
end; $$;

create or replace function public.admin_delete_singles_season(p_id uuid)
returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare s record;
begin
    perform admin_guard();
    select * into s from singles_seasons where id = p_id;
    if s.id is null then return; end if;
    if s.starts_on <= current_date then
        raise exception 'Only seasons that haven''t started can be deleted.' using errcode = 'check_violation';
    end if;
    delete from singles_seasons where id = p_id;
    perform admin_log('singles_season.delete', s.name, to_jsonb(s));
end; $$;

-- ---------------------------------------------------------------------------
-- 3. Players
-- ---------------------------------------------------------------------------
create table if not exists public.admin_suspensions (
    player_id  uuid primary key references auth.users(id) on delete cascade,
    reason     text,
    was_hidden boolean not null default false,
    by_admin   uuid,
    created_at timestamptz not null default now()
);
alter table public.admin_suspensions enable row level security;
revoke all on public.admin_suspensions from anon, authenticated;

-- Allowed keys: display_name, city, gender, date_of_birth, ntrp, ntrp_source,
-- tier, rating, no_show_count, is_hidden. Setting ntrp makes them an adult
-- (tier cleared); setting tier makes them a junior (ntrp cleared).
create or replace function public.admin_update_player(p_id uuid, p_patch jsonb)
returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
    k text;
    before jsonb;
begin
    perform admin_guard();
    for k in select jsonb_object_keys(p_patch) loop
        if k not in ('display_name','city','gender','date_of_birth','ntrp','ntrp_source','tier','rating','no_show_count','is_hidden') then
            raise exception 'Can''t edit "%".', k using errcode = 'check_violation';
        end if;
    end loop;
    select to_jsonb(p) into before from profiles p where id = p_id;
    if before is null then raise exception 'No such player.'; end if;

    if p_patch ? 'display_name' and coalesce(trim(p_patch->>'display_name'), '') = '' then
        raise exception 'Name can''t be empty.' using errcode = 'check_violation';
    end if;
    if p_patch ? 'gender' and coalesce(p_patch->>'gender', '') not in ('Mens','Womens','Boys','Girls') then
        raise exception 'Gender must be Mens, Womens, Boys or Girls.' using errcode = 'check_violation';
    end if;
    if p_patch ? 'tier' and p_patch->>'tier' is not null and (p_patch->>'tier')::int not between 1 and 6 then
        raise exception 'Tier must be 1–6.' using errcode = 'check_violation';
    end if;

    update profiles p set
        display_name  = case when p_patch ? 'display_name' then trim(p_patch->>'display_name') else p.display_name end,
        city          = case when p_patch ? 'city' then nullif(trim(p_patch->>'city'), '') else p.city end,
        gender        = case when p_patch ? 'gender' then p_patch->>'gender' else p.gender end,
        date_of_birth = case when p_patch ? 'date_of_birth' then (p_patch->>'date_of_birth')::date else p.date_of_birth end,
        ntrp          = case when p_patch ? 'ntrp' then (p_patch->>'ntrp')::numeric
                             when p_patch ? 'tier' and p_patch->>'tier' is not null then null else p.ntrp end,
        ntrp_source   = case when p_patch ? 'ntrp_source' then p_patch->>'ntrp_source'
                             when p_patch ? 'ntrp' and p_patch->>'ntrp' is not null then coalesce(p.ntrp_source, 'self_rated')
                             when p_patch ? 'tier' and p_patch->>'tier' is not null then null else p.ntrp_source end,
        tier          = case when p_patch ? 'tier' then (p_patch->>'tier')::int
                             when p_patch ? 'ntrp' and p_patch->>'ntrp' is not null then null else p.tier end,
        rating        = case when p_patch ? 'rating' then (p_patch->>'rating')::int else p.rating end,
        no_show_count = case when p_patch ? 'no_show_count' then greatest(0, (p_patch->>'no_show_count')::int) else p.no_show_count end,
        is_hidden     = case when p_patch ? 'is_hidden' then (p_patch->>'is_hidden')::boolean else p.is_hidden end,
        updated_at    = now()
     where p.id = p_id;

    perform admin_log('player.update', before->>'display_name', jsonb_build_object('player', p_id, 'changes', p_patch));
end; $$;

create or replace function public.admin_suspend_player(p_id uuid, p_reason text)
returns void language plpgsql security definer set search_path to 'public', 'auth', 'pg_temp' as $$
declare v_name text; v_hidden boolean;
begin
    perform public.admin_guard();
    if p_id = auth.uid() then raise exception 'You can''t suspend yourself.'; end if;
    select display_name, coalesce(is_hidden, false) into v_name, v_hidden from public.profiles where id = p_id;
    insert into public.admin_suspensions (player_id, reason, was_hidden, by_admin)
    values (p_id, nullif(trim(p_reason), ''), coalesce(v_hidden, false), auth.uid())
    on conflict (player_id) do update set reason = excluded.reason, by_admin = excluded.by_admin, created_at = now();
    update auth.users set banned_until = '2999-01-01'::timestamptz where id = p_id;
    delete from auth.sessions where user_id = p_id;          -- signs them out everywhere
    update public.profiles set is_hidden = true where id = p_id;
    perform public.admin_log('player.suspend', v_name, jsonb_build_object('player', p_id, 'reason', p_reason));
end; $$;

create or replace function public.admin_unsuspend_player(p_id uuid)
returns void language plpgsql security definer set search_path to 'public', 'auth', 'pg_temp' as $$
declare s record; v_name text;
begin
    perform public.admin_guard();
    select * into s from public.admin_suspensions where player_id = p_id;
    update auth.users set banned_until = null where id = p_id;
    update public.profiles set is_hidden = coalesce(s.was_hidden, false) where id = p_id;
    delete from public.admin_suspensions where player_id = p_id;
    select display_name into v_name from public.profiles where id = p_id;
    perform public.admin_log('player.unsuspend', v_name, jsonb_build_object('player', p_id));
end; $$;

create or replace function public.admin_set_admin(p_id uuid, p_on boolean)
returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_name text;
begin
    perform admin_guard();
    select display_name into v_name from profiles where id = p_id;
    if p_on then
        insert into app_admins (user_id, note) values (p_id, 'added from the admin website') on conflict do nothing;
    else
        if p_id = auth.uid() then raise exception 'You can''t remove your own admin access.'; end if;
        delete from app_admins where user_id = p_id;
    end if;
    perform admin_log(case when p_on then 'admin.grant' else 'admin.revoke' end, v_name, jsonb_build_object('player', p_id));
end; $$;

-- Detail used by the site's player page, with suspension/admin state added.
create or replace function public.admin_player_flags(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
    perform admin_guard();
    return jsonb_build_object(
        'is_admin', exists (select 1 from app_admins where user_id = p_id),
        'suspension', (select row_to_json(s) from admin_suspensions s where s.player_id = p_id));
end; $$;

-- ---------------------------------------------------------------------------
-- 4. Matches & challenges
-- ---------------------------------------------------------------------------
create or replace function public.admin_singles_matches()
returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
    perform admin_guard();
    return coalesce((select jsonb_agg(row_to_json(x) order by x.played_at desc nulls last) from (
        select m.id, m.status, m.score, m.is_ranked, coalesce(m.played_at, m.created_at) as played_at,
               (select display_name from profiles where id = m.p1) as player_1,
               (select display_name from profiles where id = m.p2) as player_2,
               (select display_name from profiles where id = m.winner) as winner
          from matches m order by coalesce(m.played_at, m.created_at) desc limit 150) x), '[]'::jsonb);
end; $$;

create or replace function public.admin_singles_challenges()
returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
    perform admin_guard();
    return coalesce((select jsonb_agg(row_to_json(x) order by x.created_at desc) from (
        select c.id, c.status, c.challenge_type, c.scheduled_for, c.created_at, c.location_name,
               c.proposed_score, c.score_disputed_at is not null as disputed,
               (select display_name from profiles where id = c.from_user) as from_player,
               (select display_name from profiles where id = c.to_user) as to_player,
               (select display_name from profiles where id = c.proposed_winner) as proposed_winner
          from challenges c
         where c.status not in ('completed', 'declined', 'cancelled') or c.created_at > now() - interval '30 days'
         order by c.created_at desc limit 200) x), '[]'::jsonb);
end; $$;

create or replace function public.admin_cancel_challenge(p_id uuid, p_reason text)
returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare c record;
begin
    perform admin_guard();
    select * into c from challenges where id = p_id;
    if c.id is null then raise exception 'No such challenge.'; end if;
    if c.status = 'completed' then raise exception 'That match is already completed; void the match instead.'; end if;
    update challenges set status = 'cancelled', updated_at = now() where id = p_id;
    perform admin_log('challenge.cancel', p_id::text, jsonb_build_object('reason', p_reason, 'was', c.status));
end; $$;

-- Settle a reported score the way the 24-hour auto-accept would.
create or replace function public.admin_accept_proposed_score(p_id uuid)
returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare c record;
begin
    perform admin_guard();
    select * into c from challenges where id = p_id;
    if c.proposed_winner is null or c.proposed_score is null then
        raise exception 'No score has been reported on that challenge.';
    end if;
    perform report_match_result_impl(c.id, c.proposed_winner, c.proposed_score);
    update challenges set score_disputed_at = null where id = p_id;
    perform admin_log('challenge.accept_score', p_id::text, jsonb_build_object('score', c.proposed_score));
end; $$;

-- Voiding takes a match off records and standings. Ratings already moved by
-- Glicko-2 are not rolled back (later matches built on them).
create or replace function public.admin_void_match(p_id uuid, p_reason text)
returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
    perform admin_guard();
    update matches set status = 'void' where id = p_id;
    perform admin_log('match.void', p_id::text, jsonb_build_object('reason', p_reason));
end; $$;

create or replace function public.admin_doubles_matches()
returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
    perform admin_guard();
    return coalesce((select jsonb_agg(row_to_json(x) order by x.created_at desc) from (
        select m.id, m.status, m.created_at, m.default_reason,
               (select name from doubles_teams where id = c.challenger_team_id) as challenger,
               (select name from doubles_teams where id = c.challenged_team_id) as challenged,
               (select name from doubles_teams where id = m.winner_team_id) as winner,
               (select string_agg(s.challenger_games || '-' || s.challenged_games, ' ' order by s.set_number)
                  from doubles_match_sets s where s.match_id = m.id) as score
          from doubles_matches m join doubles_challenges c on c.id = m.challenge_id
         order by m.created_at desc limit 150) x), '[]'::jsonb);
end; $$;

create or replace function public.admin_void_doubles_match(p_id uuid, p_reason text)
returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
    perform admin_guard();
    update doubles_matches set status = 'void' where id = p_id;
    perform admin_log('doubles_match.void', p_id::text, jsonb_build_object('reason', p_reason));
end; $$;

create or replace function public.admin_cancel_doubles_challenge(p_id uuid, p_reason text)
returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
    perform admin_guard();
    update doubles_challenges set state = 'cancelled', updated_at = now()
     where id = p_id and state not in ('confirmed', 'cancelled');
    perform admin_log('doubles_challenge.cancel', p_id::text, jsonb_build_object('reason', p_reason));
end; $$;

-- ---------------------------------------------------------------------------
-- 5. Doubles seasons, teams, Flex
-- ---------------------------------------------------------------------------
-- Admin-set dates skip the standard spacing (30-day registration, 7-day late
-- window, ~4 months) but must still be in order and not overlap.
create or replace function public.doubles_seasons_calendar_guard()
returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
begin
    if not new.lifecycle_managed then
        return new;
    end if;
    if current_setting('volee.admin_override', true) = 'on' then
        if not (new.registration_opens_on < new.registration_closes_on
                and new.registration_closes_on <= new.late_registration_ends_on
                and new.starts_on < new.ends_on
                and new.registration_opens_on <= new.starts_on) then
            raise exception 'Dates are out of order: registration opens, closes, late registration ends; the season starts before it ends.';
        end if;
    else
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
end; $$;

create or replace function public.admin_create_doubles_season(
    p_name text, p_bracket text, p_registration_opens_on date, p_registration_closes_on date,
    p_late_registration_ends_on date, p_starts_on date, p_ends_on date, p_regions text[], p_managed boolean)
returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_id uuid; v_region text; v_gender text;
begin
    perform admin_guard();
    if p_regions is null or array_length(p_regions, 1) is null then
        raise exception 'Add at least one region, e.g. Charlotte.' using errcode = 'check_violation';
    end if;
    perform set_config('volee.admin_override', 'on', true);
    insert into doubles_seasons (name, bracket, registration_opens_on, registration_closes_on,
                                 late_registration_ends_on, starts_on, ends_on, state, lifecycle_managed)
    values (trim(p_name), coalesce(p_bracket, 'adult'), p_registration_opens_on, p_registration_closes_on,
            p_late_registration_ends_on, p_starts_on, p_ends_on, 'upcoming', coalesce(p_managed, true))
    returning id into v_id;
    foreach v_region in array p_regions loop
        foreach v_gender in array (case when coalesce(p_bracket, 'adult') = 'adult'
                                        then array['Mens','Womens'] else array['Boys','Girls'] end) loop
            insert into doubles_ladders (season_id, bracket, gender, region, state)
            values (v_id, coalesce(p_bracket, 'adult'), v_gender, trim(v_region), 'forming');
        end loop;
    end loop;
    if coalesce(p_managed, true) then perform doubles_season_tick(); end if;
    perform admin_log('doubles_season.create', p_name, jsonb_build_object('starts_on', p_starts_on, 'regions', p_regions));
    return v_id;
end; $$;

create or replace function public.admin_update_doubles_season(
    p_id uuid, p_name text, p_registration_opens_on date, p_registration_closes_on date,
    p_late_registration_ends_on date, p_starts_on date, p_ends_on date)
returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
    perform admin_guard();
    perform set_config('volee.admin_override', 'on', true);
    update doubles_seasons set
        name = coalesce(nullif(trim(p_name), ''), name),
        registration_opens_on = p_registration_opens_on, registration_closes_on = p_registration_closes_on,
        late_registration_ends_on = p_late_registration_ends_on, starts_on = p_starts_on, ends_on = p_ends_on
     where id = p_id;
    perform admin_log('doubles_season.update', p_name, jsonb_build_object('season', p_id, 'starts_on', p_starts_on, 'ends_on', p_ends_on));
end; $$;

create or replace function public.admin_add_ladder(p_season uuid, p_region text)
returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare s record; v_gender text;
begin
    perform admin_guard();
    select * into s from doubles_seasons where id = p_season;
    foreach v_gender in array (case when s.bracket = 'adult' then array['Mens','Womens'] else array['Boys','Girls'] end) loop
        if not exists (select 1 from doubles_ladders where season_id = p_season and gender = v_gender and region = trim(p_region)) then
            insert into doubles_ladders (season_id, bracket, gender, region, state) values (p_season, s.bracket, v_gender, trim(p_region), 'forming');
        end if;
    end loop;
    perform admin_log('doubles_ladder.add', p_region, jsonb_build_object('season', p_season));
end; $$;

create or replace function public.admin_doubles_teams(p_season uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
    perform admin_guard();
    return coalesce((select jsonb_agg(row_to_json(x) order by x.ladder, x.name) from (
        select t.id, t.name, t.state, l.gender || ' · ' || l.region as ladder,
               (select coalesce(jsonb_agg(jsonb_build_object('member_id', m.id, 'name', p.display_name, 'role', m.role, 'status', m.status) order by m.role, p.display_name), '[]'::jsonb)
                  from doubles_team_members m join profiles p on p.id = m.player_id where m.team_id = t.id) as roster
          from doubles_teams t join doubles_ladders l on l.id = t.ladder_id
         where l.season_id = p_season) x), '[]'::jsonb);
end; $$;

create or replace function public.admin_update_team(p_id uuid, p_name text, p_state text)
returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
    perform admin_guard();
    update doubles_teams set name = coalesce(nullif(trim(p_name), ''), name),
                             state = coalesce(p_state, state), updated_at = now()
     where id = p_id;
    perform admin_log('doubles_team.update', p_name, jsonb_build_object('team', p_id, 'state', p_state));
end; $$;

create or replace function public.admin_remove_team_member(p_member uuid)
returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare m record;
begin
    perform admin_guard();
    select tm.*, p.display_name into m from doubles_team_members tm join profiles p on p.id = tm.player_id where tm.id = p_member;
    perform set_config('volee.admin_override', 'on', true);
    delete from doubles_team_members where id = p_member;
    perform admin_log('doubles_team.remove_member', m.display_name, jsonb_build_object('team', m.team_id));
end; $$;

-- The roster lock lets admin removals through.
do $$
declare src text := pg_get_functiondef('public.doubles_team_members_lock_roster()'::regprocedure);
begin
    if position('volee.admin_override' in src) = 0 then
        execute replace(src, 'begin
    target_team := coalesce(new.team_id, old.team_id);',
        'begin
    if current_setting(''volee.admin_override'', true) = ''on'' then
        return coalesce(new, old);
    end if;
    target_team := coalesce(new.team_id, old.team_id);');
    end if;
end $$;

create or replace function public.admin_flex_requests()
returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
    perform admin_guard();
    return coalesce((select jsonb_agg(row_to_json(x) order by x.scheduled_for desc) from (
        select r.id, r.state, r.scheduled_for, r.location_name, r.city, r.is_mixed,
               (select display_name from profiles where id = r.created_by) as posted_by
          from doubles_flex_requests r order by r.scheduled_for desc limit 150) x), '[]'::jsonb);
end; $$;

create or replace function public.admin_cancel_flex(p_id uuid)
returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
    perform admin_guard();
    update doubles_flex_requests set state = 'cancelled', updated_at = now() where id = p_id and state = 'open';
    perform admin_log('flex.cancel', p_id::text, '{}'::jsonb);
end; $$;

-- ---------------------------------------------------------------------------
-- 6. Announcements
-- ---------------------------------------------------------------------------
alter table public.doubles_notifications drop constraint doubles_notifications_kind_check;
alter table public.doubles_notifications add constraint doubles_notifications_kind_check
    check (kind = any (array[
        'partner_invite','partner_accepted','partner_declined','team_confirmed','team_dissolved',
        'invite_expired','challenge_received','challenge_accepted','challenge_declined',
        'score_reported','score_confirmed','score_disputed','flex_request','flex_response',
        'flex_filled','season_reg_open','season_reg_midpoint','season_reg_closing',
        'season_reg_closed','invite_claimed','family_kid_turning_18','family_transfer',
        'team_inactive','announcement']));

-- p_audience: everyone | adults | juniors | families (managing parents) | city | player
-- p_send = false returns only the count, so the site can show "This goes to N people".
create or replace function public.admin_announce(p_audience text, p_city text, p_player uuid,
                                                 p_title text, p_body text, p_send boolean)
returns integer language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare r record; n int := 0;
begin
    perform admin_guard();
    if p_send and (coalesce(trim(p_title), '') = '' or coalesce(trim(p_body), '') = '') then
        raise exception 'Add a title and a message.' using errcode = 'check_violation';
    end if;
    if length(p_title) > 60 or length(p_body) > 300 then
        raise exception 'Keep the title under 60 characters and the message under 300.' using errcode = 'check_violation';
    end if;
    for r in
        select p.id from profiles p join auth.users u on u.id = p.id
         where (p_audience = 'player' and p.id = p_player)
            or (p_audience <> 'player' and u.email not like '%@volee.test'
                and u.banned_until is null
                and case p_audience
                      when 'everyone' then true
                      when 'adults'   then not coalesce(p.is_managing_parent, false)
                                           and not profile_is_minor(p.date_of_birth, p.tier, p.ntrp, p.is_managing_parent)
                      when 'juniors'  then not coalesce(p.is_managing_parent, false)
                                           and profile_is_minor(p.date_of_birth, p.tier, p.ntrp, p.is_managing_parent)
                      when 'families' then coalesce(p.is_managing_parent, false)
                      when 'city'     then p.city ilike '%' || coalesce(p_city, '') || '%' and coalesce(p_city, '') <> ''
                      else false end)
    loop
        n := n + 1;
        if p_send then
            perform doubles_notify(r.id, 'announcement', trim(p_title), trim(p_body),
                                   jsonb_build_object('type', 'announcement'), false);
        end if;
    end loop;
    if p_send then
        perform admin_log('announce', p_title, jsonb_build_object('audience', p_audience, 'city', p_city, 'player', p_player, 'body', p_body, 'recipients', n));
    end if;
    return n;
end; $$;

-- ---------------------------------------------------------------------------
-- Grants
-- ---------------------------------------------------------------------------
do $$
declare f text;
begin
    foreach f in array array[
        'admin_activity()', 'admin_singles_seasons()', 'admin_save_singles_season(uuid, text, date, date)',
        'admin_delete_singles_season(uuid)', 'admin_update_player(uuid, jsonb)', 'admin_suspend_player(uuid, text)',
        'admin_unsuspend_player(uuid)', 'admin_set_admin(uuid, boolean)', 'admin_player_flags(uuid)',
        'admin_singles_matches()', 'admin_singles_challenges()', 'admin_cancel_challenge(uuid, text)',
        'admin_accept_proposed_score(uuid)', 'admin_void_match(uuid, text)', 'admin_doubles_matches()',
        'admin_void_doubles_match(uuid, text)', 'admin_cancel_doubles_challenge(uuid, text)',
        'admin_create_doubles_season(text, text, date, date, date, date, date, text[], boolean)',
        'admin_update_doubles_season(uuid, text, date, date, date, date, date)', 'admin_add_ladder(uuid, text)',
        'admin_doubles_teams(uuid)', 'admin_update_team(uuid, text, text)', 'admin_remove_team_member(uuid)',
        'admin_flex_requests()', 'admin_cancel_flex(uuid)', 'admin_announce(text, text, uuid, text, text, boolean)'
    ] loop
        execute format('revoke all on function public.%s from public, anon', f);
        execute format('grant execute on function public.%s to authenticated', f);
    end loop;
    revoke all on function public.admin_guard() from public, anon;
    grant execute on function public.admin_guard() to authenticated;
    revoke all on function public.admin_log(text, text, jsonb) from public, anon, authenticated;
end $$;

commit;
