-- ============================================================================
-- Admin website read/act functions (John 2026-10-24)
-- ============================================================================
-- The admin site (separate static site) signs in with a normal Volee account
-- and calls these. Every one checks app_is_admin() itself and returns null or
-- raises for anyone else, so the page holds no secrets. Test accounts
-- (@volee.test) are counted separately so the numbers reflect real players.

begin;

create or replace function public.admin_dashboard()
returns jsonb
language plpgsql
stable security definer
set search_path to 'public', 'pg_temp'
as $$
declare
    r jsonb;
begin
    if not app_is_admin() then
        raise exception 'Admins only.' using errcode = '42501';
    end if;

    with real_users as (
        select p.*, u.email, u.last_sign_in_at, u.created_at as joined_at
          from profiles p join auth.users u on u.id = p.id
         where u.email not like '%@volee.test'
    )
    select jsonb_build_object(
        'players', (select count(*) from real_users where not coalesce(is_managing_parent, false)),
        'adults', (select count(*) from real_users where not coalesce(is_managing_parent, false)
                     and not profile_is_minor(date_of_birth, tier, ntrp, is_managing_parent)),
        'juniors', (select count(*) from real_users where not coalesce(is_managing_parent, false)
                     and profile_is_minor(date_of_birth, tier, ntrp, is_managing_parent)),
        'managing_parents', (select count(*) from real_users where coalesce(is_managing_parent, false)),
        'signups_7d', (select count(*) from real_users where joined_at > now() - interval '7 days'),
        'signups_30d', (select count(*) from real_users where joined_at > now() - interval '30 days'),
        'active_7d', (select count(*) from real_users where last_sign_in_at > now() - interval '7 days'),
        'active_30d', (select count(*) from real_users where last_sign_in_at > now() - interval '30 days'),
        'signups_by_week', (
            select coalesce(jsonb_agg(jsonb_build_object('week', w, 'n', n) order by w), '[]'::jsonb)
              from (select date_trunc('week', joined_at)::date w, count(*) n
                      from real_users where joined_at > now() - interval '12 weeks' group by 1) x),
        'singles_matches_total', (select count(*) from matches m where m.status = 'completed' or m.status = 'confirmed'),
        'singles_matches_30d', (select count(*) from matches m where coalesce(m.played_at, m.created_at) > now() - interval '30 days'),
        'challenges_pending', (select count(*) from challenges where status in ('pending', 'counter_offered')),
        'challenges_upcoming', (select count(*) from challenges where status = 'accepted' and scheduled_for > now()),
        'open_challenges', (select count(*) from challenges where challenge_type = 'open' and status = 'pending'
                              and (scheduled_for is null or scheduled_for > now())),
        'doubles_teams', (select count(*) from doubles_teams where state = 'confirmed'),
        'flex_open', (select count(*) from doubles_flex_requests where state = 'open' and scheduled_for > now()),
        'push_devices', (select count(*) from push_tokens),
        'push_players', (select count(distinct user_id) from push_tokens),
        'reports_open', (select count(*) from reports where not coalesce(resolved, false)),
        'feedback_30d', (select count(*) from feedback where created_at > now() - interval '30 days'),
        'singles_season', jsonb_build_object(
            'starts_on', singles_season_start(current_date),
            'ends_on', (singles_season_start(current_date) + interval '4 months')::date,
            'number', (select count(*) from generate_series('2026-03-01'::date, singles_season_start(current_date), interval '4 months')))
    ) into r;
    return r;
end;
$$;

create or replace function public.admin_find_players(p_q text)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public', 'pg_temp'
as $$
begin
    if not app_is_admin() then
        raise exception 'Admins only.' using errcode = '42501';
    end if;
    if coalesce(trim(p_q), '') = '' then
        return '[]'::jsonb;
    end if;
    return coalesce((
        select jsonb_agg(row_to_json(x) order by x.display_name)
          from (
            select p.id, p.display_name, p.username, u.email, p.city, p.gender, p.ntrp, p.tier,
                   date_part('year', age(p.date_of_birth))::int as age,
                   profile_is_minor(p.date_of_birth, p.tier, p.ntrp, p.is_managing_parent) as minor,
                   coalesce(p.is_managing_parent, false) as managing,
                   coalesce(p.is_hidden, false) as hidden,
                   u.email like '%@volee.test' as test_account,
                   u.created_at as joined_at, u.last_sign_in_at
              from profiles p join auth.users u on u.id = p.id
             where p.display_name ilike '%' || p_q || '%'
                or p.username::text ilike '%' || p_q || '%'
                or u.email ilike '%' || p_q || '%'
             order by p.display_name
             limit 25) x), '[]'::jsonb);
end;
$$;

create or replace function public.admin_player(p_id uuid)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public', 'pg_temp'
as $$
declare
    r jsonb;
begin
    if not app_is_admin() then
        raise exception 'Admins only.' using errcode = '42501';
    end if;
    select jsonb_build_object(
        'profile', (select row_to_json(x) from (
            select p.id, p.display_name, p.username, u.email, p.city, p.gender, p.ntrp, p.ntrp_source, p.tier,
                   p.date_of_birth, profile_is_minor(p.date_of_birth, p.tier, p.ntrp, p.is_managing_parent) as minor,
                   p.rating, p.rating_deviation, p.last_ranked_match_at, p.no_show_count,
                   coalesce(p.is_managing_parent, false) as managing, coalesce(p.is_hidden, false) as hidden,
                   u.created_at as joined_at, u.last_sign_in_at,
                   exists (select 1 from push_tokens t where t.user_id = p.id) as has_push
              from profiles p join auth.users u on u.id = p.id where p.id = p_id) x),
        'record', (select jsonb_build_object(
            'wins', count(*) filter (where m.winner = p_id),
            'losses', count(*) filter (where m.winner is not null and m.winner <> p_id))
            from matches m where p_id in (m.p1, m.p2)),
        'recent_challenges', (select coalesce(jsonb_agg(row_to_json(x) order by x.created_at desc), '[]'::jsonb) from (
            select c.id, c.status, c.challenge_type, c.scheduled_for, c.created_at,
                   (select display_name from profiles where id = case when c.from_user = p_id then c.to_user else c.from_user end) as opponent
              from challenges c where p_id in (c.from_user, c.to_user)
             order by c.created_at desc limit 10) x),
        'reports_against', (select coalesce(jsonb_agg(row_to_json(x)), '[]'::jsonb) from (
            select r.id, r.reason, r.note, r.created_at, r.resolved,
                   (select display_name from profiles where id = r.reporter_id) as reporter
              from reports r where r.reported_id = p_id order by r.created_at desc limit 20) x),
        'blocked_by', (select count(*) from blocks where blocked_id = p_id),
        'doubles_teams', (select coalesce(jsonb_agg(row_to_json(x)), '[]'::jsonb) from (
            select t.name, t.state, m.status as member_status
              from doubles_team_members m join doubles_teams t on t.id = m.team_id
             where m.player_id = p_id) x),
        'family', (select row_to_json(x) from (
            select g.name, g.subscription_status, fm.role
              from family_members fm join family_groups g on g.id = fm.family_id
             where fm.user_id = p_id limit 1) x)
    ) into r;
    return r;
end;
$$;

create or replace function public.admin_reports()
returns jsonb
language plpgsql
stable security definer
set search_path to 'public', 'pg_temp'
as $$
begin
    if not app_is_admin() then
        raise exception 'Admins only.' using errcode = '42501';
    end if;
    return coalesce((select jsonb_agg(row_to_json(x) order by x.resolved, x.created_at desc) from (
        select r.id, r.reason, r.note, r.created_at, coalesce(r.resolved, false) as resolved, r.resolution_note,
               r.reported_id, (select display_name from profiles where id = r.reported_id) as reported,
               (select display_name from profiles where id = r.reporter_id) as reporter
          from reports r order by r.created_at desc limit 100) x), '[]'::jsonb);
end;
$$;

create or replace function public.admin_resolve_report(p_id uuid, p_note text)
returns void
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $$
begin
    if not app_is_admin() then
        raise exception 'Admins only.' using errcode = '42501';
    end if;
    update reports set resolved = true, resolution_note = nullif(trim(p_note), '') where id = p_id;
end;
$$;

create or replace function public.admin_feedback()
returns jsonb
language plpgsql
stable security definer
set search_path to 'public', 'pg_temp'
as $$
begin
    if not app_is_admin() then
        raise exception 'Admins only.' using errcode = '42501';
    end if;
    return coalesce((select jsonb_agg(row_to_json(x) order by x.created_at desc) from (
        select f.id, f.message, f.app_version, f.created_at,
               (select display_name from profiles where id = f.user_id) as player
          from feedback f order by f.created_at desc limit 100) x), '[]'::jsonb);
end;
$$;

do $$
declare f text;
begin
    foreach f in array array['admin_dashboard()', 'admin_find_players(text)', 'admin_player(uuid)',
                             'admin_reports()', 'admin_resolve_report(uuid, text)', 'admin_feedback()'] loop
        execute format('revoke all on function public.%s from public, anon', f);
        execute format('grant execute on function public.%s to authenticated', f);
    end loop;
end $$;

commit;
