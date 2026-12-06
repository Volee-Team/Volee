-- BASELINE: production's schema (structure only, no rows), taken with
-- `supabase db dump --linked` on 2026-12-05 (Postgres 17.6).
--
-- NEVER APPLY THIS TO THE LINKED (PRODUCTION) PROJECT. Production already has
-- this schema. It exists so `supabase db reset` can rebuild a LOCAL / CI
-- database. Do not run `supabase db push` in this repo: production's
-- migration history does not list this file, so a push would try to replay
-- it there. (Recording it as applied on production is a production write and
-- waits for John: supabase migration repair --status applied 20261206000000 20261206000001 --linked.)
--
-- Left out by db dump, on purpose or by design:
--   pg_cron jobs (8 on production: weekly_activity_decay, auto_accept_stale_scores,
--     doubles_settle_registrations, doubles_auto_confirm_stale_scores,
--     doubles_season_tick, family_kids_turning_18, doubles_expire_stale_challenges,
--     doubles_nudge_inactive_teams). Their cron.schedule calls live in
--     supabase/migrations_archive/. Nothing is scheduled locally.
--   Vault secret push_shared_secret. doubles_push_dispatch() skips sending
--     without it. Never put the real secret in a local vault: the function
--     posts to the production send-push URL.
--   Storage buckets and policies: see 20261206000001_baseline_storage.sql.
--
-- The local Supabase image grants anon/authenticated/service_role ALL on every
-- new object in public by default, and pg_dump only writes grants relative to
-- Postgres's own defaults. Without the three lines below, a rebuilt database
-- hands anon functions and tables production keeps private (found in review,
-- 2026-12-06). The dump's own ALTER DEFAULT PRIVILEGES block near the end puts
-- production's defaults back.
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON FUNCTIONS FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon, authenticated, service_role;




SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;


CREATE EXTENSION IF NOT EXISTS "pg_cron" WITH SCHEMA "pg_catalog";






CREATE EXTENSION IF NOT EXISTS "pg_net" WITH SCHEMA "extensions";






COMMENT ON SCHEMA "public" IS 'standard public schema';



CREATE EXTENSION IF NOT EXISTS "citext" WITH SCHEMA "public";






CREATE EXTENSION IF NOT EXISTS "pg_stat_statements" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "pgcrypto" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "postgis" WITH SCHEMA "public";






CREATE EXTENSION IF NOT EXISTS "supabase_vault" WITH SCHEMA "vault";






CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA "extensions";






CREATE OR REPLACE FUNCTION "public"."accept_counter_challenge"("p_challenge_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
BEGIN
    UPDATE challenges
    SET status                     = 'accepted',
        scheduled_for              = counter_offer_date,
        location_name              = COALESCE(counter_offer_location, location_name),
        location_lat               = COALESCE(counter_offer_location_lat, location_lat),
        location_lng               = COALESCE(counter_offer_location_lng, location_lng),
        counter_offer_date         = NULL,
        counter_offer_message      = NULL,
        counter_offer_location     = NULL,
        counter_offer_location_lat = NULL,
        counter_offer_location_lng = NULL
    WHERE id = p_challenge_id
      AND status = 'counter_offered'
      AND (from_user = auth.uid() OR to_user = auth.uid());
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Challenge not found, not counter_offered, or you are not a participant';
    END IF;
END;
$$;


ALTER FUNCTION "public"."accept_counter_challenge"("p_challenge_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."accept_open_challenge"("p_challenge_id" "uuid", "p_user_id" "uuid", "p_chosen_time" timestamp with time zone DEFAULT NULL::timestamp with time zone, "p_chosen_end_time" timestamp with time zone DEFAULT NULL::timestamp with time zone) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_start timestamptz;
    v_end   timestamptz;
    v_uid   uuid := auth.uid();
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'accept_open_challenge: authentication required';
    END IF;
    -- The client passes its own id as p_user_id. Never let a caller
    -- accept an open challenge on someone else's behalf: the acceptor is
    -- always auth.uid().
    IF p_user_id IS NOT NULL AND p_user_id <> v_uid THEN
        RAISE EXCEPTION 'accept_open_challenge: cannot accept on behalf of another user';
    END IF;

    IF p_chosen_time IS NOT NULL THEN
        SELECT scheduled_for, scheduled_for_end INTO v_start, v_end
          FROM challenges WHERE id = p_challenge_id;
        IF v_end IS NOT NULL
           AND (p_chosen_time < v_start - INTERVAL '1 minute'
                OR p_chosen_time > v_end + INTERVAL '1 minute') THEN
            RAISE EXCEPTION 'Chosen time is outside the poster''s available window';
        END IF;
    END IF;

    -- Data-integrity check only: end must come after start. The OLD
    -- "would end past availability window" rejection is intentionally
    -- gone - per Tara 2026-05-14, accepting near the end of the window
    -- is allowed even if the implied match length spills past the
    -- poster's stated end. The two players coordinate the actual finish
    -- time in person.
    IF p_chosen_end_time IS NOT NULL AND p_chosen_time IS NOT NULL THEN
        IF p_chosen_end_time <= p_chosen_time THEN
            RAISE EXCEPTION 'Chosen end time must be after the chosen start time';
        END IF;
    END IF;

    UPDATE challenges
       SET status            = 'accepted',
           to_user           = v_uid,
           scheduled_for     = COALESCE(p_chosen_time, scheduled_for),
           scheduled_for_end = CASE
               WHEN p_chosen_end_time IS NOT NULL THEN p_chosen_end_time
               WHEN p_chosen_time IS NOT NULL     THEN NULL
               ELSE scheduled_for_end
           END
     WHERE id             = p_challenge_id
       AND challenge_type = 'open'
       AND status         = 'pending'
       AND from_user     != v_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Open challenge not found, already accepted, or you are the poster';
    END IF;
END;
$$;


ALTER FUNCTION "public"."accept_open_challenge"("p_challenge_id" "uuid", "p_user_id" "uuid", "p_chosen_time" timestamp with time zone, "p_chosen_end_time" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."accept_terms"("p_for_user" "uuid" DEFAULT NULL::"uuid") RETURNS timestamp with time zone
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_caller uuid := auth.uid();
    v_target uuid;
    v_at     timestamptz;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;

    v_target := coalesce(p_for_user, v_caller);

    -- Accepting for someone else is only ever a parent doing it for a child
    -- in their own family. Anything else is refused rather than trusted.
    --
    -- family_members.role is 'owner' | 'kid' — not 'parent', which is what I
    -- assumed before checking the data.
    if v_target <> v_caller then
        if not exists (
            select 1
              from public.family_members parent
              join public.family_members child on child.family_id = parent.family_id
             where parent.user_id = v_caller
               and parent.role = 'owner'
               and child.user_id = v_target
               and child.role = 'kid'
        ) then
            raise exception 'You can only accept on behalf of a child in your own family.'
                using errcode = '42501';
        end if;
    end if;

    -- coalesce keeps the FIRST acceptance, so this is idempotent and never
    -- rewrites when someone actually agreed.
    update public.profiles
       set terms_accepted_at = coalesce(terms_accepted_at, now())
     where id = v_target
    returning terms_accepted_at into v_at;

    return v_at;
end;
$$;


ALTER FUNCTION "public"."accept_terms"("p_for_user" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."accept_terms"("p_for_user" "uuid") IS 'Records acceptance of the "Before You Play" disclosures. Defaults to the caller; a parent may pass a child in their own family group, which is what the family signup flow does. Idempotent.';



CREATE OR REPLACE FUNCTION "public"."admin_accept_proposed_score"("p_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_accept_proposed_score"("p_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_ack_alert"("p_alert" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    perform public.app_require_admin();
    update public.doubles_admin_alerts set acknowledged_at = now()
     where id = p_alert and acknowledged_at is null;
end;
$$;


ALTER FUNCTION "public"."admin_ack_alert"("p_alert" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_activity"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    perform admin_guard();
    return coalesce((select jsonb_agg(row_to_json(x) order by x.created_at desc) from (
        select a.created_at, a.action, a.target, a.detail,
               coalesce((select display_name from profiles where id = a.admin_id), 'system') as admin
          from admin_actions a order by a.created_at desc limit 200) x), '[]'::jsonb);
end; $$;


ALTER FUNCTION "public"."admin_activity"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_add_ladder"("p_season" "uuid", "p_region" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_add_ladder"("p_season" "uuid", "p_region" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_alerts"() RETURNS "jsonb"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select case when public.app_is_admin() then coalesce((
        select jsonb_agg(jsonb_build_object(
            'id', a.id, 'kind', a.kind, 'detail', a.detail,
            'created_at', a.created_at, 'acknowledged_at', a.acknowledged_at)
            order by a.acknowledged_at nulls first, a.created_at desc)
          from public.doubles_admin_alerts a), '[]'::jsonb)
    else null end;
$$;


ALTER FUNCTION "public"."admin_alerts"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_announce"("p_audience" "text", "p_city" "text", "p_player" "uuid", "p_title" "text", "p_body" "text", "p_send" boolean) RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_announce"("p_audience" "text", "p_city" "text", "p_player" "uuid", "p_title" "text", "p_body" "text", "p_send" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_cancel_challenge"("p_id" "uuid", "p_reason" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare c record;
begin
    perform admin_guard();
    select * into c from challenges where id = p_id;
    if c.id is null then raise exception 'No such challenge.'; end if;
    if c.status = 'completed' then raise exception 'That match is already completed; void the match instead.'; end if;
    update challenges set status = 'cancelled', updated_at = now() where id = p_id;
    perform admin_log('challenge.cancel', p_id::text, jsonb_build_object('reason', p_reason, 'was', c.status));
end; $$;


ALTER FUNCTION "public"."admin_cancel_challenge"("p_id" "uuid", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_cancel_doubles_challenge"("p_id" "uuid", "p_reason" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    perform admin_guard();
    update doubles_challenges set state = 'cancelled', updated_at = now()
     where id = p_id and state not in ('confirmed', 'cancelled');
    perform admin_log('doubles_challenge.cancel', p_id::text, jsonb_build_object('reason', p_reason));
end; $$;


ALTER FUNCTION "public"."admin_cancel_doubles_challenge"("p_id" "uuid", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_cancel_flex"("p_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    perform admin_guard();
    update doubles_flex_requests set state = 'cancelled', updated_at = now() where id = p_id and state = 'open';
    perform admin_log('flex.cancel', p_id::text, '{}'::jsonb);
end; $$;


ALTER FUNCTION "public"."admin_cancel_flex"("p_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_create_doubles_season"("p_name" "text", "p_bracket" "text", "p_registration_opens_on" "date", "p_registration_closes_on" "date", "p_late_registration_ends_on" "date", "p_starts_on" "date", "p_ends_on" "date", "p_regions" "text"[], "p_managed" boolean) RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_create_doubles_season"("p_name" "text", "p_bracket" "text", "p_registration_opens_on" "date", "p_registration_closes_on" "date", "p_late_registration_ends_on" "date", "p_starts_on" "date", "p_ends_on" "date", "p_regions" "text"[], "p_managed" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_dashboard"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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
        'singles_season', current_singles_season()
    ) into r;
    return r;
end;
$$;


ALTER FUNCTION "public"."admin_dashboard"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_delete_singles_season"("p_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_delete_singles_season"("p_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_doubles_matches"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_doubles_matches"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_doubles_teams"("p_season" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    perform admin_guard();
    return coalesce((select jsonb_agg(row_to_json(x) order by x.ladder, x.name) from (
        select t.id, t.name, t.state, l.gender || ' · ' || l.region as ladder,
               (select coalesce(jsonb_agg(jsonb_build_object('member_id', m.id, 'name', p.display_name, 'role', m.role, 'status', m.status) order by m.role, p.display_name), '[]'::jsonb)
                  from doubles_team_members m join profiles p on p.id = m.player_id where m.team_id = t.id) as roster
          from doubles_teams t join doubles_ladders l on l.id = t.ladder_id
         where l.season_id = p_season) x), '[]'::jsonb);
end; $$;


ALTER FUNCTION "public"."admin_doubles_teams"("p_season" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_feedback"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_feedback"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_find_players"("p_q" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_find_players"("p_q" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_flex_requests"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    perform admin_guard();
    return coalesce((select jsonb_agg(row_to_json(x) order by x.scheduled_for desc) from (
        select r.id, r.state, r.scheduled_for, r.location_name, r.city, r.is_mixed,
               (select display_name from profiles where id = r.created_by) as posted_by
          from doubles_flex_requests r order by r.scheduled_for desc limit 150) x), '[]'::jsonb);
end; $$;


ALTER FUNCTION "public"."admin_flex_requests"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_get_setting"("p_key" "text") RETURNS "text"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select case when public.app_is_admin()
                then (select value from public.app_settings where key = p_key)
                else null end;
$$;


ALTER FUNCTION "public"."admin_get_setting"("p_key" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_guard"() RETURNS "void"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    if not app_is_admin() then
        raise exception 'Admins only.' using errcode = '42501';
    end if;
end; $$;


ALTER FUNCTION "public"."admin_guard"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_kids_turning_18"() RETURNS "jsonb"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select case when public.app_is_admin() then coalesce((
        select jsonb_agg(jsonb_build_object(
            'kid', p.display_name, 'dob', p.date_of_birth,
            'turns18', (p.date_of_birth + interval '18 years')::date,
            'owner', po.display_name,
            'bucket', case
                when (p.date_of_birth + interval '18 years')::date > current_date + interval '30 days' then 'later'
                when (p.date_of_birth + interval '18 years')::date >= current_date - interval '365 days' then 'alert'
                else 'legacy_adult' end)
            order by p.date_of_birth desc)
          from public.family_members fm
          join public.family_groups fg on fg.id = fm.family_id
          join public.profiles p  on p.id = fm.user_id
          left join public.profiles po on po.id = fg.owner_id
         where fm.role = 'kid' and p.date_of_birth is not null
           and (p.date_of_birth + interval '18 years')::date <= current_date + interval '60 days'
    ), '[]'::jsonb) else null end;
$$;


ALTER FUNCTION "public"."admin_kids_turning_18"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_launch_season"("p_name" "text", "p_starts_on" "date", "p_regions" "text"[] DEFAULT NULL::"text"[]) RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    perform public.app_require_admin();
    return public.doubles_season_launch(p_name, p_starts_on, 'adult', p_regions, 4);
end;
$$;


ALTER FUNCTION "public"."admin_launch_season"("p_name" "text", "p_starts_on" "date", "p_regions" "text"[]) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_log"("p_action" "text", "p_target" "text", "p_detail" "jsonb" DEFAULT '{}'::"jsonb") RETURNS "void"
    LANGUAGE "sql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    insert into public.admin_actions (admin_id, action, target, detail)
    values (auth.uid(), p_action, p_target, coalesce(p_detail, '{}'::jsonb));
$$;


ALTER FUNCTION "public"."admin_log"("p_action" "text", "p_target" "text", "p_detail" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_ml_scoreboard"() RETURNS "jsonb"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    with r as (
        select scope, a_won::int y,
               least(greatest(glicko_prob, 1e-6), 1 - 1e-6) g,
               least(greatest(margin_prob, 1e-6), 1 - 1e-6) mg,
               least(greatest(model_prob, 1e-6), 1 - 1e-6) mo
          from public.ml_forecasts f
         where resolved_at is not null
           -- Real players only: test accounts (@volee.test) would skew it.
           and not exists (select 1 from auth.users u
                            where u.id in (f.player_a, f.player_b) and u.email like '%@volee.test')
    )
    select case when not public.app_is_admin() then null else jsonb_build_object(
        'forecasts_total', (select count(*) from public.ml_forecasts),
        'note', 'Scores count real players only; forecasts involving @volee.test accounts are recorded but excluded.',
        'resolved', (select count(*) from r),
        'resolved_adult_singles', (select count(*) from r where scope = 'adult_singles'),
        'log_loss', (select jsonb_build_object(
            'glicko', avg(-(y * ln(g) + (1 - y) * ln(1 - g))),
            'margin_glicko', avg(-(y * ln(mg) + (1 - y) * ln(1 - mg))),
            'model', avg(-(y * ln(mo) + (1 - y) * ln(1 - mo))))
            from r where scope = 'adult_singles'),
        'accuracy', (select jsonb_build_object(
            'glicko', avg(((g > 0.5)::int = y)::int),
            'margin_glicko', avg(((mg > 0.5)::int = y)::int),
            'model', avg(((mo > 0.5)::int = y)::int))
            from r where scope = 'adult_singles'),
        'active_model', (select version from public.ml_models where active)
    ) end;
$$;


ALTER FUNCTION "public"."admin_ml_scoreboard"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_player"("p_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_player"("p_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_player_flags"("p_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    perform admin_guard();
    return jsonb_build_object(
        'is_admin', exists (select 1 from app_admins where user_id = p_id),
        'suspension', (select row_to_json(s) from admin_suspensions s where s.player_id = p_id));
end; $$;


ALTER FUNCTION "public"."admin_player_flags"("p_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_remove_team_member"("p_member" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare m record;
begin
    perform admin_guard();
    select tm.*, p.display_name into m from doubles_team_members tm join profiles p on p.id = tm.player_id where tm.id = p_member;
    perform set_config('volee.admin_override', 'on', true);
    delete from doubles_team_members where id = p_member;
    perform admin_log('doubles_team.remove_member', m.display_name, jsonb_build_object('team', m.team_id));
end; $$;


ALTER FUNCTION "public"."admin_remove_team_member"("p_member" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_reports"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_reports"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_resolve_report"("p_id" "uuid", "p_note" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    if not app_is_admin() then
        raise exception 'Admins only.' using errcode = '42501';
    end if;
    update reports set resolved = true, resolution_note = nullif(trim(p_note), '') where id = p_id;
end;
$$;


ALTER FUNCTION "public"."admin_resolve_report"("p_id" "uuid", "p_note" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_run_season_tick"() RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    perform public.app_require_admin();
    return public.doubles_season_tick();
end;
$$;


ALTER FUNCTION "public"."admin_run_season_tick"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_sandbag_summary"() RETURNS "jsonb"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select case when public.app_is_admin() then coalesce((
        select jsonb_agg(to_jsonb(s) order by s.flags_weighted desc, s.last_flagged_at desc)
          from public.doubles_sandbag_summary s), '[]'::jsonb)
    else null end;
$$;


ALTER FUNCTION "public"."admin_sandbag_summary"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_save_singles_season"("p_id" "uuid", "p_name" "text", "p_starts_on" "date", "p_ends_on" "date") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_save_singles_season"("p_id" "uuid", "p_name" "text", "p_starts_on" "date", "p_ends_on" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_seasons"() RETURNS "jsonb"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_seasons"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_set_admin"("p_id" "uuid", "p_on" boolean) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_set_admin"("p_id" "uuid", "p_on" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_set_season_managed"("p_season" "uuid", "p_managed" boolean) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    perform public.app_require_admin();
    update public.doubles_seasons set lifecycle_managed = p_managed, updated_at = now()
     where id = p_season;
end;
$$;


ALTER FUNCTION "public"."admin_set_season_managed"("p_season" "uuid", "p_managed" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_set_season_state"("p_season" "uuid", "p_state" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_set_season_state"("p_season" "uuid", "p_state" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_set_setting"("p_key" "text", "p_value" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    perform public.app_require_admin();
    insert into public.app_settings (key, value, updated_at) values (p_key, p_value, now())
    on conflict (key) do update set value = excluded.value, updated_at = now();
end;
$$;


ALTER FUNCTION "public"."admin_set_setting"("p_key" "text", "p_value" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_shift_season"("p_season" "uuid", "p_days" integer) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_shift_season"("p_season" "uuid", "p_days" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_singles_challenges"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_singles_challenges"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_singles_matches"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    perform admin_guard();
    return coalesce((select jsonb_agg(row_to_json(x) order by x.played_at desc nulls last) from (
        select m.id, m.status, m.score, m.is_ranked, coalesce(m.played_at, m.created_at) as played_at,
               (select display_name from profiles where id = m.p1) as player_1,
               (select display_name from profiles where id = m.p2) as player_2,
               (select display_name from profiles where id = m.winner) as winner
          from matches m order by coalesce(m.played_at, m.created_at) desc limit 150) x), '[]'::jsonb);
end; $$;


ALTER FUNCTION "public"."admin_singles_matches"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_singles_seasons"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    perform admin_guard();
    return coalesce((select jsonb_agg(jsonb_build_object(
        'id', s.id, 'name', s.name, 'starts_on', s.starts_on, 'ends_on', s.ends_on,
        'number', (select count(*) from singles_seasons s2 where s2.starts_on <= s.starts_on),
        'status', case when current_date < s.starts_on then 'upcoming'
                       when current_date >= s.ends_on then 'finished' else 'current' end)
        order by s.starts_on) from singles_seasons s), '[]'::jsonb);
end; $$;


ALTER FUNCTION "public"."admin_singles_seasons"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_suspend_player"("p_id" "uuid", "p_reason" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'auth', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_suspend_player"("p_id" "uuid", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_unsuspend_player"("p_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'auth', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_unsuspend_player"("p_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_update_doubles_season"("p_id" "uuid", "p_name" "text", "p_registration_opens_on" "date", "p_registration_closes_on" "date", "p_late_registration_ends_on" "date", "p_starts_on" "date", "p_ends_on" "date") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_update_doubles_season"("p_id" "uuid", "p_name" "text", "p_registration_opens_on" "date", "p_registration_closes_on" "date", "p_late_registration_ends_on" "date", "p_starts_on" "date", "p_ends_on" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_update_player"("p_id" "uuid", "p_patch" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."admin_update_player"("p_id" "uuid", "p_patch" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_update_team"("p_id" "uuid", "p_name" "text", "p_state" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    perform admin_guard();
    update doubles_teams set name = coalesce(nullif(trim(p_name), ''), name),
                             state = coalesce(p_state, state), updated_at = now()
     where id = p_id;
    perform admin_log('doubles_team.update', p_name, jsonb_build_object('team', p_id, 'state', p_state));
end; $$;


ALTER FUNCTION "public"."admin_update_team"("p_id" "uuid", "p_name" "text", "p_state" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_void_doubles_match"("p_id" "uuid", "p_reason" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    perform admin_guard();
    update doubles_matches set status = 'void' where id = p_id;
    perform admin_log('doubles_match.void', p_id::text, jsonb_build_object('reason', p_reason));
end; $$;


ALTER FUNCTION "public"."admin_void_doubles_match"("p_id" "uuid", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_void_match"("p_id" "uuid", "p_reason" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    perform admin_guard();
    update matches set status = 'void' where id = p_id;
    perform admin_log('match.void', p_id::text, jsonb_build_object('reason', p_reason));
end; $$;


ALTER FUNCTION "public"."admin_void_match"("p_id" "uuid", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."adult_transition_status"() RETURNS "jsonb"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
  select jsonb_build_object(
           'due', profile_adult_transition_due(date_of_birth, tier, ntrp, is_managing_parent),
           'gender', gender)
    from profiles where id = auth.uid();
$$;


ALTER FUNCTION "public"."adult_transition_status"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."app_is_admin"() RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select exists (select 1 from public.app_admins where user_id = auth.uid());
$$;


ALTER FUNCTION "public"."app_is_admin"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."app_require_admin"() RETURNS "void"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    if not public.app_is_admin() then
        raise exception 'Admins only.' using errcode = '42501';
    end if;
end;
$$;


ALTER FUNCTION "public"."app_require_admin"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."apply_activity_decay"() RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_scale     CONSTANT numeric := 173.7178;
    v_count     int := 0;
    v_p         record;
    v_new_rating int;
    v_new_rd    numeric;
    v_new_tier  int;
    v_new_ntrp  numeric(2,1);
BEGIN
    FOR v_p IN
        SELECT id, rating, rating_deviation, rating_volatility, tier, ntrp
          FROM profiles
         WHERE is_managing_parent IS NOT TRUE
           AND rating > 100
           AND COALESCE(last_ranked_match_at, created_at, NOW()) < NOW() - INTERVAL '4 weeks'
    LOOP
        -- 3%/week drift toward the absolute 100 floor.
        v_new_rating := GREATEST(100, ROUND(100 + (v_p.rating - 100) * 0.97)::int);

        -- Glicko-2 between-period RD widening, capped at 350.
        v_new_rd := LEAST(350, sqrt(
              v_p.rating_deviation  * v_p.rating_deviation
            + v_p.rating_volatility * v_p.rating_volatility * v_scale * v_scale
        ));

        -- Re-bucket (Tara 2026-05-18):
        -- Juniors: tier follows the decayed rating.
        -- Adults:  NTRP stays sticky - decay drifts the internal rating
        --   but the user's USTA bucket doesn't change. Previously
        --   recomputed NTRP from rating, which silently demoted adults
        --   over weeks of inactivity. Adults change their own NTRP via
        --   Settings, applied at the next season boundary.
        IF v_p.ntrp IS NULL THEN
            v_new_tier := CASE
                WHEN v_new_rating < 200 THEN 1
                WHEN v_new_rating < 300 THEN 2
                WHEN v_new_rating < 400 THEN 3
                WHEN v_new_rating < 500 THEN 4
                WHEN v_new_rating < 600 THEN 5
                ELSE 6 END;
            v_new_ntrp := NULL;
        ELSE
            v_new_tier := NULL;
            v_new_ntrp := v_p.ntrp;  -- preserve USTA bucket
        END IF;

        UPDATE profiles SET
            rating            = v_new_rating,
            rating_deviation  = v_new_rd,
            tier              = v_new_tier,
            ntrp              = v_new_ntrp
         WHERE id = v_p.id;

        v_count := v_count + 1;
    END LOOP;

    RETURN v_count;
END;
$$;


ALTER FUNCTION "public"."apply_activity_decay"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."auth_email_taken"("p_email" "text") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select exists (select 1 from auth.users where lower(email) = lower(p_email));
$$;


ALTER FUNCTION "public"."auth_email_taken"("p_email" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."auto_accept_stale_scores"() RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    SET "row_security" TO 'off'
    AS $$
DECLARE
    r RECORD;
    n INT := 0;
BEGIN
    FOR r IN
        SELECT id, proposed_winner, proposed_score
          FROM challenges
         WHERE status = 'score_pending'
           AND score_proposed_at IS NOT NULL
           AND score_proposed_at < NOW() - INTERVAL '24 hours'
           AND proposed_winner IS NOT NULL
    LOOP
        BEGIN
            PERFORM public.report_match_result_impl(r.id, r.proposed_winner, r.proposed_score);
            n := n + 1;
        EXCEPTION WHEN OTHERS THEN
            RAISE WARNING 'auto_accept_stale_scores failed for challenge %: %', r.id, SQLERRM;
        END;
    END LOOP;
    RETURN n;
END;
$$;


ALTER FUNCTION "public"."auto_accept_stale_scores"() OWNER TO "postgres";


COMMENT ON FUNCTION "public"."auto_accept_stale_scores"() IS 'Cron-triggered: any challenge in score_pending older than 24h gets confirmed via report_match_result. Returns count of auto-accepted matches. Tara 2026-05-21.';



CREATE OR REPLACE FUNCTION "public"."can_message"("p_target" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  with me as (
    select case
      when date_of_birth is not null
        then (date_of_birth > (current_date - interval '18 years'))
      else (tier is not null and ntrp is null
            and coalesce(is_managing_parent, false) = false)
    end as is_minor
    from public.profiles where id = auth.uid()
  ),
  tgt as (
    select case
      when date_of_birth is not null
        then (date_of_birth > (current_date - interval '18 years'))
      else (tier is not null and ntrp is null
            and coalesce(is_managing_parent, false) = false)
    end as is_minor
    from public.profiles where id = p_target
  )
  select
    auth.uid() is not null
    and p_target is not null
    and (
      p_target = auth.uid()
      or (
        (select is_minor from me)  is not null
        and (select is_minor from tgt) is not null
        and (select is_minor from me) = (select is_minor from tgt)
        and (
          exists (
            select 1 from public.friendships f
            where f.status = 'accepted'
              and ((f.user_id = auth.uid() and f.friend_id = p_target)
                or (f.user_id = p_target and f.friend_id = auth.uid()))
          )
          or exists (
            select 1 from public.challenges c
            where c.status in ('pending','accepted','counter_offered','score_pending','completed')
              and ((c.from_user = auth.uid() and c.to_user = p_target)
                or (c.from_user = p_target and c.to_user = auth.uid()))
          )
        )
      )
    );
$$;


ALTER FUNCTION "public"."can_message"("p_target" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."challenges_guard_client_update"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
    if current_user not in ('authenticated', 'anon') then
        return new;
    end if;

    new.from_user := old.from_user;
    if old.to_user is not null then
        new.to_user := old.to_user;
    end if;

    if new.status = 'score_pending'
       and (old.status is distinct from 'score_pending'
            or new.proposed_winner is distinct from old.proposed_winner
            or new.proposed_score  is distinct from old.proposed_score) then
        if new.proposed_winner is null
           or new.proposed_winner not in (new.from_user, new.to_user) then
            raise exception 'The winner has to be one of the two players.'
                using errcode = 'check_violation';
        end if;
        new.proposed_by       := auth.uid();
        new.score_proposed_at := now();
    else
        new.proposed_by       := old.proposed_by;
        new.score_proposed_at := old.score_proposed_at;
    end if;

    return new;
end;
$$;


ALTER FUNCTION "public"."challenges_guard_client_update"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."claim_push_token"("p_token" "text", "p_platform" "text" DEFAULT 'ios'::"text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $_$
declare
  uid uuid := auth.uid();
begin
  if uid is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;
  -- APNs tokens are 64 hex chars today; allow some room, reject junk.
  if p_token is null or p_token !~ '^[0-9a-fA-F]{32,200}$' then
    raise exception 'invalid push token' using errcode = '22023';
  end if;

  delete from push_tokens where token = p_token and user_id <> uid;

  insert into push_tokens (user_id, token, platform, updated_at)
  values (uid, p_token, coalesce(p_platform, 'ios'), now())
  on conflict (user_id, token)
  do update set updated_at = now(), platform = excluded.platform;
end;
$_$;


ALTER FUNCTION "public"."claim_push_token"("p_token" "text", "p_platform" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."complete_adult_transition"("p_ntrp" numeric, "p_official" boolean DEFAULT false) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_uid uuid := auth.uid();
    p record;
    v_cancelled int;
begin
    if v_uid is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;
    select * into p from profiles where id = v_uid for update;
    if not profile_adult_transition_due(p.date_of_birth, p.tier, p.ntrp, p.is_managing_parent) then
        raise exception 'Your account isn''t moving to the adult ladder yet.' using errcode = 'check_violation';
    end if;
    if p_ntrp is null or p_ntrp not in (2.0, 2.5, 3.0, 3.5, 4.0, 4.5, 5.0) then
        raise exception 'Pick your NTRP level to finish.' using errcode = 'check_violation';
    end if;

    update profiles
       set ntrp = p_ntrp,
           ntrp_source = case when p_official then 'usta_official' else 'self_rated' end,
           tier = null,
           age_group = null,
           rating = round(p_ntrp * 100)::int,
           rating_deviation = 350,
           gender = case gender when 'Boys' then 'Mens' when 'Girls' then 'Womens' else gender end,
           updated_at = now()
     where id = v_uid;

    -- Open junior challenges can't be played any more. Accepted ones were
    -- scheduled inside the old season; leave those to be reported.
    update challenges c
       set status = 'cancelled'
     where c.status in ('pending', 'counter_offered')
       and (c.from_user = v_uid or c.to_user = v_uid);
    get diagnostics v_cancelled = row_count;

    return jsonb_build_object('ntrp', p_ntrp, 'cancelled_challenges', v_cancelled);
end;
$$;


ALTER FUNCTION "public"."complete_adult_transition"("p_ntrp" numeric, "p_official" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."counter_challenge"("p_challenge_id" "uuid", "p_new_date" timestamp with time zone, "p_message" "text" DEFAULT NULL::"text", "p_location" "text" DEFAULT NULL::"text", "p_location_lat" double precision DEFAULT NULL::double precision, "p_location_lng" double precision DEFAULT NULL::double precision) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
BEGIN
    UPDATE challenges
    SET status                     = 'counter_offered',
        counter_offer_date         = p_new_date,
        counter_offer_message      = p_message,
        counter_offer_location     = p_location,
        counter_offer_location_lat = p_location_lat,
        counter_offer_location_lng = p_location_lng,
        counter_offer_by           = auth.uid()
    WHERE id = p_challenge_id
      AND (from_user = auth.uid() OR to_user = auth.uid());
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Challenge not found or you are not a participant';
    END IF;
END;
$$;


ALTER FUNCTION "public"."counter_challenge"("p_challenge_id" "uuid", "p_new_date" timestamp with time zone, "p_message" "text", "p_location" "text", "p_location_lat" double precision, "p_location_lng" double precision) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."current_singles_season"() RETURNS "jsonb"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select (select jsonb_build_object(
                'id', s.id, 'name', s.name, 'starts_on', s.starts_on, 'ends_on', s.ends_on,
                'number', (select count(*) from singles_seasons s2 where s2.starts_on <= s.starts_on))
              from singles_seasons s
             where s.starts_on <= current_date
             order by s.starts_on desc limit 1);
$$;


ALTER FUNCTION "public"."current_singles_season"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_add_team_member"("p_team_id" "uuid", "p_player_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_add_team_member"("p_team_id" "uuid", "p_player_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_add_team_member"("p_team_id" "uuid", "p_player_id" "uuid") IS 'REQ-R2 late window: invite another player onto a confirmed team. Re-checks REQ-T1/T4/K2. Joins as an alternate so the REQ-K4 rating doesn''t move.';



CREATE OR REPLACE FUNCTION "public"."doubles_auto_confirm_stale_scores"() RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    r record;
    n int := 0;
    v_reporter_team uuid;
    v_other_team    uuid;
begin
    for r in
        select m.id, m.challenge_id, m.reported_by,
               c.challenger_team_id, c.challenged_team_id
          from public.doubles_matches m
          join public.doubles_challenges c on c.id = m.challenge_id
         where m.status = 'pending_confirm'
           and m.reported_at is not null
           and m.reported_at < now() - interval '24 hours'
    loop
        begin
            update public.doubles_matches
               set status = 'confirmed', confirmed_by = null, confirmed_at = now()
             where id = r.id and status = 'pending_confirm';

            update public.doubles_challenges
               set state = 'confirmed', updated_at = now()
             where id = r.challenge_id;

            v_reporter_team := case
                when public.doubles_is_team_member(r.challenger_team_id, r.reported_by)
                    then r.challenger_team_id else r.challenged_team_id end;
            v_other_team := case when v_reporter_team = r.challenger_team_id
                                 then r.challenged_team_id else r.challenger_team_id end;

            perform public.doubles_notify_team(
                v_other_team, 'score_confirmed',
                'Score confirmed automatically',
                'Nobody on your team confirmed or disputed the reported score within 24 hours, so it now counts.',
                jsonb_build_object('type','match','matchId', r.id, 'challengeId', r.challenge_id));

            n := n + 1;
        exception when others then
            raise warning 'doubles_auto_confirm_stale_scores failed for match %: %', r.id, sqlerrm;
        end;
    end loop;
    return n;
end;
$$;


ALTER FUNCTION "public"."doubles_auto_confirm_stale_scores"() OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_auto_confirm_stale_scores"() IS 'Cron: any doubles score left in pending_confirm for 24h is confirmed and counted (PRD F7, John 2026-09-09). Returns the number confirmed.';



CREATE OR REPLACE FUNCTION "public"."doubles_bracket_of"("target" "uuid") RETURNS "text"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select case
    when p.id is null then null
    when auth.uid() is not null
         and p.id <> auth.uid()
         and not coalesce(public.same_bracket_as_me(p.id), false) then null
    when public.profile_is_minor(p.date_of_birth, p.tier, p.ntrp, p.is_managing_parent) then 'junior'
    else 'adult'
  end
  from public.profiles p
  where p.id = target;
$$;


ALTER FUNCTION "public"."doubles_bracket_of"("target" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_bracket_of"("target" "uuid") IS 'Returns ''adult''|''junior'' using the same DOB-first derivation as same_bracket_as_me(). NULL when the profile is missing, so callers fail closed.';



CREATE OR REPLACE FUNCTION "public"."doubles_bracket_of_unhidden"("target" "uuid") RETURNS "text"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select case
    when p.id is null then null
    when case
           when p.date_of_birth is not null
             then (p.date_of_birth > (current_date - interval '18 years'))
           else (p.tier is not null and p.ntrp is null
                 and coalesce(p.is_managing_parent, false) = false)
         end
      then 'junior'
    else 'adult'
  end
  from public.profiles p
  where p.id = target;
$$;


ALTER FUNCTION "public"."doubles_bracket_of_unhidden"("target" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_can_rate_flex"("p_request_id" "uuid", "p_user" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select exists (
        select 1
          from public.doubles_flex_requests r
         where r.id = p_request_id
           and r.state = 'filled'
           -- Nothing records that a Flex match was played (REQ-FP1 removes
           -- score reporting), so the start time passing is the only evidence
           -- available that there is anything to rate.
           and r.scheduled_for < now()
           and (
                r.created_by = p_user
             or r.partner_id = p_user
             or exists (
                    select 1 from public.doubles_flex_responses fr
                     where fr.request_id = r.id
                       and fr.state = 'accepted'
                       and (fr.responder_id = p_user or fr.partner_id = p_user)
                )
           )
    );
$$;


ALTER FUNCTION "public"."doubles_can_rate_flex"("p_request_id" "uuid", "p_user" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_can_rate_match"("p_match_id" "uuid", "p_user" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select exists (
        select 1
          from public.doubles_matches m
          join public.doubles_challenges c on c.id = m.challenge_id
          join public.doubles_team_members tm
            on tm.team_id in (c.challenger_team_id, c.challenged_team_id)
         where m.id = p_match_id
           -- REQ-C5: not a match until the other team agreed it happened.
           and m.status = 'confirmed'
           and tm.player_id = p_user
           and tm.status = 'accepted'
    );
$$;


ALTER FUNCTION "public"."doubles_can_rate_match"("p_match_id" "uuid", "p_user" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_cancel_registration"("p_team_id" "uuid") RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_cancel_registration"("p_team_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_challenges_validate_teams"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    challenger_ladder uuid;
    challenged_ladder uuid;
begin
    select ladder_id into challenger_ladder
      from public.doubles_teams where id = new.challenger_team_id;
    select ladder_id into challenged_ladder
      from public.doubles_teams where id = new.challenged_team_id;

    if challenger_ladder is null or challenged_ladder is null then
        raise exception 'doubles_challenges: one or both teams do not exist'
            using errcode = 'foreign_key_violation';
    end if;

    if challenger_ladder <> challenged_ladder then
        raise exception 'Teams are on different ladders and cannot play a ranked match.'
            using errcode = 'check_violation';
    end if;

    -- Keep the denormalised ladder_id honest.
    new.ladder_id := challenger_ladder;
    return new;
end;
$$;


ALTER FUNCTION "public"."doubles_challenges_validate_teams"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_check_lineup"("p_team_id" "uuid", "p_players" "uuid"[]) RETURNS "void"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_roster int;
    v_valid  int;
begin
    select count(*) into v_roster
      from public.doubles_team_members
     where team_id = p_team_id and status = 'accepted';

    -- A pair has no lineup to choose, so nothing is required of it.
    if v_roster <= 2 then
        -- Audit 2026-11-18: a pair has nothing to choose, but whatever it
        -- sends is stored as the lineup and trusted later (sandbagger flags,
        -- lineup notifications), so it may only name the team's own members.
        if p_players is not null and (
               array_length(p_players, 1) > 2
            or exists (select 1 from unnest(p_players) x
                        where not exists (select 1 from public.doubles_team_members
                                           where team_id = p_team_id and status = 'accepted'
                                             and player_id = x))) then
            raise exception 'Both players have to be on your team.' using errcode = 'check_violation';
        end if;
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


ALTER FUNCTION "public"."doubles_check_lineup"("p_team_id" "uuid", "p_players" "uuid"[]) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_close_season"("p_season" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_close_season"("p_season" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_expire_stale_challenges"() RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    r record;
    n int := 0;
    v_them text;
begin
    for r in
        select c.id, c.challenger_team_id, c.challenged_team_id, c.scheduled_for
          from public.doubles_challenges c
         where c.state = 'sent'
           and (c.created_at < now() - interval '7 days'
                or (c.scheduled_for is not null and c.scheduled_for < now()))
    loop
        begin
            update public.doubles_challenges
               set state = 'expired', updated_at = now()
             where id = r.id and state = 'sent';

            select coalesce(name, 'The other team') into v_them
              from public.doubles_teams where id = r.challenged_team_id;

            perform public.doubles_notify_team(
                r.challenger_team_id, 'challenge_declined',
                'Challenge expired',
                v_them || ' didn''t answer in time, so the challenge has expired. You can send another.',
                jsonb_build_object('type','challenge','challengeId', r.id));
            n := n + 1;
        exception when others then
            raise warning 'doubles_expire_stale_challenges failed for %: %', r.id, sqlerrm;
        end;
    end loop;
    return n;
end;
$$;


ALTER FUNCTION "public"."doubles_expire_stale_challenges"() OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_expire_stale_challenges"() IS 'Cron: a sent doubles challenge expires once its proposed time passes or it is 7 days old. Challenger team notified.';



CREATE OR REPLACE FUNCTION "public"."doubles_flag_sandbagger"("p_match_id" "uuid", "p_player_id" "uuid", "p_reason" "text" DEFAULT NULL::"text") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_caller   uuid := auth.uid();
    v_season   uuid;
    v_ok       boolean;
    v_played   int;
    v_mine     int;
    v_weight   smallint;
    v_id       uuid;
    v_count    int;
    v_name     text;
    v_sname    text;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;
    if p_player_id = v_caller then
        raise exception 'You can''t flag yourself.' using errcode = 'check_violation';
    end if;

    -- Must be someone the candidates function would have offered.
    select exists (select 1 from public.doubles_sandbag_candidates(p_match_id) c
                    where c.player_id = p_player_id) into v_ok;
    if not v_ok then
        raise exception 'You can only flag a player on the other team of a confirmed match you played.'
            using errcode = 'check_violation';
    end if;

    select l.season_id into v_season
      from public.doubles_matches m
      join public.doubles_ladders l on l.id = m.ladder_id
     where m.id = p_match_id;

    -- F8: three flags per flagger per season.
    select count(*) into v_mine
      from public.doubles_sandbag_flags
     where flagger_id = v_caller and season_id = v_season;
    if v_mine >= 3 then
        raise exception 'You''ve used your three flags for this season.'
            using errcode = 'check_violation';
    end if;

    -- F8: a flag only weighs once you've played three confirmed matches.
    select count(*) into v_played
      from public.doubles_matches m
      join public.doubles_challenges c on c.id = m.challenge_id
     where m.status = 'confirmed'
       and (public.doubles_is_team_member(c.challenger_team_id, v_caller)
         or public.doubles_is_team_member(c.challenged_team_id, v_caller));
    v_weight := case when v_played >= 3 then 1 else 0 end;

    insert into public.doubles_sandbag_flags
        (match_id, season_id, flagger_id, flagged_player_id, reason, weight)
    values (p_match_id, v_season, v_caller, p_player_id,
            nullif(btrim(coalesce(p_reason, '')), ''), v_weight)
    on conflict (match_id, flagger_id, flagged_player_id) do update
        set reason = excluded.reason
    returning id into v_id;

    -- SB2: five weighted flags in a season -> review.
    select coalesce(sum(weight), 0) into v_count
      from public.doubles_sandbag_flags
     where flagged_player_id = p_player_id and season_id = v_season;

    if v_count >= 5 and not exists (
        select 1 from public.doubles_admin_alerts a
         where a.kind = 'sandbagger_review'
           and a.subject_player_id = p_player_id
           and a.season_id = v_season
           and a.acknowledged_at is null)
    then
        select display_name into v_name from public.profiles where id = p_player_id;
        select name into v_sname from public.doubles_seasons where id = v_season;
        insert into public.doubles_admin_alerts (kind, subject_player_id, season_id, detail)
        values ('sandbagger_review', p_player_id, v_season,
                coalesce(v_name, 'A player') || ' has ' || v_count ||
                ' sandbagger flags in ' || coalesce(v_sname, 'this season') ||
                ' and needs review (REQ-SB2).');
    end if;

    return v_id;
end;
$$;


ALTER FUNCTION "public"."doubles_flag_sandbagger"("p_match_id" "uuid", "p_player_id" "uuid", "p_reason" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_flag_sandbagger"("p_match_id" "uuid", "p_player_id" "uuid", "p_reason" "text") IS 'REQ-SB1: flag an opponent from a confirmed competitive match. Three per flagger per season; weight 0 until the flagger has three confirmed matches. Five weighted flags raise a doubles_admin_alerts row.';



CREATE OR REPLACE FUNCTION "public"."doubles_flex_approve"("p_response_id" "uuid") RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_caller uuid := auth.uid();
    v_resp   record;
    v_req    record;
begin
    select * into v_resp from public.doubles_flex_responses where id = p_response_id;
    if v_resp.id is null then
        raise exception 'That response no longer exists.' using errcode = 'check_violation';
    end if;

    select * into v_req from public.doubles_flex_requests where id = v_resp.request_id;
    if v_req.created_by <> v_caller then
        raise exception 'Only the person who posted this can approve responses.'
            using errcode = '42501';
    end if;
    if v_req.state <> 'open' then
        raise exception 'That match has already been filled.' using errcode = 'check_violation';
    end if;

    update public.doubles_flex_responses
       set state = 'accepted', responded_at = now() where id = p_response_id;
    update public.doubles_flex_requests
       set state = 'filled', filled_at = now(), updated_at = now()
     where id = v_req.id;

    -- Everyone else who offered is declined, so nobody is left hanging.
    update public.doubles_flex_responses
       set state = 'declined', responded_at = now()
     where request_id = v_req.id and id <> p_response_id and state = 'interested';

    return 'filled';
end;
$$;


ALTER FUNCTION "public"."doubles_flex_approve"("p_response_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_flex_cancel"("p_request_id" "uuid") RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare v_caller uuid := auth.uid();
begin
    update public.doubles_flex_requests
       set state = 'cancelled', updated_at = now()
     where id = p_request_id
       and created_by = v_caller
       and state in ('open', 'filled');
    if not found then
        raise exception 'That request isn''t yours, or it''s already closed.'
            using errcode = '42501';
    end if;
    return 'cancelled';
end;
$$;


ALTER FUNCTION "public"."doubles_flex_cancel"("p_request_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_flex_challenge_cancel"("p_challenge_id" "uuid") RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_flex_challenge_cancel"("p_challenge_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_flex_challenge_derive"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_flex_challenge_derive"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_flex_challenge_player"("p_to_player" "uuid", "p_scheduled_for" timestamp with time zone DEFAULT NULL::timestamp with time zone, "p_duration_minutes" integer DEFAULT 90, "p_location_name" "text" DEFAULT NULL::"text", "p_location_lat" double precision DEFAULT NULL::double precision, "p_location_lng" double precision DEFAULT NULL::double precision, "p_message" "text" DEFAULT NULL::"text", "p_my_partner" "uuid" DEFAULT NULL::"uuid") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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
    if not exists (select 1 from public.profiles where id = p_to_player and not coalesce(is_hidden, false)) then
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


ALTER FUNCTION "public"."doubles_flex_challenge_player"("p_to_player" "uuid", "p_scheduled_for" timestamp with time zone, "p_duration_minutes" integer, "p_location_name" "text", "p_location_lat" double precision, "p_location_lng" double precision, "p_message" "text", "p_my_partner" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_flex_challenge_respond"("p_challenge_id" "uuid", "p_accept" boolean, "p_my_partner" "uuid" DEFAULT NULL::"uuid") RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_flex_challenge_respond"("p_challenge_id" "uuid", "p_accept" boolean, "p_my_partner" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_flex_challenge_set_partner"("p_challenge_id" "uuid", "p_partner" "uuid") RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_flex_challenge_set_partner"("p_challenge_id" "uuid", "p_partner" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_flex_challenges_mine"() RETURNS TABLE("id" "uuid", "from_player" "uuid", "from_name" "text", "to_player" "uuid", "to_name" "text", "from_partner" "uuid", "from_partner_name" "text", "to_partner" "uuid", "to_partner_name" "text", "scheduled_for" timestamp with time zone, "location_name" "text", "message" "text", "state" "text", "is_mixed" boolean, "i_am_challenger" boolean, "created_at" timestamp with time zone)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_flex_challenges_mine"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_flex_create_request"("p_scheduled_for" timestamp with time zone, "p_partner_id" "uuid" DEFAULT NULL::"uuid", "p_duration_minutes" integer DEFAULT 90, "p_location_name" "text" DEFAULT NULL::"text", "p_location_lat" double precision DEFAULT NULL::double precision, "p_location_lng" double precision DEFAULT NULL::double precision, "p_any_level" boolean DEFAULT false, "p_levels" numeric[] DEFAULT '{}'::numeric[], "p_gender" "text" DEFAULT 'Mixed'::"text", "p_approval_mode" "text" DEFAULT 'first_to_fill'::"text") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_caller uuid := auth.uid();
    v_open   int;
    v_city   text;
    v_id     uuid;
    MAX_OPEN constant int := 3;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;
    if p_scheduled_for <= now() then
        raise exception 'Pick a time in the future.' using errcode = 'check_violation';
    end if;

    -- Naming no levels means "anyone" (REQ-NF2), so normalise rather than
    -- rejecting. Without this the simplest possible call — just a date —
    -- violates the levels_shape constraint, which is a trap for every caller.
    if not coalesce(p_any_level, false)
       and cardinality(coalesce(p_levels, '{}')) = 0 then
        p_any_level := true;
    end if;

    -- PRD F6 mitigation. Without a cap, a few power users turn Flex into spam
    -- and everyone mutes notifications, which kills the feature's core loop.
    select count(*) into v_open
      from public.doubles_flex_requests
     where created_by = v_caller and state = 'open';
    if v_open >= MAX_OPEN then
        raise exception
            'You already have % open match requests. Cancel one before posting another.',
            MAX_OPEN
            using errcode = 'check_violation';
    end if;

    select city into v_city from public.profiles where id = v_caller;

    insert into public.doubles_flex_requests
        (created_by, partner_id, bracket, scheduled_for, duration_minutes,
         location_name, location_lat, location_lng, city,
         filter_any_level, filter_levels, filter_gender, approval_mode)
    values
        (v_caller, p_partner_id, 'adult',   -- overwritten by the trigger
         p_scheduled_for, p_duration_minutes,
         p_location_name, p_location_lat, p_location_lng, v_city,
         p_any_level, coalesce(p_levels, '{}')::numeric(2,1)[],
         p_gender, p_approval_mode)
    returning id into v_id;

    return v_id;
end;
$$;


ALTER FUNCTION "public"."doubles_flex_create_request"("p_scheduled_for" timestamp with time zone, "p_partner_id" "uuid", "p_duration_minutes" integer, "p_location_name" "text", "p_location_lat" double precision, "p_location_lng" double precision, "p_any_level" boolean, "p_levels" numeric[], "p_gender" "text", "p_approval_mode" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_flex_create_request"("p_scheduled_for" timestamp with time zone, "p_partner_id" "uuid", "p_duration_minutes" integer, "p_location_name" "text", "p_location_lat" double precision, "p_location_lng" double precision, "p_any_level" boolean, "p_levels" numeric[], "p_gender" "text", "p_approval_mode" "text") IS 'REQ-OM1/NF1-NF4: post an open Flex request. Bracket and the mixed-doubles label are derived server-side; capped at 3 open requests per player (PRD F6).';



CREATE OR REPLACE FUNCTION "public"."doubles_flex_feed"("p_limit" integer DEFAULT 50) RETURNS TABLE("id" "uuid", "created_by" "uuid", "creator_name" "text", "partner_id" "uuid", "partner_name" "text", "scheduled_for" timestamp with time zone, "duration_minutes" integer, "location_name" "text", "city" "text", "is_mixed" boolean, "filter_any_level" boolean, "filter_levels" numeric[], "filter_gender" "text", "approval_mode" "text", "response_count" integer, "i_responded" boolean)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    with me as (
        select p.id, p.ntrp, p.gender, p.city
        from public.profiles p where p.id = auth.uid()
    )
    select
        r.id, r.created_by,
        cp.display_name,
        r.partner_id,
        pp.display_name,
        r.scheduled_for, r.duration_minutes,
        r.location_name, r.city,
        r.is_mixed,
        r.filter_any_level, r.filter_levels, r.filter_gender, r.approval_mode,
        (select count(*)::int from public.doubles_flex_responses x
          where x.request_id = r.id and x.state in ('interested','accepted')),
        exists (select 1 from public.doubles_flex_responses x
                 where x.request_id = r.id and x.responder_id = (select id from me))
    from public.doubles_flex_requests r
    join public.profiles cp on cp.id = r.created_by
    left join public.profiles pp on pp.id = r.partner_id
    cross join me
    where
        r.state = 'open'
        and r.scheduled_for > now()
        -- Neither side of the posting pair is looking for this match: the
        -- creator obviously isn't, and the named partner is already ON it.
        -- Missing the partner check surfaced their own request back to them
        -- as an opportunity to respond to.
        and r.created_by <> me.id
        and (r.partner_id is null or r.partner_id <> me.id)

        -- 🚨 Bracket wall, applied before anything else.
        and r.bracket = public.doubles_bracket_of(me.id)

        -- REQ-NF1 / NF2: the requester's skill filter, matched against the
        -- viewer. An unrated viewer only sees "Any Level" requests, which is
        -- the correct reading of REQ-FP4 (Flex is open to unrated players) —
        -- they simply can't match a specific band.
        and (
            r.filter_any_level
            or (me.ntrp is not null and me.ntrp = any (r.filter_levels))
        )

        -- REQ-NF3: gender filter.
        and (
            r.filter_gender = 'Mixed'
            or me.gender = r.filter_gender
        )

        -- Blocks, both directions.
        and not exists (
            select 1 from public.blocks b
             where (b.blocker_id = me.id and b.blocked_id = r.created_by)
                or (b.blocker_id = r.created_by and b.blocked_id = me.id)
        )
    order by r.scheduled_for asc
    limit greatest(1, least(coalesce(p_limit, 50), 100));
$$;


ALTER FUNCTION "public"."doubles_flex_feed"("p_limit" integer) OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_flex_feed"("p_limit" integer) IS 'REQ-OM2: requests this player is eligible for. Bracket wall first, then the requester''s skill/gender filters, then blocks. No ladder membership required (REQ-FP4).';



CREATE OR REPLACE FUNCTION "public"."doubles_flex_my_matches"() RETURNS TABLE("id" "uuid", "created_by" "uuid", "state" "text", "my_role" "text", "scheduled_for" timestamp with time zone, "duration_minutes" integer, "location_name" "text", "city" "text", "is_mixed" boolean, "host_names" "text", "joined_names" "text", "response_count" integer)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    with me as (select auth.uid() as id),
    involved as (
        select r.*,
               case
                   when r.created_by = (select id from me)              then 'host'
                   when r.partner_id = (select id from me)              then 'partner'
                   when exists (select 1 from public.doubles_flex_responses x
                                 where x.request_id = r.id
                                   and x.responder_id = (select id from me)
                                   and x.state = 'accepted')            then 'joined'
                   else 'pending'
               end as role
        from public.doubles_flex_requests r
        where r.state in ('open','filled')
          and (
              r.created_by = (select id from me)
              or r.partner_id = (select id from me)
              or exists (select 1 from public.doubles_flex_responses x
                          where x.request_id = r.id
                            and x.responder_id = (select id from me)
                            and x.state in ('interested','accepted'))
          )
    )
    select
        i.id, i.created_by, i.state, i.role,
        i.scheduled_for, i.duration_minutes, i.location_name, i.city, i.is_mixed,
        -- Who posted it (and their partner, if they had one).
        (select string_agg(p.display_name, ' & ' order by p.display_name)
           from public.profiles p
          where p.id = i.created_by
             or (i.partner_id is not null and p.id = i.partner_id)),
        -- Who filled the other side.
        (select string_agg(p2.display_name, ' & ' order by p2.display_name)
           from public.doubles_flex_responses x
           join public.profiles p2 on p2.id = x.responder_id
          where x.request_id = i.id and x.state = 'accepted'),
        (select count(*)::int from public.doubles_flex_responses x
          where x.request_id = i.id and x.state in ('interested','accepted'))
    from involved i
    order by i.scheduled_for asc;
$$;


ALTER FUNCTION "public"."doubles_flex_my_matches"() OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_flex_my_matches"() IS 'Every Flex request the caller is involved in — as host, named partner, or accepted responder. Fixes matches vanishing after you joined them: the feed shows only open requests and the old read matched only ones you created.';



CREATE OR REPLACE FUNCTION "public"."doubles_flex_prefs_sanitize"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
    if new.tz is null or new.tz = ''
       or not exists (select 1 from pg_catalog.pg_timezone_names where name = new.tz) then
        new.tz := 'America/New_York';
    end if;
    if new.radius_miles is not null then
        new.radius_miles := case
            when new.radius_miles <= 17 then 10
            when new.radius_miles <= 37 then 25
            else 50
        end;
    end if;
    return new;
end;
$$;


ALTER FUNCTION "public"."doubles_flex_prefs_sanitize"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_flex_respond"("p_request_id" "uuid", "p_partner_id" "uuid" DEFAULT NULL::"uuid") RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_caller uuid := auth.uid();
    v_req    record;
    v_state  text;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;

    select * into v_req from public.doubles_flex_requests where id = p_request_id;
    if v_req.id is null then
        raise exception 'That match request no longer exists.' using errcode = 'check_violation';
    end if;
    if v_req.state <> 'open' then
        raise exception 'That match has already been filled.' using errcode = 'check_violation';
    end if;
    if v_req.created_by = v_caller then
        raise exception 'That''s your own request.' using errcode = 'check_violation';
    end if;

    -- 🚨 Wall again — a request id learned some other way still can't be
    -- answered across brackets.
    if v_req.bracket is distinct from public.doubles_bracket_of(v_caller) then
        raise exception 'That match isn''t open to you.' using errcode = '42501';
    end if;

    if p_partner_id is not null
       and public.doubles_bracket_of(p_partner_id) is distinct from v_req.bracket then
        raise exception 'Adults and juniors cannot play together.'
            using errcode = 'check_violation';
    end if;

    -- REQ-OM3: first-to-fill accepts immediately; manual waits for approval.
    v_state := case when v_req.approval_mode = 'first_to_fill'
                    then 'accepted' else 'interested' end;

    insert into public.doubles_flex_responses
        (request_id, responder_id, partner_id, state, responded_at)
    values (p_request_id, v_caller, p_partner_id, v_state,
            case when v_state = 'accepted' then now() else null end)
    on conflict (request_id, responder_id)
    do update set state = excluded.state,
                  partner_id = excluded.partner_id,
                  responded_at = excluded.responded_at;

    if v_state = 'accepted' then
        update public.doubles_flex_requests
           set state = 'filled', filled_at = now(), updated_at = now()
         where id = p_request_id and state = 'open';
        return 'filled';
    end if;

    return 'interested';
end;
$$;


ALTER FUNCTION "public"."doubles_flex_respond"("p_request_id" "uuid", "p_partner_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_flex_respond"("p_request_id" "uuid", "p_partner_id" "uuid") IS 'REQ-OM3: offer to fill a Flex request. first_to_fill accepts and closes it immediately; manual leaves it pending the requester''s approval.';



CREATE OR REPLACE FUNCTION "public"."doubles_flex_set_derived"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    g_creator text;
    g_partner text;
begin
    -- Bracket always follows the CREATOR, and is set here rather than trusted
    -- from the client.
    new.bracket := public.doubles_bracket_of(new.created_by);
    if new.bracket is null then
        raise exception 'Could not determine your age group — please complete your profile.'
            using errcode = 'check_violation';
    end if;

    if new.partner_id is null then
        new.is_mixed := false;
        return new;
    end if;

    -- 🚨 A Flex pair may not cross the wall either.
    if public.doubles_bracket_of(new.partner_id) is distinct from new.bracket then
        raise exception 'Adults and juniors cannot play together.'
            using errcode = 'check_violation';
    end if;

    select gender into g_creator from public.profiles where id = new.created_by;
    select gender into g_partner from public.profiles where id = new.partner_id;

    new.is_mixed := (
        g_creator is not null and g_partner is not null
        and g_creator <> g_partner
    );

    return new;
end;
$$;


ALTER FUNCTION "public"."doubles_flex_set_derived"() OWNER TO "postgres";

SET default_tablespace = '';

SET default_table_access_method = "heap";


CREATE TABLE IF NOT EXISTS "public"."doubles_flex_requests" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "created_by" "uuid" NOT NULL,
    "partner_id" "uuid",
    "bracket" "text" NOT NULL,
    "scheduled_for" timestamp with time zone NOT NULL,
    "duration_minutes" integer,
    "location_name" "text",
    "location_lat" double precision,
    "location_lng" double precision,
    "city" "text",
    "filter_any_level" boolean DEFAULT false NOT NULL,
    "filter_levels" numeric(2,1)[] DEFAULT '{}'::numeric[] NOT NULL,
    "filter_gender" "text" DEFAULT 'Mixed'::"text" NOT NULL,
    "is_mixed" boolean DEFAULT false NOT NULL,
    "approval_mode" "text" DEFAULT 'first_to_fill'::"text" NOT NULL,
    "state" "text" DEFAULT 'open'::"text" NOT NULL,
    "filled_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "doubles_flex_requests_approval_mode_check" CHECK (("approval_mode" = ANY (ARRAY['first_to_fill'::"text", 'manual'::"text"]))),
    CONSTRAINT "doubles_flex_requests_bracket_check" CHECK (("bracket" = ANY (ARRAY['adult'::"text", 'junior'::"text"]))),
    CONSTRAINT "doubles_flex_requests_duration_minutes_check" CHECK ((("duration_minutes" IS NULL) OR (("duration_minutes" >= 15) AND ("duration_minutes" <= 480)))),
    CONSTRAINT "doubles_flex_requests_filter_gender_check" CHECK (("filter_gender" = ANY (ARRAY['Mens'::"text", 'Womens'::"text", 'Mixed'::"text"]))),
    CONSTRAINT "doubles_flex_requests_levels_shape" CHECK (("filter_any_level" OR ("cardinality"("filter_levels") > 0))),
    CONSTRAINT "doubles_flex_requests_partner_not_self" CHECK ((("partner_id" IS NULL) OR ("partner_id" <> "created_by"))),
    CONSTRAINT "doubles_flex_requests_state_check" CHECK (("state" = ANY (ARRAY['open'::"text", 'filled'::"text", 'cancelled'::"text", 'expired'::"text"])))
);


ALTER TABLE "public"."doubles_flex_requests" OWNER TO "postgres";


COMMENT ON TABLE "public"."doubles_flex_requests" IS 'REQ-OM1: an open invitation to play social doubles. No scores, no standings (REQ-FP1). `bracket` is snapshotted so the 18+/U18 wall cannot be crossed by a later profile edit.';



CREATE OR REPLACE FUNCTION "public"."doubles_flex_wants"("p_player" "uuid", "p_request" "public"."doubles_flex_requests") RETURNS boolean
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_flex_wants"("p_player" "uuid", "p_request" "public"."doubles_flex_requests") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_friend_candidates"("p_ladder_id" "uuid") RETURNS TABLE("player_id" "uuid", "display_name" "text", "ntrp" numeric, "city" "text", "already_on_team" boolean)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    with me as (select id, gender from public.profiles where id = auth.uid()),
    ladder as (select gender, bracket from public.doubles_ladders where id = p_ladder_id)
    select p.id, p.display_name, p.ntrp, p.city,
           exists (
               select 1 from public.doubles_team_members tm
                where tm.ladder_id = p_ladder_id
                  and tm.player_id = p.id
                  and tm.status in ('invited', 'accepted')
           ) as already_on_team
    from public.profiles p
    cross join me cross join ladder
    where p.id <> me.id
      and coalesce(p.is_managing_parent, false) = false
      and p.gender = ladder.gender
      and public.doubles_bracket_of(p.id) = ladder.bracket
      and exists (
          select 1 from public.friendships f
           where f.status = 'accepted'
             and ((f.user_id = me.id and f.friend_id = p.id)
               or (f.user_id = p.id and f.friend_id = me.id))
      )
    order by already_on_team, p.display_name;
$$;


ALTER FUNCTION "public"."doubles_friend_candidates"("p_ladder_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_friend_candidates"("p_ladder_id" "uuid") IS 'Every friend on the caller''s ladder, with REQ-T4 availability flagged rather than filtered -- searching for a friend who is taken should say so, not return nothing. The rating band is deliberately NOT applied here either; doubles_partner_eligible explains that on selection.';



CREATE OR REPLACE FUNCTION "public"."doubles_has_season_reminder"() RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select exists (select 1 from public.doubles_season_reminders where player_id = auth.uid());
$$;


ALTER FUNCTION "public"."doubles_has_season_reminder"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_is_team_member"("p_team_id" "uuid", "p_user" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
    select exists (
        select 1 from public.doubles_team_members
         where team_id = p_team_id
           and player_id = p_user
           and status = 'accepted'
    );
$$;


ALTER FUNCTION "public"."doubles_is_team_member"("p_team_id" "uuid", "p_user" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_is_team_member"("p_team_id" "uuid", "p_user" "uuid") IS 'True if the user is an ACCEPTED member of the team. REQ-T1: any member may act for the team.';



CREATE OR REPLACE FUNCTION "public"."doubles_mark_notifications_read"("p_ids" "uuid"[]) RETURNS integer
    LANGUAGE "sql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    with upd as (
        update public.doubles_notifications
           set read_at = now()
         where recipient_id = auth.uid()
           and id = any (p_ids)
           and read_at is null
        returning 1
    ) select count(*)::int from upd;
$$;


ALTER FUNCTION "public"."doubles_mark_notifications_read"("p_ids" "uuid"[]) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_notify"("p_recipient" "uuid", "p_kind" "text", "p_title" "text", "p_body" "text", "p_payload" "jsonb" DEFAULT '{}'::"jsonb", "p_broadcast" boolean DEFAULT false) RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_id          uuid;
    v_today_count int;
    DAILY_CEILING constant int := 8;
begin
    if p_recipient is null then
        return null;
    end if;

    -- PRD F6: the ceiling protects against broadcast spam only. A direct
    -- notification is never dropped — being invited to a team is not spam,
    -- and silently swallowing it would break the feature rather than fix it.
    if p_broadcast then
        select count(*) into v_today_count
          from public.doubles_notifications
         where recipient_id = p_recipient
           and is_broadcast
           and created_at > now() - interval '24 hours';

        if v_today_count >= DAILY_CEILING then
            return null;
        end if;
    end if;

    insert into public.doubles_notifications
        (recipient_id, kind, title, body, payload, is_broadcast)
    values (p_recipient, p_kind, p_title, p_body, coalesce(p_payload, '{}'::jsonb), p_broadcast)
    returning id into v_id;

    return v_id;
end;
$$;


ALTER FUNCTION "public"."doubles_notify"("p_recipient" "uuid", "p_kind" "text", "p_title" "text", "p_body" "text", "p_payload" "jsonb", "p_broadcast" boolean) OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_notify"("p_recipient" "uuid", "p_kind" "text", "p_title" "text", "p_body" "text", "p_payload" "jsonb", "p_broadcast" boolean) IS 'Enqueue one notification. Broadcasts are subject to a per-recipient 24h ceiling (PRD F6); direct notifications always go.';



CREATE OR REPLACE FUNCTION "public"."doubles_notify_on_challenge"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare v_them text;
begin
    if tg_op = 'INSERT' then
        select string_agg(p.display_name, ' & ') into v_them
          from public.doubles_team_members tm
          join public.profiles p on p.id = tm.player_id
         where tm.team_id = new.challenger_team_id and tm.status='accepted';

        perform public.doubles_notify_team(
            new.challenged_team_id, 'challenge_received',
            'New doubles challenge',
            coalesce(v_them,'A team') || ' challenged your team.',
            jsonb_build_object('type','challenge','challengeId',new.id));
        return new;
    end if;

    -- Answered → tell the challenger.
    if old.state = 'sent' and new.state in ('accepted','declined') then
        select string_agg(p.display_name, ' & ') into v_them
          from public.doubles_team_members tm
          join public.profiles p on p.id = tm.player_id
         where tm.team_id = new.challenged_team_id and tm.status='accepted';

        perform public.doubles_notify_team(
            new.challenger_team_id,
            case when new.state='accepted' then 'challenge_accepted' else 'challenge_declined' end,
            case when new.state='accepted' then 'Challenge accepted' else 'Challenge declined' end,
            coalesce(v_them,'They') ||
              case when new.state='accepted' then ' accepted. Go play.' else ' declined.' end,
            jsonb_build_object('type','challenge','challengeId',new.id));
    end if;

    return new;
end;
$$;


ALTER FUNCTION "public"."doubles_notify_on_challenge"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_notify_on_flex_challenge"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_notify_on_flex_challenge"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_notify_on_flex_request"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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
        -- In the recipient's time zone (their Flex settings, else Eastern);
        -- the database runs on UTC, which put evening matches at "12:12am".
        v_when := to_char(new.scheduled_for at time zone coalesce(
                      (select nullif(tz, '') from public.doubles_flex_prefs where player_id = r.id),
                      'America/New_York'),
                  'Dy DD Mon at FMHH12:MIam');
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
$$;


ALTER FUNCTION "public"."doubles_notify_on_flex_request"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_notify_on_flex_response"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_req  record;
    v_who  text;
begin
    select * into v_req from public.doubles_flex_requests where id = new.request_id;
    if v_req.id is null then return new; end if;

    select display_name into v_who from public.profiles where id = new.responder_id;

    if new.state = 'accepted' then
        perform public.doubles_notify(
            v_req.created_by, 'flex_filled', 'Your match is set',
            coalesce(v_who,'Someone') || ' is in. You''re on for ' ||
              to_char(v_req.scheduled_for, 'Dy DD Mon') || '.',
            jsonb_build_object('type','flex','requestId',v_req.id));
        perform public.doubles_notify(
            new.responder_id, 'flex_filled', 'You''re in',
            'You joined a match on ' || to_char(v_req.scheduled_for,'Dy DD Mon') || '.',
            jsonb_build_object('type','flex','requestId',v_req.id));
    elsif new.state = 'interested' then
        perform public.doubles_notify(
            v_req.created_by, 'flex_response', 'Someone wants to join',
            coalesce(v_who,'A player') || ' asked to join your match.',
            jsonb_build_object('type','flex','requestId',v_req.id));
    end if;

    return new;
end;
$$;


ALTER FUNCTION "public"."doubles_notify_on_flex_response"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_notify_on_invite"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_inviter text;
    v_ladder  text;
begin
    if new.status <> 'invited' then
        return new;
    end if;

    select p.display_name into v_inviter
      from public.doubles_teams t
      join public.profiles p on p.id = t.created_by
     where t.id = new.team_id;

    -- Don't notify someone about their own team creation.
    if exists (select 1 from public.doubles_teams t
                where t.id = new.team_id and t.created_by = new.player_id) then
        return new;
    end if;

    select l.gender || ' · ' || l.region into v_ladder
      from public.doubles_ladders l where l.id = new.ladder_id;

    perform public.doubles_notify(
        new.player_id,
        'partner_invite',
        'Doubles partner request',
        coalesce(v_inviter, 'Someone') || ' wants to team up with you for ' ||
            coalesce(v_ladder, 'doubles') || '.',
        jsonb_build_object('type','partner_invite','teamId',new.team_id)
    );
    return new;
end;
$$;


ALTER FUNCTION "public"."doubles_notify_on_invite"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_notify_on_invite_response"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_owner uuid;
    v_who   text;
begin
    if old.status <> 'invited' or new.status not in ('accepted','declined') then
        return new;
    end if;

    select t.created_by into v_owner
      from public.doubles_teams t where t.id = new.team_id;
    if v_owner is null or v_owner = new.player_id then
        return new;
    end if;

    select display_name into v_who from public.profiles where id = new.player_id;

    perform public.doubles_notify(
        v_owner,
        case when new.status = 'accepted' then 'partner_accepted' else 'partner_declined' end,
        case when new.status = 'accepted' then 'Partner confirmed' else 'Partner declined' end,
        coalesce(v_who,'Your partner') ||
          case when new.status = 'accepted'
               then ' accepted. Your team is set.'
               else ' can''t play this season.' end,
        jsonb_build_object('type','partner_response','teamId',new.team_id)
    );
    return new;
end;
$$;


ALTER FUNCTION "public"."doubles_notify_on_invite_response"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_notify_on_match"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_c            record;
    v_reporter_team uuid;
    v_other_team    uuid;
begin
    select * into v_c from public.doubles_challenges where id = new.challenge_id;
    if v_c.id is null then return new; end if;

    if tg_op = 'INSERT' then
        v_reporter_team := case
            when public.doubles_is_team_member(v_c.challenger_team_id, new.reported_by)
                then v_c.challenger_team_id else v_c.challenged_team_id end;
        v_other_team := case when v_reporter_team = v_c.challenger_team_id
                             then v_c.challenged_team_id else v_c.challenger_team_id end;

        perform public.doubles_notify_team(
            v_other_team, 'score_reported',
            'Score needs your confirmation',
            'The other team reported a result. Confirm it so it counts.',
            jsonb_build_object('type','match','matchId',new.id,'challengeId',v_c.id));
        return new;
    end if;

    if old.status = 'pending_confirm' and new.status in ('confirmed','disputed') then
        perform public.doubles_notify_team(
            case when public.doubles_is_team_member(v_c.challenger_team_id, new.reported_by)
                 then v_c.challenger_team_id else v_c.challenged_team_id end,
            case when new.status='confirmed' then 'score_confirmed' else 'score_disputed' end,
            case when new.status='confirmed' then 'Result confirmed' else 'Result disputed' end,
            case when new.status='confirmed'
                 then 'The match is final and standings are updated.'
                 else 'The other team disputed the score.' end,
            jsonb_build_object('type','match','matchId',new.id));
    end if;

    return new;
end;
$$;


ALTER FUNCTION "public"."doubles_notify_on_match"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_notify_team"("p_team" "uuid", "p_kind" "text", "p_title" "text", "p_body" "text", "p_payload" "jsonb" DEFAULT '{}'::"jsonb", "p_exclude" "uuid" DEFAULT NULL::"uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare r record;
begin
    for r in
        select player_id from public.doubles_team_members
         where team_id = p_team and status = 'accepted'
           and (p_exclude is null or player_id <> p_exclude)
    loop
        perform public.doubles_notify(r.player_id, p_kind, p_title, p_body, p_payload);
    end loop;
end;
$$;


ALTER FUNCTION "public"."doubles_notify_team"("p_team" "uuid", "p_kind" "text", "p_title" "text", "p_body" "text", "p_payload" "jsonb", "p_exclude" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_nudge_inactive_teams"() RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    r record;
    n int := 0;
begin
    for r in
        select t.id, t.name
          from doubles_teams t
          join doubles_ladders l on l.id = t.ladder_id
          join doubles_seasons s on s.id = l.season_id
         where t.state = 'confirmed'
           and s.state in ('late_registration', 'active')
           and doubles_team_inactive(t.id)
           and not exists (
               select 1 from doubles_notifications nf
                where nf.kind = 'team_inactive'
                  and nf.payload ->> 'teamId' = t.id::text
                  and nf.created_at > now() - interval '7 days')
    loop
        begin
            perform doubles_notify_team(
                r.id, 'team_inactive',
                'Your team is inactive',
                coalesce(r.name, 'Your team') || ' passed on a challenge and hasn''t played in a week, so it''s listed below the active teams. Accept or play a match to get your spot back.',
                jsonb_build_object('type', 'team', 'teamId', r.id), null);
            n := n + 1;
        exception when others then
            raise warning 'doubles_nudge_inactive_teams: team % failed: %', r.id, sqlerrm;
        end;
    end loop;
    return n;
end;
$$;


ALTER FUNCTION "public"."doubles_nudge_inactive_teams"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_partner_eligible"("player_a" "uuid", "player_b" "uuid", "p_ladder_id" "uuid" DEFAULT NULL::"uuid") RETURNS TABLE("eligible" boolean, "reason" "text")
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    a record;
    b record;
    v_taken text;
begin
    if player_a = player_b then
        return query select false, 'You cannot partner with yourself.'::text;
        return;
    end if;

    -- Audit 2026-11-18: callable directly by any signed-in user with any ids,
    -- so it must not reveal anything about players the caller cannot see
    -- (minor/adult status, hidden accounts, NTRP, names, existence).
    if auth.uid() is not null and not (
           (player_a = auth.uid() or coalesce(public.same_bracket_as_me(player_a), false))
       and (player_b = auth.uid() or coalesce(public.same_bracket_as_me(player_b), false))) then
        return query select false, 'That player is not available.'::text;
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
$$;


ALTER FUNCTION "public"."doubles_partner_eligible"("player_a" "uuid", "player_b" "uuid", "p_ladder_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_partner_eligible"("player_a" "uuid", "player_b" "uuid", "p_ladder_id" "uuid") IS 'Single source of truth for partner legality (REQ-K2/K3/T5). Given a ladder it also enforces REQ-T4 availability and names whoever is taken. Adult NTRP +/-0.5 implemented; junior branch fails closed.';



CREATE OR REPLACE FUNCTION "public"."doubles_pending_ratings"() RETURNS TABLE("kind" "text", "match_id" "uuid", "flex_request_id" "uuid", "played_at" timestamp with time zone, "title" "text")
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    with me as (select auth.uid() as id)
    select 'competitive'::text,
           m.id,
           null::uuid,
           coalesce(m.confirmed_at, m.played_at),
           (select string_agg(p.display_name, ' & ' order by p.display_name)
              from public.doubles_team_members tm2
              join public.profiles p on p.id = tm2.player_id
             where tm2.status = 'accepted'
               and tm2.team_id = case
                     when public.doubles_is_team_member(c.challenger_team_id, (select id from me))
                     then c.challenged_team_id else c.challenger_team_id end)
      from public.doubles_matches m
      join public.doubles_challenges c on c.id = m.challenge_id
     where m.status = 'confirmed'
       and public.doubles_can_rate_match(m.id, (select id from me))
       and not exists (
           select 1 from public.doubles_match_ratings r
            where r.match_id = m.id
              and r.rater_id = (select id from me)
              and r.about_player_id is null
       )

    union all

    select 'flex'::text,
           null::uuid,
           r.id,
           r.scheduled_for,
           coalesce(nullif(r.location_name, ''), r.city, 'Flex match')
      from public.doubles_flex_requests r
     where public.doubles_can_rate_flex(r.id, (select id from me))
       and not exists (
           select 1 from public.doubles_match_ratings mr
            where mr.flex_request_id = r.id
              and mr.rater_id = (select id from me)
              and mr.about_player_id is null
       )

    order by 4 desc;
$$;


ALTER FUNCTION "public"."doubles_pending_ratings"() OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_pending_ratings"() IS 'REQ-F1: occasions the caller played and hasn''t rated, newest first. Competitive matches and filled Flex requests in one list.';



CREATE OR REPLACE FUNCTION "public"."doubles_push_dispatch"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_secret text;
    v_url    text := 'https://nkkgpoohmndngvivttdc.supabase.co/functions/v1/send-push';
begin
    select decrypted_secret into v_secret
      from vault.decrypted_secrets
     where name = 'push_shared_secret'
     limit 1;

    if v_secret is null then
        raise warning 'doubles_push_dispatch: no push_shared_secret in vault; notification % stays in-app only', new.id;
        return new;
    end if;

    perform net.http_post(
        url     := v_url,
        headers := jsonb_build_object(
                       'Content-Type',  'application/json',
                       'x-push-secret', v_secret),
        body    := jsonb_build_object(
                       'recipientUserId', new.recipient_id,
                       'title',           new.title,
                       'body',            new.body,
                       'data',            coalesce(new.payload, '{}'::jsonb)
                                          || jsonb_build_object('type', 'doubles',
                                                                'kind', new.kind,
                                                                'notificationId', new.id)),
        timeout_milliseconds := 8000
    );
    return new;
exception when others then
    -- Never let a push problem block the in-app notification.
    raise warning 'doubles_push_dispatch failed for %: %', new.id, sqlerrm;
    return new;
end;
$$;


ALTER FUNCTION "public"."doubles_push_dispatch"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_rate_match"("p_stars" smallint, "p_match_id" "uuid" DEFAULT NULL::"uuid", "p_flex_request_id" "uuid" DEFAULT NULL::"uuid", "p_tags" "text"[] DEFAULT '{}'::"text"[], "p_comment" "text" DEFAULT NULL::"text") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_caller uuid := auth.uid();
    v_id     uuid;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;

    if (p_match_id is not null)::int + (p_flex_request_id is not null)::int <> 1 then
        raise exception 'Rate exactly one match.' using errcode = 'check_violation';
    end if;

    if p_stars is null or p_stars < 1 or p_stars > 5 then
        raise exception 'Pick a rating from 1 to 5.' using errcode = 'check_violation';
    end if;

    if p_match_id is not null then
        if not public.doubles_can_rate_match(p_match_id, v_caller) then
            raise exception 'You can only rate a match you played once it''s been confirmed.'
                using errcode = '42501';
        end if;

        select id into v_id from public.doubles_match_ratings
         where match_id = p_match_id and rater_id = v_caller and about_player_id is null;
    else
        if not public.doubles_can_rate_flex(p_flex_request_id, v_caller) then
            raise exception 'You can only rate a Flex match you were part of, after it starts.'
                using errcode = '42501';
        end if;

        select id into v_id from public.doubles_match_ratings
         where flex_request_id = p_flex_request_id and rater_id = v_caller
           and about_player_id is null;
    end if;

    if v_id is not null then
        update public.doubles_match_ratings
           set stars = p_stars,
               tags = coalesce(p_tags, '{}'),
               comment = nullif(btrim(coalesce(p_comment, '')), ''),
               updated_at = now()
         where id = v_id;
        return v_id;
    end if;

    insert into public.doubles_match_ratings
        (rater_id, match_id, flex_request_id, stars, tags, comment)
    values (v_caller, p_match_id, p_flex_request_id, p_stars,
            coalesce(p_tags, '{}'),
            nullif(btrim(coalesce(p_comment, '')), ''))
    returning id into v_id;

    return v_id;
end;
$$;


ALTER FUNCTION "public"."doubles_rate_match"("p_stars" smallint, "p_match_id" "uuid", "p_flex_request_id" "uuid", "p_tags" "text"[], "p_comment" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_rate_match"("p_stars" smallint, "p_match_id" "uuid", "p_flex_request_id" "uuid", "p_tags" "text"[], "p_comment" "text") IS 'REQ-F1: rate the match experience. Competitive matches once confirmed, Flex requests once filled and started. Upserts, so re-rating replaces. about_player_id (REQ-F2) is never written by this function.';



CREATE OR REPLACE FUNCTION "public"."doubles_recommended_partners"("p_ladder_id" "uuid", "p_limit" integer DEFAULT 20) RETURNS TABLE("player_id" "uuid", "display_name" "text", "ntrp" numeric, "city" "text", "avatar_url" "text", "rating_gap" numeric)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    with me as (
        select p.id, p.ntrp, p.gender, p.city
        from public.profiles p
        where p.id = auth.uid()
    ),
    ladder as (
        select l.id, l.gender, l.bracket
        from public.doubles_ladders l
        where l.id = p_ladder_id
    )
    select
        p.id,
        p.display_name,
        p.ntrp,
        p.city,
        p.avatar_url,
        abs(p.ntrp - (select ntrp from me)) as rating_gap
    from public.profiles p
    cross join me
    cross join ladder
    where
        me.ntrp is not null
        and me.gender is not null
        and me.gender = ladder.gender
        and ladder.bracket = public.doubles_bracket_of(me.id)

        and p.id <> me.id
        and coalesce(p.is_managing_parent, false) = false

        -- REQ-E3 + REQ-K2
        and p.ntrp is not null
        and abs(p.ntrp - me.ntrp) <= 0.5

        -- REQ-T5 / 🚨 bracket wall
        and p.gender = ladder.gender
        and public.doubles_bracket_of(p.id) = ladder.bracket

        -- FRIENDS ONLY. Registration shouldn't hand a new player a list of
        -- strangers' names. Friendship is stored directionally but is mutual
        -- once accepted, hence matching on either column.
        and exists (
            select 1 from public.friendships f
             where f.status = 'accepted'
               and ((f.user_id = me.id and f.friend_id = p.id)
                 or (f.user_id = p.id and f.friend_id = me.id))
        )

        -- REQ-T4: already spoken for on this ladder
        and not exists (
            select 1 from public.doubles_team_members tm
             where tm.ladder_id = p_ladder_id
               and tm.player_id = p.id
               and tm.status in ('invited', 'accepted')
        )

        -- Blocks, both directions. Redundant with friends-only in practice
        -- (you wouldn't be friends), but kept so the rule survives if the
        -- friends restriction is ever relaxed.
        and not exists (
            select 1 from public.blocks b
             where (b.blocker_id = me.id and b.blocked_id = p.id)
                or (b.blocker_id = p.id and b.blocked_id = me.id)
        )
    order by
        abs(p.ntrp - me.ntrp) asc,
        (p.city is not distinct from me.city) desc,
        p.display_name asc
    limit greatest(1, least(coalesce(p_limit, 20), 50));
$$;


ALTER FUNCTION "public"."doubles_recommended_partners"("p_ladder_id" "uuid", "p_limit" integer) OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_recommended_partners"("p_ladder_id" "uuid", "p_limit" integer) IS 'Eligible partner suggestions, limited to ACCEPTED FRIENDS. Registration is not a directory — it should not surface strangers'' names. Also applies bracket, gender, +/-0.5, availability and two-way blocks.';



CREATE OR REPLACE FUNCTION "public"."doubles_register_team"("p_ladder_id" "uuid", "p_partner_ids" "uuid"[], "p_team_name" "text" DEFAULT NULL::"text") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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

    select id, ntrp, ntrp_source, gender into v_caller_p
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
    if v_ladder.bracket = 'adult' and (v_caller_p.ntrp is null or v_caller_p.ntrp_source = 'pending') then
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


ALTER FUNCTION "public"."doubles_register_team"("p_ladder_id" "uuid", "p_partner_ids" "uuid"[], "p_team_name" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_register_team"("p_ladder_id" "uuid", "p_partner_ids" "uuid"[], "p_team_name" "text") IS 'REQ-E5..E11: create a pending team, caller accepted, partners invited. Validates window (state AND close date), gender, rating, skill band and one-team-per-ladder.';



CREATE OR REPLACE FUNCTION "public"."doubles_remind_next_season"() RETURNS boolean
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_remind_next_season"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_remove_team_member"("p_team_id" "uuid", "p_player_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_remove_team_member"("p_team_id" "uuid", "p_player_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_remove_team_member"("p_team_id" "uuid", "p_player_id" "uuid") IS 'REQ-R2 late window: drop a player from a confirmed team, or leave it yourself. Refuses below REQ-T1''s minimum of two.';



CREATE OR REPLACE FUNCTION "public"."doubles_rename_team"("p_team_id" "uuid", "p_name" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_rename_team"("p_team_id" "uuid", "p_name" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_rename_team"("p_team_id" "uuid", "p_name" "text") IS 'Rename a team. Not window-limited: the name is cosmetic and carries no competitive meaning.';



CREATE OR REPLACE FUNCTION "public"."doubles_report_score"("p_challenge_id" "uuid", "p_sets" "jsonb" DEFAULT NULL::"jsonb", "p_default_reason" "text" DEFAULT NULL::"text", "p_defaulting_team_id" "uuid" DEFAULT NULL::"uuid") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_caller     uuid := auth.uid();
    v_c          record;
    v_match      uuid;
    v_set        jsonb;
    v_n          int := 0;
    v_cg         int;
    v_dg         int;
    v_ctb        int;
    v_dtb        int;
    v_is_mtb     boolean;
    v_hi         int;
    v_lo         int;
    v_hi_tb      int;
    v_lo_tb      int;
    v_challenger_sets int := 0;
    v_challenged_sets int := 0;
    v_winner     uuid;
    v_total      int;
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
    v_total := jsonb_array_length(p_sets);
    if v_total > 3 then
        raise exception 'A match is at most 3 sets.' using errcode = 'check_violation';
    end if;
    if v_total < 2 then
        raise exception 'Enter both of the first two sets.' using errcode = 'check_violation';
    end if;

    insert into public.doubles_matches
        (challenge_id, ladder_id, status, reported_by, reported_at)
    values (p_challenge_id, v_c.ladder_id, 'pending_confirm', v_caller, now())
    returning id into v_match;

    for v_set in select * from jsonb_array_elements(p_sets) loop
        v_n := v_n + 1;
        v_cg     := (v_set ->> 'challenger_games')::int;
        v_dg     := (v_set ->> 'challenged_games')::int;
        v_ctb    := (v_set ->> 'challenger_tiebreak')::int;
        v_dtb    := (v_set ->> 'challenged_tiebreak')::int;
        v_is_mtb := coalesce((v_set ->> 'is_match_tiebreak')::boolean, false);

        if v_cg is null or v_dg is null then
            raise exception 'Set % is missing a score.', v_n using errcode = 'check_violation';
        end if;
        if v_cg = v_dg then
            raise exception 'Set % can''t end level.', v_n using errcode = 'check_violation';
        end if;
        if v_is_mtb and v_n <> 3 then
            raise exception 'Only the third set can be a match tiebreak.'
                using errcode = 'check_violation';
        end if;

        v_hi := greatest(v_cg, v_dg);
        v_lo := least(v_cg, v_dg);

        if v_is_mtb then
            -- REQ-M1: 10-point match tiebreak, by two clear.
            if v_hi < 10 or v_hi - v_lo < 2 then
                raise exception 'A match tiebreak is won with 10 or more points, two clear (you entered %-%).',
                    v_hi, v_lo using errcode = 'check_violation';
            end if;
            if v_ctb is not null or v_dtb is not null then
                raise exception 'A match tiebreak has no separate tiebreak score.'
                    using errcode = 'check_violation';
            end if;
        else
            if not ((v_hi = 6 and v_lo <= 4) or (v_hi = 7 and v_lo in (5, 6))) then
                raise exception 'Set % isn''t a valid set score (%-%). A set is won 6-0 to 6-4, 7-5, or 7-6.',
                    v_n, v_hi, v_lo using errcode = 'check_violation';
            end if;
            if v_hi = 7 and v_lo = 6 then
                if v_ctb is null or v_dtb is null then
                    raise exception 'Set % went to a tiebreak — enter the tiebreak points.', v_n
                        using errcode = 'check_violation';
                end if;
                -- The side with 7 games must have won the tiebreak.
                v_hi_tb := case when v_cg > v_dg then v_ctb else v_dtb end;
                v_lo_tb := case when v_cg > v_dg then v_dtb else v_ctb end;
                if v_hi_tb < 7 or v_hi_tb - v_lo_tb < 2 then
                    raise exception 'Set % tiebreak: the winner needs 7 or more points, two clear (you entered %-%).',
                        v_n, v_hi_tb, v_lo_tb using errcode = 'check_violation';
                end if;
            elsif v_ctb is not null or v_dtb is not null then
                raise exception 'Set % wasn''t 7-6, so it has no tiebreak points.', v_n
                    using errcode = 'check_violation';
            end if;
        end if;

        insert into public.doubles_match_sets
            (match_id, set_number, challenger_games, challenged_games,
             challenger_tiebreak, challenged_tiebreak, is_match_tiebreak)
        values (v_match, v_n, v_cg, v_dg, v_ctb, v_dtb, v_is_mtb);

        if v_cg > v_dg then v_challenger_sets := v_challenger_sets + 1;
                       else v_challenged_sets := v_challenged_sets + 1; end if;

        -- After two sets: either it's over (2-0) and there must be no third,
        -- or it's split and there must be one.
        if v_n = 2 then
            if v_challenger_sets <> v_challenged_sets and v_total = 3 then
                raise exception 'Someone already won in two sets, so there''s no third set.'
                    using errcode = 'check_violation';
            end if;
            if v_challenger_sets = v_challenged_sets and v_total = 2 then
                raise exception 'Sets are split — enter the deciding tiebreak.'
                    using errcode = 'check_violation';
            end if;
        end if;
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


ALTER FUNCTION "public"."doubles_report_score"("p_challenge_id" "uuid", "p_sets" "jsonb", "p_default_reason" "text", "p_defaulting_team_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_report_score"("p_challenge_id" "uuid", "p_sets" "jsonb", "p_default_reason" "text", "p_defaulting_team_id" "uuid") IS 'REQ-M1/M2/M3: report a doubles result. Sets validated against the standard format (6-x, 7-5, 7-6 with tiebreak points; 10-point match tiebreak). Winner is DERIVED from the set rows. Defaults record no sets (PRD Q6).';



CREATE OR REPLACE FUNCTION "public"."doubles_respond_to_challenge"("p_challenge_id" "uuid", "p_action" "text", "p_players" "uuid"[] DEFAULT NULL::"uuid"[]) RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_respond_to_challenge"("p_challenge_id" "uuid", "p_action" "text", "p_players" "uuid"[]) OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_respond_to_challenge"("p_challenge_id" "uuid", "p_action" "text", "p_players" "uuid"[]) IS 'REQ-C4 accept/decline/cancel. On accept, REQ-C3: a roster bigger than two must name the pair it is fielding.';



CREATE OR REPLACE FUNCTION "public"."doubles_respond_to_invite"("p_team_id" "uuid", "p_accept" boolean) RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_respond_to_invite"("p_team_id" "uuid", "p_accept" boolean) OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_respond_to_invite"("p_team_id" "uuid", "p_accept" boolean) IS 'REQ-E7/E8: accept or decline a partner invite, then settle the team through doubles_settle_team. Returns declined | declined_team_dissolved | accepted | accepted_team_confirmed.';



CREATE OR REPLACE FUNCTION "public"."doubles_run_season_drip"() RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    s        record;
    p        record;
    v_stage  text;
    v_title  text;
    v_body   text;
    v_count  int := 0;
    v_mid    date;
begin
    for s in
        select * from public.doubles_seasons
         where lifecycle_managed
           and (state in ('registration_open', 'late_registration')
                -- Stage 4 goes out in the two days after registration ends.
                or (state = 'active'
                    and current_date between late_registration_ends_on + 1
                                         and late_registration_ends_on + 2))
    loop
        v_mid := s.registration_opens_on
               + ((s.registration_closes_on - s.registration_opens_on) / 2);

        if current_date > s.late_registration_ends_on then
            v_stage := 'season_reg_closed';
            v_title := 'Doubles registration has closed';
            v_body  := s.name || ' is under way. Open Volee to get a reminder when the next season opens.';
        elsif s.late_registration_ends_on - current_date <= 2 then
            v_stage := 'season_reg_closing';
            v_title := '48 hours left to register';
            v_body  := s.name || ' stops taking new teams on ' ||
                       to_char(s.late_registration_ends_on, 'FMMon FMDD') || '. Register now to play this season.';
        elsif current_date >= v_mid then
            v_stage := 'season_reg_midpoint';
            v_title := 'Still looking for a partner?';
            v_body  := 'Registration for ' || s.name || ' is open until ' ||
                       to_char(s.late_registration_ends_on, 'FMMon FMDD') ||
                       '. Invite a friend or pick someone near your level.';
        else
            v_stage := 'season_reg_open';
            v_title := 'Doubles registration is open';
            v_body  := s.name || ' starts ' || to_char(s.starts_on, 'FMMon FMDD') ||
                       '. Grab a partner and register. It''s free.';
        end if;

        for p in
            select pr.id
            from public.profiles pr
            where coalesce(pr.is_managing_parent, false) = false
              and public.doubles_bracket_of(pr.id) = s.bracket     -- 🚨 wall
              and pr.ntrp is not null
              -- Not already on a team for this season.
              and not exists (
                  select 1
                    from public.doubles_team_members tm
                    join public.doubles_ladders l on l.id = tm.ladder_id
                   where tm.player_id = pr.id
                     and l.season_id = s.id
                     and tm.status in ('invited', 'accepted'))
              -- Once per stage per season.
              and not exists (
                  select 1 from public.doubles_notifications n
                   where n.recipient_id = pr.id
                     and n.kind = v_stage
                     and n.payload ->> 'seasonId' = s.id::text)
        loop
            if public.doubles_notify(p.id, v_stage, v_title, v_body,
                   jsonb_build_object('type', 'season', 'seasonId', s.id), true) is not null
            then
                v_count := v_count + 1;
            end if;
        end loop;
    end loop;

    return v_count;
end;
$$;


ALTER FUNCTION "public"."doubles_run_season_drip"() OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_run_season_drip"() IS 'REQ-R3 drip campaign. Idempotent per (player, stage, season). Intended for pg_cron; deliberately NOT scheduled by the migration.';



CREATE OR REPLACE FUNCTION "public"."doubles_sandbag_candidates"("p_match_id" "uuid") RETURNS TABLE("player_id" "uuid", "display_name" "text")
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_caller uuid := auth.uid();
    v_m      record;
    v_c      record;
    v_theirs uuid;
    v_lineup uuid[];
begin
    if v_caller is null then return; end if;

    select * into v_m from public.doubles_matches where id = p_match_id;
    if v_m.id is null or v_m.status <> 'confirmed' then return; end if;
    select * into v_c from public.doubles_challenges where id = v_m.challenge_id;
    if v_c.match_kind <> 'competitive' then return; end if;

    if public.doubles_is_team_member(v_c.challenger_team_id, v_caller) then
        v_theirs := v_c.challenged_team_id; v_lineup := v_c.challenged_players;
    elsif public.doubles_is_team_member(v_c.challenged_team_id, v_caller) then
        v_theirs := v_c.challenger_team_id; v_lineup := v_c.challenger_players;
    else
        return;
    end if;

    return query
        select p.id, p.display_name
          from public.doubles_team_members tm
          join public.profiles p on p.id = tm.player_id
         where tm.team_id = v_theirs
           and tm.status = 'accepted'
           and (v_lineup is null or tm.player_id = any (v_lineup))
         order by p.display_name;
end;
$$;


ALTER FUNCTION "public"."doubles_sandbag_candidates"("p_match_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_season_accepts_registrations"("p_season" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select exists (
        select 1 from public.doubles_seasons s
         where s.id = p_season
           and s.state in ('registration_open', 'late_registration', 'active')
           and current_date <= s.late_registration_ends_on
    );
$$;


ALTER FUNCTION "public"."doubles_season_accepts_registrations"("p_season" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_season_accepts_registrations"("p_season" "uuid") IS 'REQ-R1/R2: true while a season still takes registrations. Date-driven, because REQ-R2''s late window falls inside a RUNNING season — a state-only test made late registration unreachable.';



CREATE OR REPLACE FUNCTION "public"."doubles_season_launch"("p_name" "text", "p_starts_on" "date", "p_bracket" "text" DEFAULT 'adult'::"text", "p_regions" "text"[] DEFAULT NULL::"text"[], "p_months" integer DEFAULT 4) RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_season_launch"("p_name" "text", "p_starts_on" "date", "p_bracket" "text", "p_regions" "text"[], "p_months" integer) OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_season_launch"("p_name" "text", "p_starts_on" "date", "p_bracket" "text", "p_regions" "text"[], "p_months" integer) IS 'Create a lifecycle-managed season from a start date (calendar per REQ-R1/R2/S1) with a ladder per gender per region, then tick it. The single call to make on release day.';



CREATE OR REPLACE FUNCTION "public"."doubles_season_of_team"("p_team" "uuid") RETURNS "uuid"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select l.season_id
      from public.doubles_teams t
      join public.doubles_ladders l on l.id = t.ladder_id
     where t.id = p_team;
$$;


ALTER FUNCTION "public"."doubles_season_of_team"("p_team" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_season_tick"() RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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
                where lifecycle_managed and state in ('registration_open','late_registration','active')) then
        v_drip := public.doubles_run_season_drip();
    end if;

    return jsonb_build_object('moves', v_moves, 'drip_sent', v_drip, 'reminders_sent', v_remind);
end;
$$;


ALTER FUNCTION "public"."doubles_season_tick"() OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_season_tick"() IS 'Daily: advance every lifecycle_managed season by date (REQ-S2), close out challenges at season end (F15), run the registration drip (REQ-R3) and the "remind me" list (REQ-R4). Ignores unmanaged seasons.';



CREATE OR REPLACE FUNCTION "public"."doubles_seasons_calendar_guard"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_seasons_calendar_guard"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_send_challenge"("p_challenged_team_id" "uuid", "p_match_kind" "text", "p_scheduled_for" timestamp with time zone DEFAULT NULL::timestamp with time zone, "p_location_name" "text" DEFAULT NULL::"text", "p_location_lat" double precision DEFAULT NULL::double precision, "p_location_lng" double precision DEFAULT NULL::double precision, "p_message" "text" DEFAULT NULL::"text", "p_players" "uuid"[] DEFAULT NULL::"uuid"[]) RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_send_challenge"("p_challenged_team_id" "uuid", "p_match_kind" "text", "p_scheduled_for" timestamp with time zone, "p_location_name" "text", "p_location_lat" double precision, "p_location_lng" double precision, "p_message" "text", "p_players" "uuid"[]) OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_send_challenge"("p_challenged_team_id" "uuid", "p_match_kind" "text", "p_scheduled_for" timestamp with time zone, "p_location_name" "text", "p_location_lat" double precision, "p_location_lng" double precision, "p_message" "text", "p_players" "uuid"[]) IS 'REQ-C1/C3: challenge any confirmed team on your ladder, naming the two players you are fielding (rosters of 3-4 must; pairs need not).';



CREATE OR REPLACE FUNCTION "public"."doubles_set_lineup"("p_challenge_id" "uuid", "p_players" "uuid"[]) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_set_lineup"("p_challenge_id" "uuid", "p_players" "uuid"[]) OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_set_lineup"("p_challenge_id" "uuid", "p_players" "uuid"[]) IS 'REQ-C3 subs: either team swaps its pair while the match is unscored. Same validation as send/accept.';



CREATE OR REPLACE FUNCTION "public"."doubles_settle_score"("p_match_id" "uuid", "p_confirm" boolean) RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_caller uuid := auth.uid();
    v_m      record;
    v_c      record;
    v_reporter_side uuid;
    v_other_side    uuid;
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
    v_other_side := case when v_reporter_side = v_c.challenger_team_id
                         then v_c.challenged_team_id else v_c.challenger_team_id end;

    -- REQ-C5: the confirming player must be on the OTHER team.
    if not public.doubles_is_team_member(v_other_side, v_caller) then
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

    -- Dispute: clear the score so it can be reported again. Sets first --
    -- they'd otherwise be orphaned, and doubles_standings reads games and sets
    -- straight off them, so a disputed score must contribute neither.
    delete from public.doubles_match_sets where match_id = p_match_id;
    delete from public.doubles_matches where id = p_match_id;

    -- Back to where it was before the report, so Report score reappears for
    -- both teams (doubles_report_score requires one of these three states).
    update public.doubles_challenges
       set state = 'played', updated_at = now()
     where id = v_m.challenge_id;

    perform public.doubles_notify_team(
        v_reporter_side,
        'score_disputed',
        'Score disputed',
        'The other team didn''t agree with that score. Sort it out between you and report it again.',
        jsonb_build_object('type', 'challenge', 'challengeId', v_m.challenge_id)
    );

    return 'disputed';
end;
$$;


ALTER FUNCTION "public"."doubles_settle_score"("p_match_id" "uuid", "p_confirm" boolean) OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_settle_score"("p_match_id" "uuid", "p_confirm" boolean) IS 'REQ-C5: the OTHER team confirms or disputes. A dispute clears the reported score and returns the challenge to ''played'' so either team can report again -- there is no admin console to escalate to.';



CREATE OR REPLACE FUNCTION "public"."doubles_settle_stale_registrations"() RETURNS TABLE("invites_expired" integer, "teams_confirmed" integer, "teams_dissolved" integer)
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    SET "row_security" TO 'off'
    AS $$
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


ALTER FUNCTION "public"."doubles_settle_stale_registrations"() OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_settle_stale_registrations"() IS 'Sweeps teams left pending past the close of registration: expires outstanding invites (REQ-E8), then confirms teams with >=2 accepted and dissolves the rest. Idempotent and exception-safe per team.';



CREATE OR REPLACE FUNCTION "public"."doubles_settle_team"("p_team_id" "uuid") RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."doubles_settle_team"("p_team_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_settle_team"("p_team_id" "uuid") IS 'Single decision point for pending -> confirmed | dissolved. Confirms on >=2 accepted (promoting an alternate if expiry left fewer than two primaries, REQ-K4); otherwise dissolves and frees every REQ-T4 slot. Idempotent.';



CREATE OR REPLACE FUNCTION "public"."doubles_team_inactive"("p_team" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
  with t as (
    select id, coalesce(confirmed_at, created_at) as since
      from doubles_teams where id = p_team and state = 'confirmed'
  ),
  dodge as (
    select max(coalesce(c.responded_at, c.updated_at)) as at
      from doubles_challenges c
     where c.challenged_team_id = p_team
       and c.match_kind = 'competitive'
       and c.state in ('declined', 'expired')
  ),
  active as (
    -- The last time this team agreed to a match or played one, on either
    -- side of the challenge.
    select max(greatest(c.responded_at, m.played_at, m.reported_at)) as at
      from doubles_challenges c
      left join doubles_matches m on m.challenge_id = c.id
     where (c.challenger_team_id = p_team or c.challenged_team_id = p_team)
       and c.state in ('accepted', 'scheduled', 'played', 'reported', 'confirmed')
  )
  select coalesce((
    select dodge.at is not null
       and dodge.at > coalesce(active.at, '-infinity'::timestamptz)
       and coalesce(active.at, t.since) < now() - interval '7 days'
      from t, dodge, active
  ), false);
$$;


ALTER FUNCTION "public"."doubles_team_inactive"("p_team" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_team_members_enforce_max"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    occupied int;
begin
    select count(*) into occupied
      from public.doubles_team_members
     where team_id = new.team_id
       and status in ('invited', 'accepted')
       and id <> new.id;

    if occupied >= 4 then
        raise exception
            'Team already has the maximum of 4 players (REQ-T1).'
            using errcode = 'check_violation';
    end if;

    return new;
end;
$$;


ALTER FUNCTION "public"."doubles_team_members_enforce_max"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_team_members_lock_roster"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    target_team uuid;
    v_season    uuid;
    v_state     text;
begin
    if current_setting('volee.admin_override', true) = 'on' then
        return coalesce(new, old);
    end if;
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


ALTER FUNCTION "public"."doubles_team_members_lock_roster"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_team_members_sync_ladder"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    parent_ladder uuid;
begin
    select ladder_id into parent_ladder
      from public.doubles_teams
     where id = new.team_id;

    if parent_ladder is null then
        raise exception 'doubles_team_members: team % does not exist', new.team_id;
    end if;

    new.ladder_id := parent_ladder;
    return new;
end;
$$;


ALTER FUNCTION "public"."doubles_team_members_sync_ladder"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."doubles_team_skill"("team" "uuid") RETURNS numeric
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select max(skill_value)
      from public.doubles_team_members
     where team_id = team
       and role = 'primary'
       and status = 'accepted';
$$;


ALTER FUNCTION "public"."doubles_team_skill"("team" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."doubles_team_skill"("team" "uuid") IS 'REQ-K4: team display rating = highest primary partner rating, from the registration-time snapshot.';



CREATE OR REPLACE FUNCTION "public"."enforce_challenge_friend_gate"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
    s record;
    t record;
    sender_is_adult boolean;
    target_is_adult boolean;
    is_friends boolean;
begin
    if NEW.to_user is null then
        return NEW;
    end if;

    if NEW.from_user = NEW.to_user then
        return NEW;
    end if;

    select * into s from profiles where id = NEW.from_user;
    select * into t from profiles where id = NEW.to_user;

    if profile_adult_transition_due(s.date_of_birth, s.tier, s.ntrp, s.is_managing_parent)
       or profile_adult_transition_due(t.date_of_birth, t.tier, t.ntrp, t.is_managing_parent) then
        raise exception using
            errcode = 'check_violation',
            message = 'This player is moving up to the adult ladder and can''t play until they finish.',
            hint    = 'They''ll be back once they pick their NTRP level.';
    end if;

    sender_is_adult := not coalesce(profile_is_minor(s.date_of_birth, s.tier, s.ntrp, s.is_managing_parent), true);
    target_is_adult := not coalesce(profile_is_minor(t.date_of_birth, t.tier, t.ntrp, t.is_managing_parent), true);

    if sender_is_adult <> target_is_adult then
        raise exception using
            errcode = 'check_violation',
            message = 'Adult and youth ladders are completely separate.',
            hint    = 'Use the casual-match log if you played someone outside your age group off the platform.';
    end if;

    if sender_is_adult and target_is_adult then
        return NEW;
    end if;

    select exists (
        select 1 from friendships f
        where f.status = 'accepted'
          and ((f.user_id = NEW.from_user and f.friend_id = NEW.to_user)
               or (f.user_id = NEW.to_user and f.friend_id = NEW.from_user))
    ) into is_friends;

    if is_friends then
        return NEW;
    end if;

    raise exception using
        errcode = 'check_violation',
        message = 'Junior players must be accepted friends to challenge each other.',
        hint    = 'Send a friend request first; once accepted you can challenge.';
end;
$$;


ALTER FUNCTION "public"."enforce_challenge_friend_gate"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."enforce_challenge_friend_gate_on_update"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    sender_is_adult boolean;
    target_is_adult boolean;
    is_friends boolean;
BEGIN
    IF NOT (OLD.to_user IS NULL AND NEW.to_user IS NOT NULL) THEN
        RETURN NEW;
    END IF;

    IF NEW.from_user = NEW.to_user THEN
        RETURN NEW;
    END IF;

    SELECT (ntrp IS NOT NULL) INTO sender_is_adult
    FROM profiles WHERE id = NEW.from_user;

    SELECT (ntrp IS NOT NULL) INTO target_is_adult
    FROM profiles WHERE id = NEW.to_user;

    IF COALESCE(sender_is_adult, false) <> COALESCE(target_is_adult, false) THEN
        RAISE EXCEPTION USING
            ERRCODE = 'check_violation',
            MESSAGE = 'Adult and youth ladders are completely separate.',
            HINT    = 'Use the casual-match log if you played someone outside your age group off the platform.';
    END IF;

    IF COALESCE(sender_is_adult, false) AND COALESCE(target_is_adult, false) THEN
        RETURN NEW;
    END IF;

    SELECT EXISTS (
        SELECT 1 FROM friendships f
        WHERE f.status = 'accepted'
          AND ((f.user_id = NEW.from_user AND f.friend_id = NEW.to_user)
               OR (f.user_id = NEW.to_user AND f.friend_id = NEW.from_user))
    ) INTO is_friends;

    IF is_friends THEN
        RETURN NEW;
    END IF;

    RAISE EXCEPTION USING
        ERRCODE = 'check_violation',
        MESSAGE = 'Junior players must be accepted friends to accept each other''s open challenges.',
        HINT    = 'Send a friend request first; once accepted you can accept this match.';
END;
$$;


ALTER FUNCTION "public"."enforce_challenge_friend_gate_on_update"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."enforce_friendship_bracket_gate"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    sender_is_adult boolean;
    target_is_adult boolean;
BEGIN
    IF NEW.user_id = NEW.friend_id THEN
        RETURN NEW;
    END IF;

    SELECT (ntrp IS NOT NULL) INTO sender_is_adult
    FROM profiles WHERE id = NEW.user_id;

    SELECT (ntrp IS NOT NULL) INTO target_is_adult
    FROM profiles WHERE id = NEW.friend_id;

    IF COALESCE(sender_is_adult, false) <> COALESCE(target_is_adult, false) THEN
        RAISE EXCEPTION USING
            ERRCODE = 'check_violation',
            MESSAGE = 'Adult and youth ladders are completely separate.',
            HINT    = 'You can''t send a friend request to a player in a different age group.';
    END IF;

    RETURN NEW;
END;
$$;


ALTER FUNCTION "public"."enforce_friendship_bracket_gate"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."expire_old_open_challenges"() RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    expired_count integer;
BEGIN
    UPDATE challenges
       SET status = 'cancelled'
     WHERE challenge_type = 'open'
       AND status = 'pending'
       AND COALESCE(scheduled_for_end, scheduled_for) IS NOT NULL
       AND COALESCE(scheduled_for_end, scheduled_for) < now();
    GET DIAGNOSTICS expired_count = ROW_COUNT;
    RETURN expired_count;
END;
$$;


ALTER FUNCTION "public"."expire_old_open_challenges"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."family_member_transferable"("p_kid" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select coalesce((select date_of_birth <= (current_date + interval '30 days' - interval '18 years')::date
                       from public.profiles where id = p_kid), false);
$$;


ALTER FUNCTION "public"."family_member_transferable"("p_kid" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."family_members_enforce_caps"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_plan          text;
    v_total_after   int;
    v_playing_after int;
    v_parents_after int;
BEGIN
    SELECT plan_tier INTO v_plan
      FROM public.family_groups WHERE id = NEW.family_id;

    -- Solo plans: owner only.
    IF v_plan IN ('individual', 'student') THEN
        SELECT count(*) INTO v_total_after
          FROM public.family_members
         WHERE family_id = NEW.family_id
           AND id IS DISTINCT FROM NEW.id;
        v_total_after := v_total_after + 1;
        IF v_total_after > 1 THEN
            RAISE EXCEPTION 'Plan % allows only one member (the owner). Upgrade to family to add more.', v_plan;
        END IF;
        RETURN NEW;
    END IF;

    -- Family plans: 5 playing members + 2 parents max.
    SELECT
        count(*) FILTER (WHERE id IS DISTINCT FROM NEW.id) + 1,
        count(*) FILTER (WHERE id IS DISTINCT FROM NEW.id AND is_playing)
            + CASE WHEN NEW.is_playing THEN 1 ELSE 0 END,
        count(*) FILTER (WHERE id IS DISTINCT FROM NEW.id AND role IN ('owner','parent'))
            + CASE WHEN NEW.role IN ('owner','parent') THEN 1 ELSE 0 END
      INTO v_total_after, v_playing_after, v_parents_after
      FROM public.family_members
     WHERE family_id = NEW.family_id;

    IF v_playing_after > 5 THEN
        RAISE EXCEPTION 'Family plan allows up to 5 playing members (got %).', v_playing_after;
    END IF;
    IF v_parents_after > 2 THEN
        RAISE EXCEPTION 'Family plan allows up to 2 parents (got %).', v_parents_after;
    END IF;

    RETURN NEW;
END;
$$;


ALTER FUNCTION "public"."family_members_enforce_caps"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."family_members_kid_age_guard"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare v_dob date;
begin
    if new.role <> 'kid' then return new; end if;
    select date_of_birth into v_dob from public.profiles where id = new.user_id;
    if v_dob is not null and v_dob <= current_date - interval '18 years' then
        raise exception 'Family members who are 18 or older need their own account.'
            using errcode = 'check_violation';
    end if;
    return new;
end;
$$;


ALTER FUNCTION "public"."family_members_kid_age_guard"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."family_notify_kids_turning_18"() RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    r     record;
    n     int := 0;
    v_when date;
    v_body text;
begin
    if coalesce((select value from public.app_settings where key = 'kid_age_alerts'), 'off') <> 'on' then
        return 0;
    end if;

    for r in
        select fm.user_id as kid_id, p.display_name as kid_name, p.date_of_birth,
               fg.owner_id,
               (p.date_of_birth + interval '18 years')::date as turns18
          from public.family_members fm
          join public.family_groups fg on fg.id = fm.family_id
          join public.profiles p on p.id = fm.user_id
         where fm.role = 'kid'
           and p.date_of_birth is not null
           and (p.date_of_birth + interval '18 years')::date
               between current_date - interval '365 days' and current_date + interval '30 days'
           and fg.owner_id <> fm.user_id
           and not exists (
               select 1 from public.doubles_notifications dn
                where dn.recipient_id = fg.owner_id
                  and dn.kind = 'family_kid_turning_18'
                  and dn.payload ->> 'kidId' = fm.user_id::text)
    loop
        v_when := r.turns18;
        v_body := case
            when v_when > current_date then
                coalesce(r.kid_name, 'A member of your family') || ' turns 18 on '
                || to_char(v_when, 'Mon DD') || '. After that they''ll need their own Volee account. '
                || 'We''ll help you move their profile, record and friends over — nothing is lost.'
            else
                coalesce(r.kid_name, 'A member of your family') || ' turned 18 on '
                || to_char(v_when, 'Mon DD') || ' and will need their own Volee account. '
                || 'We''ll help you move their profile, record and friends over — nothing is lost.'
        end;
        perform public.doubles_notify(r.owner_id, 'family_kid_turning_18',
            coalesce(r.kid_name, 'A family member') || ' is turning 18',
            v_body,
            jsonb_build_object('type', 'family', 'kidId', r.kid_id, 'turns18', v_when),
            false);
        n := n + 1;
    end loop;
    return n;
end;
$$;


ALTER FUNCTION "public"."family_notify_kids_turning_18"() OWNER TO "postgres";


COMMENT ON FUNCTION "public"."family_notify_kids_turning_18"() IS 'Defect 03b: tell the family owner once when a kid member is within 30 days of 18 (or turned 18 in the last year). Gated on app_settings.kid_age_alerts = on.';



CREATE OR REPLACE FUNCTION "public"."family_transfer_accept"("p_ntrp" numeric DEFAULT NULL::numeric) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_caller uuid := auth.uid();
    t        record;
    p        record;
    v_due    boolean;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;
    select * into t from public.family_transfers
     where kid_id = v_caller and status = 'pending' limit 1;
    if t.id is null then
        raise exception 'There''s no account transfer waiting for you.' using errcode = 'check_violation';
    end if;
    select * into p from public.profiles where id = v_caller;
    v_due := profile_adult_transition_due(p.date_of_birth, p.tier, p.ntrp, p.is_managing_parent);

    delete from public.family_members where user_id = v_caller and family_id = t.family_id and role = 'kid';
    update public.family_transfers set status = 'completed', settled_at = now() where id = t.id;
    -- Audit 2026-11-18: the account is now the member's own. End every other
    -- session on it (e.g. ones the former manager minted with family_switch
    -- while the transfer was pending); sessions never expire on this project.
    -- Refresh tokens are removed with their sessions (FK on delete cascade).
    delete from auth.sessions
     where user_id = v_caller
       and id is distinct from nullif(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'session_id', '')::uuid;

    -- Their junior season is over: move up now. Otherwise they stay junior
    -- and the app asks for their level when the season ends.
    if v_due then
        perform public.complete_adult_transition(p_ntrp);
    end if;

    perform public.doubles_notify(t.owner_id, 'family_transfer',
        coalesce(p.display_name, 'Your family member') || ' has their own account',
        'They accepted the transfer. Their profile, record and friends went with them, and they''re no longer on your family plan.',
        jsonb_build_object('type', 'family', 'kidId', v_caller), false);

    return jsonb_build_object('converted_to_adult', v_due);
end;
$$;


ALTER FUNCTION "public"."family_transfer_accept"("p_ntrp" numeric) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."family_transfer_overview"() RETURNS "jsonb"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select coalesce(jsonb_agg(jsonb_build_object(
        'member_id', fm.id,
        'kid_id', fm.user_id,
        'transferable', public.family_member_transferable(fm.user_id),
        'pending_id', t.id,
        'pending_email', t.new_email)), '[]'::jsonb)
      from public.family_groups fg
      join public.family_members fm on fm.family_id = fg.id and fm.role = 'kid'
      left join public.family_transfers t on t.kid_id = fm.user_id and t.status = 'pending'
     where fg.owner_id = auth.uid();
$$;


ALTER FUNCTION "public"."family_transfer_overview"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."family_transfer_pending"() RETURNS "jsonb"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select (select jsonb_build_object(
                'id', t.id,
                'owner_name', po.display_name,
                'needs_ntrp', profile_adult_transition_due(p.date_of_birth, p.tier, p.ntrp, p.is_managing_parent),
                'display_name', p.display_name)
              from public.family_transfers t
              join public.profiles p  on p.id  = t.kid_id
              left join public.profiles po on po.id = t.owner_id
             where t.kid_id = auth.uid() and t.status = 'pending'
             limit 1);
$$;


ALTER FUNCTION "public"."family_transfer_pending"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."generate_invite_code"() RETURNS "text"
    LANGUAGE "plpgsql"
    AS $$
declare
    -- No 0/O/1/I so a code read aloud or typed from a text isn't ambiguous.
    alphabet constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    v_code text;
begin
    loop
        v_code := '';
        for i in 1..6 loop
            v_code := v_code || substr(alphabet, 1 + floor(random() * length(alphabet))::int, 1);
        end loop;
        exit when not exists (select 1 from public.profiles where invite_code = v_code);
    end loop;
    return v_code;
end;
$$;


ALTER FUNCTION "public"."generate_invite_code"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_conversations"("p_user_id" "uuid") RETURNS TABLE("partner_id" "uuid", "partner_name" "text", "partner_avatar_url" "text", "last_message" "text", "last_message_at" timestamp with time zone, "unread_count" bigint)
    LANGUAGE "sql" STABLE
    SET "search_path" TO 'public'
    AS $$
  WITH conversation_partners AS (
    -- Get all unique conversation partners
    SELECT DISTINCT
      CASE
        WHEN from_user = p_user_id THEN to_user
        ELSE from_user
      END AS partner
    FROM messages
    WHERE from_user = p_user_id OR to_user = p_user_id
  ),
  latest_messages AS (
    -- Get the latest message for each conversation
    SELECT DISTINCT ON (cp.partner)
      cp.partner,
      m.body,
      m.created_at
    FROM conversation_partners cp
    JOIN messages m ON (
      (m.from_user = p_user_id AND m.to_user = cp.partner)
      OR (m.from_user = cp.partner AND m.to_user = p_user_id)
    )
    ORDER BY cp.partner, m.created_at DESC
  ),
  unread_counts AS (
    -- Count unread messages per sender
    SELECT
      from_user AS partner,
      COUNT(*) AS cnt
    FROM messages
    WHERE to_user = p_user_id AND read_at IS NULL
    GROUP BY from_user
  )
  SELECT
    lm.partner AS partner_id,
    p.display_name AS partner_name,
    p.avatar_url AS partner_avatar_url,
    lm.body AS last_message,
    lm.created_at AS last_message_at,
    COALESCE(uc.cnt, 0) AS unread_count
  FROM latest_messages lm
  JOIN profiles p ON p.id = lm.partner
  LEFT JOIN unread_counts uc ON uc.partner = lm.partner
  ORDER BY lm.created_at DESC;
$$;


ALTER FUNCTION "public"."get_conversations"("p_user_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_email_for_username"("p_username" "public"."citext") RETURNS "text"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  SELECT u.email
  FROM public.profiles p
  JOIN auth.users u ON u.id = p.id
  WHERE p.username = p_username
  LIMIT 1;
$$;


ALTER FUNCTION "public"."get_email_for_username"("p_username" "public"."citext") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."glicko2_f"("x" numeric, "a" numeric, "d2" numeric, "p2" numeric, "v" numeric, "tau" numeric) RETURNS numeric
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO 'public'
    AS $$
  SELECT (exp(x) * (d2 - p2 - v - exp(x)))
         / (2.0 * (p2 + v + exp(x)) ^ 2)
         - (x - a) / (tau * tau);
$$;


ALTER FUNCTION "public"."glicko2_f"("x" numeric, "a" numeric, "d2" numeric, "p2" numeric, "v" numeric, "tau" numeric) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."glicko2_glickman_worked_example_test"() RETURNS TABLE("rating_ok" boolean, "rd_ok" boolean, "vol_ok" boolean, "actual_rating" numeric, "actual_rd" numeric, "actual_vol" numeric, "expected_rating" numeric, "expected_rd" numeric, "expected_vol" numeric)
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_result record;
BEGIN
    SELECT * INTO v_result
      FROM public.glicko2_update_after_period(
        1500, 200, 0.06,
        '[
          {"rating":1400,"rd":30,"score":1},
          {"rating":1550,"rd":100,"score":0},
          {"rating":1700,"rd":300,"score":0}
        ]'::jsonb
      );

    expected_rating := 1464.06;
    expected_rd     := 151.52;
    expected_vol    := 0.05999;

    actual_rating := v_result.new_rating;
    actual_rd     := v_result.new_rd;
    actual_vol    := v_result.new_vol;

    rating_ok := abs(actual_rating - expected_rating) < 0.10;
    rd_ok     := abs(actual_rd     - expected_rd)     < 0.10;
    vol_ok    := abs(actual_vol    - expected_vol)    < 0.0001;

    RETURN NEXT;
END;
$$;


ALTER FUNCTION "public"."glicko2_glickman_worked_example_test"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."glicko2_update_after_period"("p_rating" numeric, "p_rd" numeric, "p_vol" numeric, "p_opponents" "jsonb") RETURNS TABLE("new_rating" numeric, "new_rd" numeric, "new_vol" numeric)
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO 'public'
    AS $$
DECLARE
    v_tau      CONSTANT numeric := 0.5;
    v_eps      CONSTANT numeric := 0.000001;
    v_scale    CONSTANT numeric := 173.7178;

    v_mu       numeric;
    v_phi      numeric;
    v_phi2     numeric;

    v_sum_v    numeric := 0;
    v_sum_d    numeric := 0;
    v_v        numeric;
    v_delta    numeric;
    v_delta2   numeric;

    v_opp      jsonb;
    v_or       numeric;
    v_ord      numeric;
    v_os       numeric;
    v_omu      numeric;
    v_ophi     numeric;
    v_g        numeric;
    v_e        numeric;

    -- Volatility iteration via Illinois method.
    -- v_a = Glickman's a = ln(sigma^2). Distinct lowercase names for the
    -- iteration brackets so Postgres' case-folded identifiers don't collide.
    v_a        numeric;
    v_ia       numeric;
    v_ib       numeric;
    v_ic       numeric;
    v_fa       numeric;
    v_fb       numeric;
    v_fc       numeric;
    v_k        int;
    v_iter     int := 0;

    v_new_vol  numeric;
    v_phi_star numeric;
    v_new_phi  numeric;
    v_new_mu   numeric;
BEGIN
    v_mu   := (p_rating - 1500.0) / v_scale;
    v_phi  := p_rd / v_scale;
    v_phi2 := v_phi * v_phi;

    FOR v_opp IN SELECT * FROM jsonb_array_elements(p_opponents)
    LOOP
        v_or  := (v_opp ->> 'rating')::numeric;
        v_ord := (v_opp ->> 'rd')::numeric;
        v_os  := (v_opp ->> 'score')::numeric;

        v_omu  := (v_or - 1500.0) / v_scale;
        v_ophi := v_ord / v_scale;

        v_g := 1.0 / sqrt(1.0 + 3.0 * v_ophi * v_ophi / (pi() * pi()));
        v_e := 1.0 / (1.0 + exp(-v_g * (v_mu - v_omu)));

        v_sum_v := v_sum_v + v_g * v_g * v_e * (1.0 - v_e);
        v_sum_d := v_sum_d + v_g * (v_os - v_e);
    END LOOP;

    v_v      := 1.0 / v_sum_v;
    v_delta  := v_v * v_sum_d;
    v_delta2 := v_delta * v_delta;

    v_a  := ln(p_vol * p_vol);
    v_ia := v_a;

    IF v_delta2 > v_phi2 + v_v THEN
        v_ib := ln(v_delta2 - v_phi2 - v_v);
    ELSE
        v_k := 1;
        LOOP
            EXIT WHEN public.glicko2_f(v_a - v_k * v_tau, v_a, v_delta2, v_phi2, v_v, v_tau) >= 0;
            v_k := v_k + 1;
            EXIT WHEN v_k > 100;
        END LOOP;
        v_ib := v_a - v_k * v_tau;
    END IF;

    v_fa := public.glicko2_f(v_ia, v_a, v_delta2, v_phi2, v_v, v_tau);
    v_fb := public.glicko2_f(v_ib, v_a, v_delta2, v_phi2, v_v, v_tau);

    LOOP
        EXIT WHEN abs(v_ib - v_ia) <= v_eps;
        v_iter := v_iter + 1;
        EXIT WHEN v_iter > 100;

        v_ic := v_ia + (v_ia - v_ib) * v_fa / (v_fb - v_fa);
        v_fc := public.glicko2_f(v_ic, v_a, v_delta2, v_phi2, v_v, v_tau);

        IF v_fc * v_fb <= 0 THEN
            v_ia := v_ib;
            v_fa := v_fb;
        ELSE
            v_fa := v_fa / 2.0;
        END IF;
        v_ib := v_ic;
        v_fb := v_fc;
    END LOOP;

    v_new_vol  := exp(v_ia / 2.0);
    v_phi_star := sqrt(v_phi2 + v_new_vol * v_new_vol);
    v_new_phi  := 1.0 / sqrt(1.0 / (v_phi_star * v_phi_star) + 1.0 / v_v);
    v_new_mu   := v_mu + v_new_phi * v_new_phi * v_sum_d;

    new_rating := v_scale * v_new_mu + 1500.0;
    new_rd     := v_scale * v_new_phi;
    new_vol    := v_new_vol;
    RETURN NEXT;
END;
$$;


ALTER FUNCTION "public"."glicko2_update_after_period"("p_rating" numeric, "p_rd" numeric, "p_vol" numeric, "p_opponents" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."increment_no_show"("p_challenge_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
  v_uid     uuid := auth.uid();
  v_from    uuid;
  v_to      uuid;
  v_counted boolean;
  opp_id    uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'increment_no_show: authentication required';
  END IF;

  SELECT from_user, to_user, COALESCE(no_show_counted, false)
    INTO v_from, v_to, v_counted
    FROM challenges
   WHERE id = p_challenge_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'increment_no_show: challenge not found';
  END IF;

  -- Only a participant may report a no-show, and only ever against the
  -- OTHER participant. (Old code let anyone — including anon — bump the
  -- poster's count.)
  IF v_uid <> v_from AND v_uid <> v_to THEN
    RAISE EXCEPTION 'increment_no_show: caller is not a participant';
  END IF;

  opp_id := CASE WHEN v_from = v_uid THEN v_to ELSE v_from END;

  -- Idempotent: a challenge's no-show counts at most once, no matter how
  -- many times this is called.
  IF NOT v_counted AND opp_id IS NOT NULL THEN
    UPDATE profiles
       SET no_show_count = COALESCE(no_show_count, 0) + 1
     WHERE id = opp_id;
    UPDATE challenges
       SET no_show_counted = true
     WHERE id = p_challenge_id;
  END IF;
END;
$$;


ALTER FUNCTION "public"."increment_no_show"("p_challenge_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."invite_claim"("p_code" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_caller  uuid := auth.uid();
    v_inviter record;
    v_me      record;
    v_code    text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;
    select id, display_name into v_me from public.profiles where id = v_caller;
    if v_me.id is null then
        raise exception 'Finish setting up your profile first.' using errcode = 'check_violation';
    end if;
    if exists (select 1 from public.invite_claims where claimant_id = v_caller) then
        raise exception 'You''ve already used an invite code.' using errcode = 'unique_violation';
    end if;

    select id, display_name into v_inviter
      from public.profiles where invite_code = v_code and not coalesce(is_hidden, false);
    if v_inviter.id is null then
        raise exception 'That invite code doesn''t match anyone.' using errcode = 'check_violation';
    end if;
    if v_inviter.id = v_caller then
        raise exception 'That''s your own code.' using errcode = 'check_violation';
    end if;

    -- Audit 2026-11-18: codes are readable by same-bracket peers via profiles,
    -- so knowing one is not consent. Only brand-new accounts can claim
    -- (the app claims right after sign-up), and never across a block.
    if (select created_at from auth.users where id = v_caller) < now() - interval '7 days' then
        raise exception 'Invite codes are for new accounts.' using errcode = '42501';
    end if;
    if exists (select 1 from public.blocks
                where (blocker_id = v_inviter.id and blocked_id = v_caller)
                   or (blocker_id = v_caller and blocked_id = v_inviter.id)) then
        raise exception 'That invite code doesn''t match anyone.' using errcode = 'check_violation';
    end if;

    insert into public.invite_claims (inviter_id, claimant_id) values (v_inviter.id, v_caller);

    -- Friends, both directions covered by one accepted row.
    if exists (select 1 from public.friendships
                where (user_id = v_inviter.id and friend_id = v_caller)
                   or (user_id = v_caller and friend_id = v_inviter.id)) then
        update public.friendships set status = 'accepted'
         where ((user_id = v_inviter.id and friend_id = v_caller)
             or (user_id = v_caller and friend_id = v_inviter.id))
           and status <> 'accepted';
    else
        insert into public.friendships (user_id, friend_id, status)
        values (v_inviter.id, v_caller, 'accepted');
    end if;

    perform public.doubles_notify(v_inviter.id, 'invite_claimed',
        coalesce(v_me.display_name, 'Your friend') || ' joined Volee',
        'They used your invite code, so you''re already friends. Add them to your doubles team from Register for Doubles.',
        jsonb_build_object('type', 'doubles', 'playerId', v_caller), false);
    perform public.doubles_notify(v_caller, 'invite_claimed',
        'You''re friends with ' || coalesce(v_inviter.display_name, 'your inviter'),
        'Your invite code worked. You can be picked for a doubles team as soon as you''re rated.',
        jsonb_build_object('type', 'doubles', 'playerId', v_inviter.id), false);

    return jsonb_build_object('inviter_id', v_inviter.id, 'inviter_name', v_inviter.display_name);
end;
$$;


ALTER FUNCTION "public"."invite_claim"("p_code" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."invite_message"("p_code" "text") RETURNS "text"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select 'Hey! I''m on Volee, the tennis ladder app, and I want you as my doubles partner. '
        || case when coalesce((select value from public.app_settings where key = 'app_store_url'), '') <> ''
                then 'Get it here: ' || (select value from public.app_settings where key = 'app_store_url')
                else 'Search for "Volee" on the App Store' end
        || ' and enter my invite code ' || p_code || ' when you sign up so we''re linked as friends.';
$$;


ALTER FUNCTION "public"."invite_message"("p_code" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."invite_record"("p_contacts" "jsonb" DEFAULT '[]'::"jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_caller uuid := auth.uid();
    v_code   text;
    c        jsonb;
    v_digits text;
    v_n      int := 0;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;
    select invite_code into v_code from public.profiles where id = v_caller;
    if v_code is null then
        update public.profiles set invite_code = public.generate_invite_code()
         where id = v_caller returning invite_code into v_code;
    end if;

    for c in select * from jsonb_array_elements(coalesce(p_contacts, '[]'::jsonb)) loop
        v_digits := regexp_replace(coalesce(c ->> 'phone', ''), '[^0-9]', '', 'g');
        if length(v_digits) < 7 then continue; end if;
        insert into public.friend_invites (inviter_id, contact_name, phone_hash, phone_last4)
        values (v_caller,
                left(coalesce(nullif(btrim(c ->> 'name'), ''), 'Friend'), 80),
                encode(sha256(v_digits::bytea), 'hex'),
                right(v_digits, 4))
        on conflict (inviter_id, phone_hash) do update
            set contact_name = excluded.contact_name;
        v_n := v_n + 1;
    end loop;

    return jsonb_build_object('code', v_code,
                              'message', public.invite_message(v_code),
                              'recorded', v_n);
end;
$$;


ALTER FUNCTION "public"."invite_record"("p_contacts" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."invite_status"() RETURNS "jsonb"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select jsonb_build_object(
        'code', (select invite_code from public.profiles where id = auth.uid()),
        'message', public.invite_message((select invite_code from public.profiles where id = auth.uid())),
        'invites', coalesce((select jsonb_agg(jsonb_build_object(
                        'id', i.id, 'name', i.contact_name, 'last4', i.phone_last4,
                        'sent_at', i.created_at) order by i.created_at desc)
                    from public.friend_invites i where i.inviter_id = auth.uid()), '[]'::jsonb),
        'joined', coalesce((select jsonb_agg(jsonb_build_object(
                        'id', p.id, 'name', p.display_name, 'joined_at', k.created_at) order by k.created_at desc)
                    from public.invite_claims k join public.profiles p on p.id = k.claimant_id
                   where k.inviter_id = auth.uid()), '[]'::jsonb));
$$;


ALTER FUNCTION "public"."invite_status"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."is_family_member"("fid" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  SELECT EXISTS (
    SELECT 1
      FROM public.family_members
     WHERE family_id = fid
       AND user_id   = auth.uid()
  );
$$;


ALTER FUNCTION "public"."is_family_member"("fid" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."is_family_member"("fid" "uuid") IS 'SECURITY DEFINER membership check — used by family_groups + family_members RLS policies to avoid infinite recursion when checking "am I in this family?".';



CREATE OR REPLACE FUNCTION "public"."ml_challenges_trigger"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
    if new.status = 'accepted' and (tg_op = 'INSERT' or old.status is distinct from 'accepted') then
        perform public.ml_record_forecast(new.id);
    end if;
    return new;
exception when others then
    raise warning 'ml_challenges_trigger: %', sqlerrm;
    return new;
end;
$$;


ALTER FUNCTION "public"."ml_challenges_trigger"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."ml_ensure_shadow"("p_player" "uuid", "p_settings" "jsonb") RETURNS "void"
    LANGUAGE "sql"
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    insert into public.ml_shadow_ratings (player_id, rating, rd, vol)
    select id, coalesce(rating, 100),
           coalesce((p_settings ->> 'initial_rd')::double precision, 150),
           coalesce((p_settings ->> 'initial_vol')::double precision, 0.09)
      from public.profiles where id = p_player
    on conflict (player_id) do nothing;
$$;


ALTER FUNCTION "public"."ml_ensure_shadow"("p_player" "uuid", "p_settings" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."ml_features"("p_a" "uuid", "p_b" "uuid", "p_at" timestamp with time zone, "p_settings" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    a record; b record; sa record; sb record; ma record; mb record;
    a_wins int; b_wins int; idle_a double precision; idle_b double precision;
begin
    select * into a from public.profiles where id = p_a;
    select * into b from public.profiles where id = p_b;
    select * into sa from public.ml_player_summary(p_a, p_at);
    select * into sb from public.ml_player_summary(p_b, p_at);
    perform public.ml_ensure_shadow(p_a, p_settings);
    perform public.ml_ensure_shadow(p_b, p_settings);
    select * into ma from public.ml_shadow_ratings where player_id = p_a;
    select * into mb from public.ml_shadow_ratings where player_id = p_b;
    select count(*) filter (where winner = p_a), count(*) filter (where winner = p_b)
      into a_wins, b_wins
      from public.matches
     where ((p1 = p_a and p2 = p_b) or (p1 = p_b and p2 = p_a)) and played_at < p_at;

    idle_a := extract(epoch from p_at - coalesce(ma.last_match_at, p_at)) / 86400;
    idle_b := extract(epoch from p_at - coalesce(mb.last_match_at, p_at)) / 86400;

    return jsonb_build_object(
        'glicko_prob', public.ml_glicko_prob(coalesce(a.rating, 100), coalesce(a.rating_deviation, 100),
                                             coalesce(b.rating, 100), coalesce(b.rating_deviation, 100)),
        'margin_prob', public.ml_glicko_prob(ma.rating, public.ml_inflate_rd(ma.rd, ma.vol, idle_a),
                                             mb.rating, public.ml_inflate_rd(mb.rd, mb.vol, idle_b)),
        'rating_diff', coalesce(a.rating, 100) - coalesce(b.rating, 100),
        'rd_a', coalesce(a.rating_deviation, 100),
        'rd_b', coalesce(b.rating_deviation, 100),
        'experience_diff', ln(1 + sa.matches_played) - ln(1 + sb.matches_played),
        'rest_days_a', ln(1 + least(coalesce(extract(epoch from p_at - sa.last_played) / 86400, 365), 365)),
        'rest_days_b', ln(1 + least(coalesce(extract(epoch from p_at - sb.last_played) / 86400, 365), 365)),
        'form_diff', sa.form - sb.form,
        'games_share_diff', sa.games_share - sb.games_share,
        'momentum_diff', sa.momentum - sb.momentum,
        'h2h_edge', (a_wins - b_wins)::double precision / (a_wins + b_wins + 2),
        'h2h_meetings', ln(1 + a_wins + b_wins),
        'age_a', coalesce(extract(epoch from p_at - a.date_of_birth::timestamptz) / (86400 * 365.25), 25),
        'age_b', coalesce(extract(epoch from p_at - b.date_of_birth::timestamptz) / (86400 * 365.25), 25),
        'is_womens', (a.gender = 'Womens')::int
    );
end;
$$;


ALTER FUNCTION "public"."ml_features"("p_a" "uuid", "p_b" "uuid", "p_at" timestamp with time zone, "p_settings" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."ml_glicko_prob"("ra" double precision, "rda" double precision, "rb" double precision, "rdb" double precision) RETURNS double precision
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select 1.0 / (1.0 + exp(
        -(1.0 / sqrt(1.0 + 3.0 * ((rda / 173.7178) ^ 2 + (rdb / 173.7178) ^ 2) / (pi() ^ 2)))
        * ((ra - rb) / 173.7178)));
$$;


ALTER FUNCTION "public"."ml_glicko_prob"("ra" double precision, "rda" double precision, "rb" double precision, "rdb" double precision) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."ml_inflate_rd"("rd" double precision, "vol" double precision, "idle_days" double precision) RETURNS double precision
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
    select least(350.0, sqrt(rd * rd + greatest(floor(coalesce(idle_days, 0) / 28.0), 0) * (vol * 173.7178) ^ 2));
$$;


ALTER FUNCTION "public"."ml_inflate_rd"("rd" double precision, "vol" double precision, "idle_days" double precision) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."ml_matches_trigger"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    m record; settings jsonb; w uuid; l uuid; sg record; share double precision; s double precision;
    wr record; lr record; wn record; ln_ record; idle_w double precision; idle_l double precision;
begin
    if new.challenge_id is not null and new.winner is not null then
        update public.ml_forecasts
           set match_id = new.id, a_won = (new.winner = player_a), resolved_at = now()
         where challenge_id = new.challenge_id and resolved_at is null;
    end if;

    if new.p2 is null or new.winner is null or coalesce(new.is_ranked, true) = false then
        return new;
    end if;

    -- Shadow margin-aware Glicko-2 (Volee-ML ratings.py): a win scores
    -- w + (1 - w) * share of games, instead of a flat 1.
    select * into m from public.ml_models where active limit 1;
    settings := coalesce(m.spec -> 'margin_settings', '{}'::jsonb);
    w := new.winner;
    l := case when new.winner = new.p1 then new.p2 else new.p1 end;
    perform public.ml_ensure_shadow(w, settings);
    perform public.ml_ensure_shadow(l, settings);
    select * into wr from public.ml_shadow_ratings where player_id = w;
    select * into lr from public.ml_shadow_ratings where player_id = l;

    select * into sg from public.ml_score_games(new.score);
    share := case when sg.winner_games is null or sg.winner_games + sg.loser_games = 0 then 1.0
                  else sg.winner_games::double precision / (sg.winner_games + sg.loser_games) end;
    s := coalesce((settings ->> 'margin_weight')::double precision, 0.75);
    s := s + (1 - s) * share;

    idle_w := extract(epoch from new.played_at - coalesce(wr.last_match_at, new.played_at)) / 86400;
    idle_l := extract(epoch from new.played_at - coalesce(lr.last_match_at, new.played_at)) / 86400;
    wr.rd := public.ml_inflate_rd(wr.rd, wr.vol, idle_w);
    lr.rd := public.ml_inflate_rd(lr.rd, lr.vol, idle_l);

    select * into wn from public.glicko2_update_after_period(wr.rating::numeric, wr.rd::numeric, wr.vol::numeric,
        jsonb_build_array(jsonb_build_object('rating', lr.rating, 'rd', lr.rd, 'score', s)));
    select * into ln_ from public.glicko2_update_after_period(lr.rating::numeric, lr.rd::numeric, lr.vol::numeric,
        jsonb_build_array(jsonb_build_object('rating', wr.rating, 'rd', wr.rd, 'score', 1 - s)));

    update public.ml_shadow_ratings set rating = wn.new_rating, rd = wn.new_rd, vol = wn.new_vol,
           last_match_at = new.played_at, updated_at = now() where player_id = w;
    update public.ml_shadow_ratings set rating = ln_.new_rating, rd = ln_.new_rd, vol = ln_.new_vol,
           last_match_at = new.played_at, updated_at = now() where player_id = l;

    -- Volee's own rating after this match (profiles were updated before the
    -- matches row was inserted), for the momentum feature.
    insert into public.ml_rating_history (player_id, match_id, rating, created_at)
    select id, new.id, rating, new.played_at from public.profiles where id in (new.p1, new.p2) and rating is not null;

    return new;
exception when others then
    raise warning 'ml_matches_trigger: %', sqlerrm;
    return new;
end;
$$;


ALTER FUNCTION "public"."ml_matches_trigger"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."ml_player_summary"("p_player" "uuid", "p_at" timestamp with time zone, OUT "matches_played" integer, OUT "last_played" timestamp with time zone, OUT "form" double precision, OUT "games_share" double precision, OUT "momentum" double precision) RETURNS "record"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    wins int := 0; n int := 0; g_won int := 0; g_total int := 0; r record; sg record;
    newest double precision; oldest double precision; hist int;
begin
    select count(*), max(played_at) into matches_played, last_played
      from public.matches
     where (p1 = p_player or p2 = p_player) and p2 is not null and winner is not null and played_at < p_at;

    for r in
        select winner, score from public.matches
         where (p1 = p_player or p2 = p_player) and p2 is not null and winner is not null and played_at < p_at
         order by played_at desc limit 10
    loop
        n := n + 1;
        if r.winner = p_player then wins := wins + 1; end if;
        select * into sg from public.ml_score_games(r.score);
        if sg.winner_games is not null then
            g_won := g_won + case when r.winner = p_player then sg.winner_games else sg.loser_games end;
            g_total := g_total + sg.winner_games + sg.loser_games;
        end if;
    end loop;
    form := (wins + 2.5) / (n + 5.0);             -- smoothed towards 50%
    games_share := (g_won + 6.0) / (g_total + 12.0);

    -- Rating change across the last 6 snapshots (the last 5 matches).
    select count(*), max(rating) filter (where rn = 1), max(rating) filter (where rn = cnt)
      into hist, newest, oldest
      from (select rating, row_number() over (order by created_at desc) rn, count(*) over () cnt
              from (select rating, created_at from public.ml_rating_history
                     where player_id = p_player and created_at < p_at
                     order by created_at desc limit 6) h) x;
    momentum := case when hist >= 2 then newest - oldest else 0 end;
end;
$$;


ALTER FUNCTION "public"."ml_player_summary"("p_player" "uuid", "p_at" timestamp with time zone, OUT "matches_played" integer, OUT "last_played" timestamp with time zone, OUT "form" double precision, OUT "games_share" double precision, OUT "momentum" double precision) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."ml_predict"("p_spec" "jsonb", "p_features" "jsonb") RETURNS double precision
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    total double precision := (p_spec ->> 'intercept')::double precision;
    i int; name text; x double precision; p double precision;
begin
    for i in 0 .. jsonb_array_length(p_spec -> 'features') - 1 loop
        name := p_spec -> 'features' ->> i;
        x := (p_features ->> name)::double precision;
        if x is null then return null; end if;
        if (p_spec -> 'logit_features') ? name then
            p := least(greatest(x, 1e-6), 1 - 1e-6);
            x := ln(p / (1 - p));
        end if;
        total := total + (p_spec -> 'weights' ->> i)::double precision
                         * (x - (p_spec -> 'mean' ->> i)::double precision)
                         / (p_spec -> 'scale' ->> i)::double precision;
    end loop;
    return 1.0 / (1.0 + exp(-total));
end;
$$;


ALTER FUNCTION "public"."ml_predict"("p_spec" "jsonb", "p_features" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."ml_record_forecast"("p_challenge" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    c record; a record; b record; m record; f jsonb; v_scope text;
begin
    select * into c from public.challenges where id = p_challenge;
    if c.id is null or c.from_user is null or c.to_user is null then return; end if;
    if exists (select 1 from public.ml_forecasts where challenge_id = c.id and resolved_at is not null) then
        return;  -- already played: the pre-match forecast is frozen
    end if;

    select * into a from public.profiles where id = c.from_user;
    select * into b from public.profiles where id = c.to_user;
    select * into m from public.ml_models where active limit 1;

    v_scope := case
        when m.id is null then 'no_model'
        when a.ntrp is not null and b.ntrp is not null then 'adult_singles'
        when a.ntrp is null and b.ntrp is null then 'junior'
        else 'cross_bracket' end;

    f := public.ml_features(c.from_user, c.to_user, now(), coalesce(m.spec -> 'margin_settings', '{}'::jsonb));

    insert into public.ml_forecasts (challenge_id, model_id, player_a, player_b, scope,
                                     glicko_prob, margin_prob, model_prob, features, forecast_at)
    values (c.id, m.id, c.from_user, c.to_user, v_scope,
            (f ->> 'glicko_prob')::double precision,
            (f ->> 'margin_prob')::double precision,
            case when v_scope = 'adult_singles' then public.ml_predict(m.spec, f) end,
            f, now())
    on conflict (challenge_id) do update set
        model_id = excluded.model_id, scope = excluded.scope,
        glicko_prob = excluded.glicko_prob, margin_prob = excluded.margin_prob,
        model_prob = excluded.model_prob, features = excluded.features, forecast_at = excluded.forecast_at;
end;
$$;


ALTER FUNCTION "public"."ml_record_forecast"("p_challenge" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."ml_score_games"("p_score" "text", OUT "winner_games" integer, OUT "loser_games" integer) RETURNS "record"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO 'public', 'pg_temp'
    AS $_$
declare
    seg text; l int; r int; n int := 0; nsegs int;
    left_sets int := 0; right_sets int := 0; left_games int := 0; right_games int := 0;
    is_mtb boolean;
begin
    if p_score is null or btrim(p_score) = '' then return; end if;
    nsegs := array_length(string_to_array(p_score, ','), 1);
    foreach seg in array string_to_array(p_score, ',') loop
        n := n + 1;
        is_mtb := position('[' in seg) > 0;
        seg := regexp_replace(seg, '\([^)]*\)', '', 'g');          -- drop "(8-6)" tiebreak detail
        seg := regexp_replace(seg, '[\[\]\s]', '', 'g');
        if seg !~ '^\d+-\d+$' then continue; end if;
        l := split_part(seg, '-', 1)::int; r := split_part(seg, '-', 2)::int;
        if l = r then continue; end if;
        if l > r then left_sets := left_sets + 1; else right_sets := right_sets + 1; end if;
        if is_mtb or (n = 3 and nsegs = 3 and greatest(l, r) >= 10) then
            -- match tiebreak = one game, to whoever won it
            if l > r then l := 1; r := 0; else l := 0; r := 1; end if;
        end if;
        left_games := left_games + l; right_games := right_games + r;
    end loop;
    if left_sets = 0 and right_sets = 0 then return; end if;
    if right_sets > left_sets then
        winner_games := right_games; loser_games := left_games;
    else
        winner_games := left_games; loser_games := right_games;
    end if;
end;
$_$;


ALTER FUNCTION "public"."ml_score_games"("p_score" "text", OUT "winner_games" integer, OUT "loser_games" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."nearby_players"("user_lat" double precision, "user_lng" double precision, "radius_miles" double precision DEFAULT 25) RETURNS TABLE("id" "uuid", "display_name" "text", "sport" "text", "rating" integer, "avatar_url" "text", "distance_miles" double precision, "tier" integer, "gender" "text", "ntrp" numeric)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  with me as (
    select not profile_is_minor(date_of_birth, tier, ntrp, is_managing_parent) as is_adult
      from profiles where id = auth.uid()
  )
  select distinct on (p.id)
    p.id,
    p.display_name,
    p.sport,
    p.rating,
    p.avatar_url,
    (ST_Distance(
      ST_SnapToGrid(pl.location::geometry, 0.015)::geography,
      ST_SetSRID(ST_MakePoint(user_lng, user_lat), 4326)::geography
    ) / 1609.344) as distance_miles,
    p.tier,
    p.gender,
    p.ntrp
  from profiles p
  join player_locations pl on pl.user_id = p.id
  cross join me
  where p.id != auth.uid()
    and coalesce(p.is_managing_parent, false) = false
    and not coalesce(p.is_hidden, false)
    and (p.tier is not null or p.ntrp is not null)
    -- Hard bracket wall (Tara cross-bracket isolation rule).
    and case when me.is_adult
             then p.ntrp is not null
                  and not profile_is_minor(p.date_of_birth, p.tier, p.ntrp, p.is_managing_parent)
             else profile_is_minor(p.date_of_birth, p.tier, p.ntrp, p.is_managing_parent)
        end
    and (ST_Distance(
      ST_SnapToGrid(pl.location::geometry, 0.015)::geography,
      ST_SetSRID(ST_MakePoint(user_lng, user_lat), 4326)::geography
    ) / 1609.344) <= radius_miles
  order by p.id, distance_miles asc;
$$;


ALTER FUNCTION "public"."nearby_players"("user_lat" double precision, "user_lng" double precision, "radius_miles" double precision) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."nearest_player"("user_lat" double precision, "user_lng" double precision) RETURNS TABLE("id" "uuid", "display_name" "text", "sport" "text", "rating" integer, "avatar_url" "text", "distance_miles" double precision)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  WITH me AS (
    SELECT ntrp IS NOT NULL AS is_adult
      FROM profiles WHERE id = auth.uid()
  )
  SELECT
    p.id,
    p.display_name,
    p.sport,
    p.rating,
    p.avatar_url,
    (ST_Distance(
      pl.location::geography,
      ST_SetSRID(ST_MakePoint(user_lng, user_lat), 4326)::geography
    ) / 1609.344) AS distance_miles
  FROM profiles p
  JOIN player_locations pl ON pl.user_id = p.id
  CROSS JOIN me
  WHERE p.id != auth.uid()
    AND COALESCE(p.is_managing_parent, false) = false
    AND (p.tier IS NOT NULL OR p.ntrp IS NOT NULL)
    -- Hard bracket wall — was MISSING; without it a DEFINER nearest_player
    -- would surface a cross-bracket player (e.g. a junior nearest an adult).
    AND (p.ntrp IS NOT NULL) = me.is_adult
  ORDER BY distance_miles ASC
  LIMIT 1;
$$;


ALTER FUNCTION "public"."nearest_player"("user_lat" double precision, "user_lng" double precision) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."perform_season_reset"() RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE v_season int;
BEGIN
    v_season := GREATEST(1,
        FLOOR(EXTRACT(EPOCH FROM (NOW() - '2026-03-01'::timestamptz))
              / (4 * 30.44 * 86400))::int + 1
    );

    -- Nothing to reset before the first boundary (Season 2). This also
    -- closes the "wipe everyone today" hole: during Season 1, v_season-1
    -- is 0, which is never in season_history, so the unguarded body would
    -- archive season 0 and soft-reset every player on any call.
    IF v_season <= 1 THEN
        RETURN;
    END IF;

    -- Idempotent boundary: archive+reset for (v_season-1) runs at most
    -- once. Repeated calls (or two clients racing at the boundary) become
    -- no-ops instead of compounding the 0.4/0.6 soft reset. Mid-season
    -- calls are also no-ops because that boundary is already archived.
    IF EXISTS (SELECT 1 FROM season_history WHERE season = v_season - 1) THEN
        RETURN;
    END IF;

    INSERT INTO season_history (season, player_id, final_rating, final_tier)
    SELECT v_season - 1, id, rating, COALESCE(tier, 1)
    FROM profiles WHERE rating IS NOT NULL;

    -- Soft reset: 60% toward 300 so top players still start ahead
    UPDATE profiles
    SET rating = GREATEST(100, ROUND(rating * 0.4 + 300 * 0.6)::int),
        tier   = CASE
            WHEN GREATEST(100, ROUND(rating * 0.4 + 300 * 0.6)::int) < 200 THEN 1
            WHEN GREATEST(100, ROUND(rating * 0.4 + 300 * 0.6)::int) < 300 THEN 2
            WHEN GREATEST(100, ROUND(rating * 0.4 + 300 * 0.6)::int) < 400 THEN 3
            WHEN GREATEST(100, ROUND(rating * 0.4 + 300 * 0.6)::int) < 500 THEN 4
            WHEN GREATEST(100, ROUND(rating * 0.4 + 300 * 0.6)::int) < 600 THEN 5
            ELSE 6 END;
END;
$$;


ALTER FUNCTION "public"."perform_season_reset"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."profile_adult_transition_due"("p_dob" "date", "p_tier" integer, "p_ntrp" numeric, "p_managing" boolean) RETURNS boolean
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  select p_dob is not null and p_tier is not null and p_ntrp is null
     and not coalesce(p_managing, false)
     and not public.profile_is_minor(p_dob, p_tier, p_ntrp, p_managing);
$$;


ALTER FUNCTION "public"."profile_adult_transition_due"("p_dob" "date", "p_tier" integer, "p_ntrp" numeric, "p_managing" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."profile_is_minor"("p_dob" "date", "p_tier" integer, "p_ntrp" numeric, "p_managing" boolean) RETURNS boolean
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  select case
    when p_dob is not null and p_tier is not null and p_ntrp is null
      then p_dob > (public.singles_season_start(current_date) - interval '18 years')::date
    when p_dob is not null
      then p_dob > (current_date - interval '18 years')::date
    else (p_tier is not null and p_ntrp is null and not coalesce(p_managing, false))
  end;
$$;


ALTER FUNCTION "public"."profile_is_minor"("p_dob" "date", "p_tier" integer, "p_ntrp" numeric, "p_managing" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."profiles_age_guard"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
    v_age int;
begin
    if new.date_of_birth is null then
        return new;
    end if;
    if tg_op = 'UPDATE' and new.date_of_birth is not distinct from old.date_of_birth then
        return new;
    end if;

    v_age := date_part('year', age(current_date, new.date_of_birth))::int;

    if new.date_of_birth > current_date or v_age < 7 then
        raise exception 'Players need to be at least 7 to play on Volee.'
            using errcode = 'check_violation';
    end if;

    if v_age >= 18 and exists (
        select 1 from public.family_members fm
         where fm.user_id = new.id and fm.role = 'kid')
    then
        raise exception 'Family members who are 18 or older need their own account.'
            using errcode = 'check_violation';
    end if;

    return new;
end;
$$;


ALTER FUNCTION "public"."profiles_age_guard"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."profiles_protect_client_fields"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
    v_onboarded boolean := old.tier is not null or old.ntrp is not null;
begin
    if current_user not in ('authenticated', 'anon') then
        return new;
    end if;

    -- Birth date: immutable once set; first set may not cross the bracket line.
    if old.date_of_birth is not null then
        new.date_of_birth := old.date_of_birth;
    elsif new.date_of_birth is not null and v_onboarded
          and public.profile_is_minor(new.date_of_birth, new.tier, new.ntrp, new.is_managing_parent)
              is distinct from
              public.profile_is_minor(old.date_of_birth, old.tier, old.ntrp, old.is_managing_parent) then
        new.date_of_birth := old.date_of_birth;
    end if;

    -- DOB-less profiles: tier/ntrp/managing edits may not flip the bracket.
    if new.date_of_birth is null and v_onboarded
       and public.profile_is_minor(null, new.tier, new.ntrp, new.is_managing_parent)
           is distinct from
           public.profile_is_minor(null, old.tier, old.ntrp, old.is_managing_parent) then
        new.tier := old.tier;
        new.ntrp := old.ntrp;
        new.is_managing_parent := old.is_managing_parent;
    end if;

    -- Ratings and moderation counters are server-owned after onboarding.
    if v_onboarded then
        new.rating            := old.rating;
        new.rating_deviation  := old.rating_deviation;
        new.rating_volatility := old.rating_volatility;
        new.no_show_count     := old.no_show_count;
    end if;

    return new;
end;
$$;


ALTER FUNCTION "public"."profiles_protect_client_fields"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."profiles_set_invite_code"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
begin
    if new.invite_code is null then
        new.invite_code := public.generate_invite_code();
    end if;
    return new;
end;
$$;


ALTER FUNCTION "public"."profiles_set_invite_code"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."rate_myself"("p_ntrp" numeric) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."rate_myself"("p_ntrp" numeric) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."report_match_result"("p_challenge_id" "uuid", "p_winner_id" "uuid", "p_score" "text" DEFAULT NULL::"text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    SET "row_security" TO 'off'
    AS $$
DECLARE
    v_from   uuid;
    v_to     uuid;
    v_status text;
    v_by     uuid;
    v_pw     uuid;
    v_ps     text;
    v_uid    uuid := auth.uid();
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'report_match_result: authentication required';
    END IF;

    SELECT from_user, to_user, status, proposed_by, proposed_winner, proposed_score
      INTO v_from, v_to, v_status, v_by, v_pw, v_ps
      FROM challenges WHERE id = p_challenge_id
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Challenge not found: %', p_challenge_id;
    END IF;

    IF v_uid <> v_from AND v_uid <> v_to THEN
        RAISE EXCEPTION 'report_match_result: caller % is not a participant of challenge %',
            v_uid, p_challenge_id;
    END IF;

    IF p_winner_id <> v_from AND p_winner_id <> v_to THEN
        RAISE EXCEPTION 'report_match_result: winner % is not a participant of challenge %',
            p_winner_id, p_challenge_id;
    END IF;

    -- Two-key rule: the other player proposed this exact result, the caller confirms it.
    IF v_status IS DISTINCT FROM 'score_pending'
       OR v_by IS NULL OR v_by = v_uid
       OR p_winner_id IS DISTINCT FROM v_pw
       OR (p_score IS NOT NULL AND p_score IS DISTINCT FROM v_ps) THEN
        RAISE EXCEPTION 'report_match_result: the score must be proposed by your opponent and confirmed as proposed'
            USING ERRCODE = 'check_violation';
    END IF;

    IF EXISTS (SELECT 1 FROM matches WHERE challenge_id = p_challenge_id) THEN
        RAISE EXCEPTION 'report_match_result: this match was already recorded'
            USING ERRCODE = 'unique_violation';
    END IF;

    PERFORM public.report_match_result_impl(p_challenge_id, p_winner_id, p_score);
END;
$$;


ALTER FUNCTION "public"."report_match_result"("p_challenge_id" "uuid", "p_winner_id" "uuid", "p_score" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."report_match_result_impl"("p_challenge_id" "uuid", "p_winner_id" "uuid", "p_score" "text" DEFAULT NULL::"text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    SET "row_security" TO 'off'
    AS $$
DECLARE
    v_challenge      challenges%ROWTYPE;
    v_p1             profiles%ROWTYPE;
    v_p2             profiles%ROWTYPE;
    v_winner         profiles%ROWTYPE;
    v_loser          profiles%ROWTYPE;
    v_is_ranked      BOOLEAN;
    v_winner_glicko  RECORD;
    v_loser_glicko   RECORD;
    v_winner_rating_new INT;
    v_loser_rating_new  INT;
    v_winner_tier_new   INT;
    v_winner_ntrp_new   NUMERIC(2,1);
    v_loser_tier_new    INT;
    v_loser_ntrp_new    NUMERIC(2,1);
    v_p1_pos_before  INT;
    v_p2_pos_before  INT;
    v_p1_pos_after   INT;
    v_p2_pos_after   INT;
BEGIN
    SELECT * INTO v_challenge FROM challenges WHERE id = p_challenge_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Challenge not found: %', p_challenge_id; END IF;

    v_is_ranked := COALESCE(v_challenge.is_ranked, true);

    SELECT * INTO v_p1 FROM profiles WHERE id = v_challenge.from_user;
    SELECT * INTO v_p2 FROM profiles WHERE id = v_challenge.to_user;

    SELECT pos INTO v_p1_pos_before FROM (
        SELECT id, ROW_NUMBER() OVER (ORDER BY COALESCE(rating,100) DESC, id ASC) AS pos
          FROM profiles
         WHERE LOWER(COALESCE(city,'')) = LOWER(COALESCE(v_p1.city,''))
           AND COALESCE(gender,'')      = COALESCE(v_p1.gender,'')
           AND (
                (v_p1.ntrp IS NOT NULL AND ntrp = v_p1.ntrp)
             OR (v_p1.ntrp IS NULL AND ntrp IS NULL AND COALESCE(tier,1) = COALESCE(v_p1.tier,1))
           )
           -- Yellow-ball age-group bucket. Non-yellow tiers don't bucket
           -- by age; yellow tiers MUST match the player's derived age
           -- group on both sides of the comparison.
           AND (
                COALESCE(v_p1.tier, 1) NOT IN (5, 6)
             OR public.yellow_age_group(date_of_birth)
                  IS NOT DISTINCT FROM
                public.yellow_age_group(v_p1.date_of_birth)
           )
    ) t WHERE id = v_p1.id;

    SELECT pos INTO v_p2_pos_before FROM (
        SELECT id, ROW_NUMBER() OVER (ORDER BY COALESCE(rating,100) DESC, id ASC) AS pos
          FROM profiles
         WHERE LOWER(COALESCE(city,'')) = LOWER(COALESCE(v_p2.city,''))
           AND COALESCE(gender,'')      = COALESCE(v_p2.gender,'')
           AND (
                (v_p2.ntrp IS NOT NULL AND ntrp = v_p2.ntrp)
             OR (v_p2.ntrp IS NULL AND ntrp IS NULL AND COALESCE(tier,1) = COALESCE(v_p2.tier,1))
           )
           AND (
                COALESCE(v_p2.tier, 1) NOT IN (5, 6)
             OR public.yellow_age_group(date_of_birth)
                  IS NOT DISTINCT FROM
                public.yellow_age_group(v_p2.date_of_birth)
           )
    ) t WHERE id = v_p2.id;

    IF p_winner_id = v_p1.id THEN
        v_winner := v_p1; v_loser := v_p2;
    ELSE
        v_winner := v_p2; v_loser := v_p1;
    END IF;

    IF v_is_ranked THEN
        SELECT * INTO v_winner_glicko
          FROM public.glicko2_update_after_period(
            COALESCE(v_winner.rating, 100)::numeric,
            v_winner.rating_deviation,
            v_winner.rating_volatility,
            jsonb_build_array(jsonb_build_object(
                'rating', COALESCE(v_loser.rating, 100),
                'rd',     v_loser.rating_deviation,
                'score',  1
            ))
          );

        SELECT * INTO v_loser_glicko
          FROM public.glicko2_update_after_period(
            COALESCE(v_loser.rating, 100)::numeric,
            v_loser.rating_deviation,
            v_loser.rating_volatility,
            jsonb_build_array(jsonb_build_object(
                'rating', COALESCE(v_winner.rating, 100),
                'rd',     v_winner.rating_deviation,
                'score',  0
            ))
          );

        v_winner_rating_new := GREATEST(100, LEAST(700, ROUND(v_winner_glicko.new_rating)::int));
        v_loser_rating_new  := GREATEST(100, LEAST(700, ROUND(v_loser_glicko.new_rating)::int));

        -- Bucket recomputation (Tara 2026-05-18 fix):
        --
        -- Juniors: tier follows internal rating (Volee tier system).
        -- Adults: NTRP is STICKY. It reflects the user's real USTA
        --   rating - we never derive it from match results. Previous
        --   logic recomputed NTRP from the new Glicko-2 rating, which
        --   caused a 3.5 player who climbed past 400 to silently flip
        --   to 4.0 even though their USTA bucket hadn't changed.
        --   Adults change their own NTRP via Settings (deferred to
        --   the next season).
        IF v_winner.ntrp IS NULL THEN
            v_winner_tier_new := CASE
                WHEN v_winner_rating_new < 200 THEN 1
                WHEN v_winner_rating_new < 300 THEN 2
                WHEN v_winner_rating_new < 400 THEN 3
                WHEN v_winner_rating_new < 500 THEN 4
                WHEN v_winner_rating_new < 600 THEN 5
                ELSE 6 END;
            v_winner_ntrp_new := NULL;
        ELSE
            v_winner_tier_new := NULL;
            v_winner_ntrp_new := v_winner.ntrp;  -- preserve USTA bucket
        END IF;

        IF v_loser.ntrp IS NULL THEN
            v_loser_tier_new := CASE
                WHEN v_loser_rating_new < 200 THEN 1
                WHEN v_loser_rating_new < 300 THEN 2
                WHEN v_loser_rating_new < 400 THEN 3
                WHEN v_loser_rating_new < 500 THEN 4
                WHEN v_loser_rating_new < 600 THEN 5
                ELSE 6 END;
            v_loser_ntrp_new := NULL;
        ELSE
            v_loser_tier_new := NULL;
            v_loser_ntrp_new := v_loser.ntrp;  -- preserve USTA bucket
        END IF;

        UPDATE profiles SET
            rating               = v_winner_rating_new,
            rating_deviation     = v_winner_glicko.new_rd,
            rating_volatility    = v_winner_glicko.new_vol,
            tier                 = v_winner_tier_new,
            ntrp                 = v_winner_ntrp_new,
            last_ranked_match_at = NOW()
         WHERE id = v_winner.id;

        UPDATE profiles SET
            rating               = v_loser_rating_new,
            rating_deviation     = v_loser_glicko.new_rd,
            rating_volatility    = v_loser_glicko.new_vol,
            tier                 = v_loser_tier_new,
            ntrp                 = v_loser_ntrp_new,
            last_ranked_match_at = NOW()
         WHERE id = v_loser.id;

        v_winner.rating := v_winner_rating_new;
        v_winner.tier   := v_winner_tier_new;
        v_winner.ntrp   := v_winner_ntrp_new;
        v_loser.rating  := v_loser_rating_new;
        v_loser.tier    := v_loser_tier_new;
        v_loser.ntrp    := v_loser_ntrp_new;
        IF p_winner_id = v_p1.id THEN
            v_p1 := v_winner; v_p2 := v_loser;
        ELSE
            v_p1 := v_loser;  v_p2 := v_winner;
        END IF;
    END IF;

    SELECT pos INTO v_p1_pos_after FROM (
        SELECT id, ROW_NUMBER() OVER (ORDER BY COALESCE(rating,100) DESC, id ASC) AS pos
          FROM profiles
         WHERE LOWER(COALESCE(city,'')) = LOWER(COALESCE(v_p1.city,''))
           AND COALESCE(gender,'')      = COALESCE(v_p1.gender,'')
           AND (
                (v_p1.ntrp IS NOT NULL AND ntrp = v_p1.ntrp)
             OR (v_p1.ntrp IS NULL AND ntrp IS NULL AND COALESCE(tier,1) = COALESCE(v_p1.tier,1))
           )
           AND (
                COALESCE(v_p1.tier, 1) NOT IN (5, 6)
             OR public.yellow_age_group(date_of_birth)
                  IS NOT DISTINCT FROM
                public.yellow_age_group(v_p1.date_of_birth)
           )
    ) t WHERE id = v_p1.id;

    SELECT pos INTO v_p2_pos_after FROM (
        SELECT id, ROW_NUMBER() OVER (ORDER BY COALESCE(rating,100) DESC, id ASC) AS pos
          FROM profiles
         WHERE LOWER(COALESCE(city,'')) = LOWER(COALESCE(v_p2.city,''))
           AND COALESCE(gender,'')      = COALESCE(v_p2.gender,'')
           AND (
                (v_p2.ntrp IS NOT NULL AND ntrp = v_p2.ntrp)
             OR (v_p2.ntrp IS NULL AND ntrp IS NULL AND COALESCE(tier,1) = COALESCE(v_p2.tier,1))
           )
           AND (
                COALESCE(v_p2.tier, 1) NOT IN (5, 6)
             OR public.yellow_age_group(date_of_birth)
                  IS NOT DISTINCT FROM
                public.yellow_age_group(v_p2.date_of_birth)
           )
    ) t WHERE id = v_p2.id;

    UPDATE challenges
       SET status          = 'completed',
           proposed_score  = p_score,
           proposed_winner = p_winner_id
     WHERE id = p_challenge_id;

    INSERT INTO matches (
        challenge_id, p1, p2, winner, reported_by, score, played_at,
        p1_rank_before, p1_rank_after,
        p2_rank_before, p2_rank_after,
        sport
    ) VALUES (
        p_challenge_id,
        v_challenge.from_user,
        v_challenge.to_user,
        p_winner_id,
        p_winner_id,
        p_score,
        NOW(),
        v_p1_pos_before, v_p1_pos_after,
        v_p2_pos_before, v_p2_pos_after,
        COALESCE(v_challenge.sport, 'tennis')
    );
END;
$$;


ALTER FUNCTION "public"."report_match_result_impl"("p_challenge_id" "uuid", "p_winner_id" "uuid", "p_score" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."rls_auto_enable"() RETURNS "event_trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog'
    AS $$
DECLARE
  cmd record;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
     IF cmd.schema_name IS NOT NULL AND cmd.schema_name IN ('public') AND cmd.schema_name NOT IN ('pg_catalog','information_schema') AND cmd.schema_name NOT LIKE 'pg_toast%' AND cmd.schema_name NOT LIKE 'pg_temp%' THEN
      BEGIN
        EXECUTE format('alter table if exists %s enable row level security', cmd.object_identity);
        RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      EXCEPTION
        WHEN OTHERS THEN
          RAISE LOG 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
      END;
     ELSE
        RAISE LOG 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
     END IF;
  END LOOP;
END;
$$;


ALTER FUNCTION "public"."rls_auto_enable"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."same_bracket_as_me"("target" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  with m as (
    select public.profile_is_minor(date_of_birth, tier, ntrp, is_managing_parent) as is_minor
      from public.profiles where id = auth.uid()
  ),
  t as (
    select public.profile_is_minor(date_of_birth, tier, ntrp, is_managing_parent) as is_minor,
           coalesce(is_hidden, false) as hidden
      from public.profiles where id = target
  )
  select public.app_is_admin()
      or ((select is_minor from m) = (select is_minor from t)
          and not (select hidden from t));
$$;


ALTER FUNCTION "public"."same_bracket_as_me"("target" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."shares_family_with_me"("target" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select exists (
    select 1
    from public.family_members fm_me
    join public.family_members fm_t on fm_t.family_id = fm_me.family_id
    where fm_me.user_id = auth.uid()
      and fm_t.user_id = target
  );
$$;


ALTER FUNCTION "public"."shares_family_with_me"("target" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."singles_season_start"("d" "date" DEFAULT CURRENT_DATE) RETURNS "date"
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  select coalesce(
    (select s.starts_on from public.singles_seasons s where s.starts_on <= d order by s.starts_on desc limit 1),
    ('2026-03-01'::date + make_interval(months =>
        (floor(((extract(year from age(d, '2026-03-01'::date)) * 12
               + extract(month from age(d, '2026-03-01'::date))) / 4.0)) * 4)::int))::date);
$$;


ALTER FUNCTION "public"."singles_season_start"("d" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."upsert_my_location"("lat" double precision, "lon" double precision) RETURNS "void"
    LANGUAGE "sql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  insert into public.player_locations (user_id, location, updated_at)
  values (
    auth.uid(),
    st_setsrid(st_makepoint(lon, lat), 4326)::geography,
    now()
  )
  on conflict (user_id)
  do update set
    location = excluded.location,
    updated_at = now();
$$;


ALTER FUNCTION "public"."upsert_my_location"("lat" double precision, "lon" double precision) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."upsert_player_location"("user_lat" double precision, "user_lng" double precision) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  insert into player_locations (user_id, location, updated_at)
  values (
    auth.uid(),
    ST_SetSRID(ST_MakePoint(user_lng, user_lat), 4326)::geography,
    now()
  )
  on conflict (user_id) do update
  set location = excluded.location, updated_at = now();
end;
$$;


ALTER FUNCTION "public"."upsert_player_location"("user_lat" double precision, "user_lng" double precision) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."username_available"("p_username" "public"."citext") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  SELECT NOT EXISTS (
    SELECT 1 FROM public.profiles WHERE username = p_username
  );
$$;


ALTER FUNCTION "public"."username_available"("p_username" "public"."citext") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."yellow_age_group"("p_dob" "date") RETURNS "text"
    LANGUAGE "sql" STABLE
    SET "search_path" TO 'public'
    AS $$
  SELECT CASE
    WHEN p_dob IS NULL                                            THEN NULL
    WHEN AGE(CURRENT_DATE, p_dob) < INTERVAL '12 years'           THEN '12U'
    WHEN AGE(CURRENT_DATE, p_dob) < INTERVAL '14 years'           THEN '14U'
    WHEN AGE(CURRENT_DATE, p_dob) < INTERVAL '16 years'           THEN '16U'
    WHEN AGE(CURRENT_DATE, p_dob) < INTERVAL '18 years'           THEN '18U'
    ELSE NULL  -- 18+ adult, no yellow age group
  END;
$$;


ALTER FUNCTION "public"."yellow_age_group"("p_dob" "date") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."yellow_age_group"("p_dob" "date") IS 'Maps DOB to USTA-style age group for yellow-ball (T5/T6) ladder bucketing. Returns 12U/14U/16U/18U for juniors, NULL for adults or unknown DOB. Tara 2026-05-14.';



CREATE TABLE IF NOT EXISTS "public"."admin_actions" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "admin_id" "uuid",
    "action" "text" NOT NULL,
    "target" "text",
    "detail" "jsonb" DEFAULT '{}'::"jsonb" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."admin_actions" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."admin_suspensions" (
    "player_id" "uuid" NOT NULL,
    "reason" "text",
    "was_hidden" boolean DEFAULT false NOT NULL,
    "by_admin" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."admin_suspensions" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."app_admins" (
    "user_id" "uuid" NOT NULL,
    "note" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."app_admins" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."app_settings" (
    "key" "text" NOT NULL,
    "value" "text" DEFAULT ''::"text" NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."app_settings" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."blocks" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "blocker_id" "uuid" NOT NULL,
    "blocked_id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "blocks_check" CHECK (("blocker_id" <> "blocked_id"))
);


ALTER TABLE "public"."blocks" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."challenges" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "from_user" "uuid" NOT NULL,
    "to_user" "uuid",
    "sport" "text" NOT NULL,
    "message" "text",
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "scheduled_for" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "location_name" "text",
    "location_lat" double precision,
    "location_lng" double precision,
    "counter_offer_date" timestamp with time zone,
    "counter_offer_message" "text",
    "match_format" "text",
    "challenge_type" "text" DEFAULT 'direct'::"text",
    "range_miles" double precision,
    "city" "text",
    "is_ranked" boolean DEFAULT true,
    "guest_fee" "text",
    "balls_provided" "text",
    "court_info" "text",
    "advice" "text",
    "proposed_score" "text",
    "proposed_winner" "uuid",
    "proposed_by" "uuid",
    "counter_offer_location" "text",
    "cancelled_by" "uuid",
    "counter_offer_by" "uuid",
    "counter_offer_location_lat" double precision,
    "counter_offer_location_lng" double precision,
    "score_disputed_at" timestamp with time zone,
    "rating_window" integer,
    "scheduled_for_end" timestamp with time zone,
    "score_proposed_at" timestamp with time zone,
    "no_show_counted" boolean DEFAULT false NOT NULL,
    CONSTRAINT "challenges_rating_window_check" CHECK ((("rating_window" IS NULL) OR ("rating_window" > 0))),
    CONSTRAINT "challenges_sport_check" CHECK (("sport" = ANY (ARRAY['pickleball'::"text", 'tennis'::"text"]))),
    CONSTRAINT "challenges_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'accepted'::"text", 'declined'::"text", 'completed'::"text", 'counter_offered'::"text", 'cancelled'::"text", 'score_pending'::"text", 'no_show'::"text"])))
);


ALTER TABLE "public"."challenges" OWNER TO "postgres";


COMMENT ON COLUMN "public"."challenges"."rating_window" IS 'Open challenge visibility: when set, the post is hidden from players whose V-rating differs from the poster''s by more than this many points. NULL = no restriction.';



COMMENT ON COLUMN "public"."challenges"."scheduled_for_end" IS 'Open-challenge time range upper bound. NULL means scheduled_for is a single point in time.';



CREATE TABLE IF NOT EXISTS "public"."doubles_admin_alerts" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "kind" "text" NOT NULL,
    "subject_player_id" "uuid",
    "season_id" "uuid",
    "detail" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "acknowledged_at" timestamp with time zone,
    CONSTRAINT "doubles_admin_alerts_kind_check" CHECK (("kind" = 'sandbagger_review'::"text"))
);


ALTER TABLE "public"."doubles_admin_alerts" OWNER TO "postgres";


COMMENT ON TABLE "public"."doubles_admin_alerts" IS 'Things a human must look at. sandbagger_review fires at five weighted flags in a season (REQ-SB2). Intended recipient: John, 563-552-9196 -- no SMS sender exists yet, so read this table.';



CREATE TABLE IF NOT EXISTS "public"."doubles_challenges" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "ladder_id" "uuid" NOT NULL,
    "challenger_team_id" "uuid" NOT NULL,
    "challenged_team_id" "uuid" NOT NULL,
    "match_kind" "text" DEFAULT 'competitive'::"text" NOT NULL,
    "state" "text" DEFAULT 'sent'::"text" NOT NULL,
    "message" "text",
    "scheduled_for" timestamp with time zone,
    "location_name" "text",
    "location_lat" double precision,
    "location_lng" double precision,
    "created_by" "uuid" NOT NULL,
    "responded_by" "uuid",
    "expires_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "responded_at" timestamp with time zone,
    "challenger_players" "uuid"[],
    "challenged_players" "uuid"[],
    CONSTRAINT "doubles_challenges_distinct_teams" CHECK (("challenger_team_id" <> "challenged_team_id")),
    CONSTRAINT "doubles_challenges_match_kind_check" CHECK (("match_kind" = ANY (ARRAY['competitive'::"text", 'flex'::"text"]))),
    CONSTRAINT "doubles_challenges_state_check" CHECK (("state" = ANY (ARRAY['sent'::"text", 'accepted'::"text", 'declined'::"text", 'expired'::"text", 'scheduled'::"text", 'played'::"text", 'reported'::"text", 'confirmed'::"text", 'cancelled'::"text"])))
);


ALTER TABLE "public"."doubles_challenges" OWNER TO "postgres";


COMMENT ON TABLE "public"."doubles_challenges" IS 'Team-vs-team challenge (REQ-C1..C4). match_kind picks competitive (scored, ranked) vs flex (unscored, no standings impact).';



COMMENT ON COLUMN "public"."doubles_challenges"."challenger_players" IS 'REQ-C3: the two players the challenging side is fielding. NULL on a 2-player team, where there is no choice to make.';



COMMENT ON COLUMN "public"."doubles_challenges"."challenged_players" IS 'REQ-C3: the two players the challenged side is fielding.';



CREATE TABLE IF NOT EXISTS "public"."doubles_flex_challenges" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "from_player" "uuid" NOT NULL,
    "to_player" "uuid" NOT NULL,
    "from_partner" "uuid",
    "to_partner" "uuid",
    "bracket" "text" NOT NULL,
    "scheduled_for" timestamp with time zone,
    "duration_minutes" integer,
    "location_name" "text",
    "location_lat" double precision,
    "location_lng" double precision,
    "message" "text",
    "state" "text" DEFAULT 'sent'::"text" NOT NULL,
    "is_mixed" boolean DEFAULT false NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "responded_at" timestamp with time zone,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "doubles_flex_challenges_bracket_check" CHECK (("bracket" = ANY (ARRAY['adult'::"text", 'junior'::"text"]))),
    CONSTRAINT "doubles_flex_challenges_duration_minutes_check" CHECK ((("duration_minutes" IS NULL) OR (("duration_minutes" >= 15) AND ("duration_minutes" <= 480)))),
    CONSTRAINT "doubles_flex_challenges_not_self" CHECK (("from_player" <> "to_player")),
    CONSTRAINT "doubles_flex_challenges_state_check" CHECK (("state" = ANY (ARRAY['sent'::"text", 'accepted'::"text", 'declined'::"text", 'expired'::"text", 'cancelled'::"text"])))
);


ALTER TABLE "public"."doubles_flex_challenges" OWNER TO "postgres";


COMMENT ON TABLE "public"."doubles_flex_challenges" IS 'REQ-FC1: player-to-player Flex challenge. No skill band, no ladder or team requirement (REQ-FP4/FP2); partners are chosen after acceptance and may change.';



CREATE TABLE IF NOT EXISTS "public"."doubles_flex_prefs" (
    "player_id" "uuid" NOT NULL,
    "alerts_on" boolean DEFAULT true NOT NULL,
    "levels" numeric[],
    "match_types" "text"[],
    "radius_miles" integer,
    "days" integer[],
    "dayparts" "text"[],
    "tz" "text" DEFAULT 'America/New_York'::"text" NOT NULL,
    "track" "text",
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "doubles_flex_prefs_dayparts_check" CHECK ((("dayparts" IS NULL) OR ("dayparts" <@ ARRAY['morning'::"text", 'afternoon'::"text", 'evening'::"text"]))),
    CONSTRAINT "doubles_flex_prefs_days_check" CHECK ((("days" IS NULL) OR ("days" <@ ARRAY[0, 1, 2, 3, 4, 5, 6]))),
    CONSTRAINT "doubles_flex_prefs_levels_check" CHECK ((("levels" IS NULL) OR ("levels" <@ ARRAY[2.0, 2.5, 3.0, 3.5, 4.0, 4.5, 5.0]))),
    CONSTRAINT "doubles_flex_prefs_match_types_check" CHECK ((("match_types" IS NULL) OR ("match_types" <@ ARRAY['Mens'::"text", 'Womens'::"text", 'Mixed'::"text"]))),
    CONSTRAINT "doubles_flex_prefs_radius_miles_check" CHECK ((("radius_miles" IS NULL) OR (("radius_miles" >= 1) AND ("radius_miles" <= 500)))),
    CONSTRAINT "doubles_flex_prefs_track_check" CHECK ((("track" IS NULL) OR ("track" = ANY (ARRAY['competitive'::"text", 'flex'::"text", 'both'::"text"]))))
);


ALTER TABLE "public"."doubles_flex_prefs" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."doubles_flex_responses" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "request_id" "uuid" NOT NULL,
    "responder_id" "uuid" NOT NULL,
    "partner_id" "uuid",
    "state" "text" DEFAULT 'interested'::"text" NOT NULL,
    "no_show" boolean DEFAULT false NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "responded_at" timestamp with time zone,
    CONSTRAINT "doubles_flex_responses_partner_not_self" CHECK ((("partner_id" IS NULL) OR ("partner_id" <> "responder_id"))),
    CONSTRAINT "doubles_flex_responses_state_check" CHECK (("state" = ANY (ARRAY['interested'::"text", 'accepted'::"text", 'declined'::"text", 'withdrawn'::"text"])))
);


ALTER TABLE "public"."doubles_flex_responses" OWNER TO "postgres";


COMMENT ON TABLE "public"."doubles_flex_responses" IS 'REQ-OM3: players offering to fill the other side. First accepted response fills the request unless approval_mode = manual.';



CREATE TABLE IF NOT EXISTS "public"."doubles_ladders" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "season_id" "uuid" NOT NULL,
    "bracket" "text" DEFAULT 'adult'::"text" NOT NULL,
    "gender" "text" NOT NULL,
    "age_group" "text",
    "skill_band" numeric(2,1),
    "region" "text" NOT NULL,
    "state" "text" DEFAULT 'forming'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "doubles_ladders_age_group_check" CHECK ((("age_group" IS NULL) OR ("age_group" = ANY (ARRAY['12U'::"text", '14U'::"text", '16U'::"text", '18U'::"text"])))),
    CONSTRAINT "doubles_ladders_bracket_check" CHECK (("bracket" = ANY (ARRAY['adult'::"text", 'junior'::"text"]))),
    CONSTRAINT "doubles_ladders_bracket_shape" CHECK (((("bracket" = 'adult'::"text") AND ("gender" = ANY (ARRAY['Mens'::"text", 'Womens'::"text"])) AND ("age_group" IS NULL)) OR (("bracket" = 'junior'::"text") AND ("gender" = ANY (ARRAY['Boys'::"text", 'Girls'::"text"])) AND ("age_group" IS NOT NULL)))),
    CONSTRAINT "doubles_ladders_gender_check" CHECK (("gender" = ANY (ARRAY['Mens'::"text", 'Womens'::"text", 'Boys'::"text", 'Girls'::"text"]))),
    CONSTRAINT "doubles_ladders_skill_band_check" CHECK ((("skill_band" IS NULL) OR (("skill_band" >= 1.5) AND ("skill_band" <= 7.0)))),
    CONSTRAINT "doubles_ladders_state_check" CHECK (("state" = ANY (ARRAY['forming'::"text", 'open'::"text", 'active'::"text", 'closed'::"text"])))
);


ALTER TABLE "public"."doubles_ladders" OWNER TO "postgres";


COMMENT ON TABLE "public"."doubles_ladders" IS 'One competitive division = (season, bracket, gender, age_group, skill_band, region). Adding junior ladders is an INSERT, not a schema change.';



CREATE TABLE IF NOT EXISTS "public"."doubles_match_ratings" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "rater_id" "uuid" NOT NULL,
    "match_id" "uuid",
    "flex_request_id" "uuid",
    "about_player_id" "uuid",
    "stars" smallint NOT NULL,
    "tags" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    "comment" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "doubles_match_ratings_comment_check" CHECK ((("comment" IS NULL) OR ("length"("comment") <= 500))),
    CONSTRAINT "doubles_match_ratings_one_occasion" CHECK ((((("match_id" IS NOT NULL))::integer + (("flex_request_id" IS NOT NULL))::integer) = 1)),
    CONSTRAINT "doubles_match_ratings_stars_check" CHECK ((("stars" >= 1) AND ("stars" <= 5))),
    CONSTRAINT "doubles_match_ratings_tags_known" CHECK (("tags" <@ ARRAY['good_level'::"text", 'close_match'::"text", 'easy_to_arrange'::"text", 'great_court'::"text", 'started_late'::"text", 'mismatched_level'::"text", 'court_problem'::"text"]))
);


ALTER TABLE "public"."doubles_match_ratings" OWNER TO "postgres";


COMMENT ON TABLE "public"."doubles_match_ratings" IS 'REQ-F1 Rate My Match: post-match feedback on the OCCASION, never on a player. about_player_id is the REQ-F2 hook and is always NULL in v1. Private to the rater by RLS.';



CREATE OR REPLACE VIEW "public"."doubles_match_rating_summary" AS
 SELECT
        CASE
            WHEN ("match_id" IS NOT NULL) THEN 'competitive'::"text"
            ELSE 'flex'::"text"
        END AS "kind",
    "date_trunc"('week'::"text", "created_at") AS "week",
    "count"(*) AS "ratings",
    "round"("avg"("stars"), 2) AS "avg_stars",
    "count"(*) FILTER (WHERE ("stars" <= 2)) AS "poor",
    "count"(*) FILTER (WHERE ('mismatched_level'::"text" = ANY ("tags"))) AS "mismatched_level",
    "count"(*) FILTER (WHERE ('started_late'::"text" = ANY ("tags"))) AS "started_late",
    "count"(*) FILTER (WHERE ('court_problem'::"text" = ANY ("tags"))) AS "court_problem",
    "count"(*) FILTER (WHERE ("comment" IS NOT NULL)) AS "with_comment"
   FROM "public"."doubles_match_ratings"
  WHERE ("about_player_id" IS NULL)
  GROUP BY
        CASE
            WHEN ("match_id" IS NOT NULL) THEN 'competitive'::"text"
            ELSE 'flex'::"text"
        END, ("date_trunc"('week'::"text", "created_at"));


ALTER VIEW "public"."doubles_match_rating_summary" OWNER TO "postgres";


COMMENT ON VIEW "public"."doubles_match_rating_summary" IS 'REQ-F1 operator view. Not granted to authenticated -- player-visible aggregates would be REQ-F2 by the back door.';



CREATE TABLE IF NOT EXISTS "public"."doubles_match_sets" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "match_id" "uuid" NOT NULL,
    "set_number" smallint NOT NULL,
    "challenger_games" smallint NOT NULL,
    "challenged_games" smallint NOT NULL,
    "challenger_tiebreak" smallint,
    "challenged_tiebreak" smallint,
    "is_match_tiebreak" boolean DEFAULT false NOT NULL,
    CONSTRAINT "doubles_match_sets_challenged_games_check" CHECK (("challenged_games" >= 0)),
    CONSTRAINT "doubles_match_sets_challenged_tiebreak_check" CHECK ((("challenged_tiebreak" IS NULL) OR ("challenged_tiebreak" >= 0))),
    CONSTRAINT "doubles_match_sets_challenger_games_check" CHECK (("challenger_games" >= 0)),
    CONSTRAINT "doubles_match_sets_challenger_tiebreak_check" CHECK ((("challenger_tiebreak" IS NULL) OR ("challenger_tiebreak" >= 0))),
    CONSTRAINT "doubles_match_sets_no_tie" CHECK (("challenger_games" <> "challenged_games")),
    CONSTRAINT "doubles_match_sets_set_number_check" CHECK ((("set_number" >= 1) AND ("set_number" <= 3))),
    CONSTRAINT "doubles_match_sets_tiebreak_is_third" CHECK ((("is_match_tiebreak" = false) OR ("set_number" = 3))),
    CONSTRAINT "doubles_match_sets_tiebreak_pair" CHECK (((("challenger_tiebreak" IS NULL) AND ("challenged_tiebreak" IS NULL)) OR (("challenger_tiebreak" IS NOT NULL) AND ("challenged_tiebreak" IS NOT NULL))))
);


ALTER TABLE "public"."doubles_match_sets" OWNER TO "postgres";


COMMENT ON TABLE "public"."doubles_match_sets" IS 'One row per set (REQ-M3). Set 3 with is_match_tiebreak=true holds 10-point match-tiebreak POINTS in the games columns (REQ-M1).';



CREATE TABLE IF NOT EXISTS "public"."doubles_matches" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "challenge_id" "uuid" NOT NULL,
    "ladder_id" "uuid" NOT NULL,
    "winner_team_id" "uuid",
    "status" "text" DEFAULT 'pending_confirm'::"text" NOT NULL,
    "default_reason" "text",
    "defaulting_team_id" "uuid",
    "played_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "reported_by" "uuid",
    "reported_at" timestamp with time zone,
    "confirmed_by" "uuid",
    "confirmed_at" timestamp with time zone,
    "disputed_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "doubles_matches_default_reason_check" CHECK ((("default_reason" IS NULL) OR ("default_reason" = ANY (ARRAY['no_show'::"text", 'withdrawal'::"text"])))),
    CONSTRAINT "doubles_matches_default_shape" CHECK (((("default_reason" IS NULL) AND ("defaulting_team_id" IS NULL)) OR (("default_reason" IS NOT NULL) AND ("defaulting_team_id" IS NOT NULL)))),
    CONSTRAINT "doubles_matches_status_check" CHECK (("status" = ANY (ARRAY['pending_confirm'::"text", 'confirmed'::"text", 'disputed'::"text", 'void'::"text"])))
);


ALTER TABLE "public"."doubles_matches" OWNER TO "postgres";


COMMENT ON TABLE "public"."doubles_matches" IS 'Result of a played doubles challenge. Defaults (REQ-M2) record a win/loss with no set rows, so they cannot skew the games tiebreakers (PRD Q6 unresolved).';



CREATE TABLE IF NOT EXISTS "public"."doubles_notifications" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "recipient_id" "uuid" NOT NULL,
    "kind" "text" NOT NULL,
    "title" "text" NOT NULL,
    "body" "text" NOT NULL,
    "payload" "jsonb" DEFAULT '{}'::"jsonb" NOT NULL,
    "is_broadcast" boolean DEFAULT false NOT NULL,
    "read_at" timestamp with time zone,
    "sent_at" timestamp with time zone,
    "failed_at" timestamp with time zone,
    "attempts" integer DEFAULT 0 NOT NULL,
    "last_error" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "doubles_notifications_kind_check" CHECK (("kind" = ANY (ARRAY['partner_invite'::"text", 'partner_accepted'::"text", 'partner_declined'::"text", 'team_confirmed'::"text", 'team_dissolved'::"text", 'invite_expired'::"text", 'challenge_received'::"text", 'challenge_accepted'::"text", 'challenge_declined'::"text", 'score_reported'::"text", 'score_confirmed'::"text", 'score_disputed'::"text", 'flex_request'::"text", 'flex_response'::"text", 'flex_filled'::"text", 'season_reg_open'::"text", 'season_reg_midpoint'::"text", 'season_reg_closing'::"text", 'season_reg_closed'::"text", 'invite_claimed'::"text", 'family_kid_turning_18'::"text", 'family_transfer'::"text", 'team_inactive'::"text", 'announcement'::"text"])))
);


ALTER TABLE "public"."doubles_notifications" OWNER TO "postgres";


COMMENT ON TABLE "public"."doubles_notifications" IS 'Outbox for doubles notifications. pg_net is unavailable so triggers cannot call send-push directly; a sender drains this. The app also reads it for in-app banners, which work without any deployment.';



CREATE TABLE IF NOT EXISTS "public"."doubles_sandbag_flags" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "match_id" "uuid" NOT NULL,
    "season_id" "uuid" NOT NULL,
    "flagger_id" "uuid" NOT NULL,
    "flagged_player_id" "uuid" NOT NULL,
    "reason" "text",
    "weight" smallint DEFAULT 1 NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "doubles_sandbag_flags_reason_check" CHECK ((("reason" IS NULL) OR ("char_length"("reason") <= 300))),
    CONSTRAINT "doubles_sandbag_flags_weight_check" CHECK (("weight" = ANY (ARRAY[0, 1])))
);


ALTER TABLE "public"."doubles_sandbag_flags" OWNER TO "postgres";


COMMENT ON TABLE "public"."doubles_sandbag_flags" IS 'REQ-SB1/SB2: suspected-sandbagger flags, one per (match, flagger, flagged). Admin-only read (SB4).';



CREATE TABLE IF NOT EXISTS "public"."doubles_seasons" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "name" "text" NOT NULL,
    "bracket" "text" DEFAULT 'adult'::"text" NOT NULL,
    "registration_opens_on" "date" NOT NULL,
    "registration_closes_on" "date" NOT NULL,
    "late_registration_ends_on" "date" NOT NULL,
    "starts_on" "date" NOT NULL,
    "ends_on" "date" NOT NULL,
    "state" "text" DEFAULT 'registration_open'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "lifecycle_managed" boolean DEFAULT false NOT NULL,
    "closed_at" timestamp with time zone,
    CONSTRAINT "doubles_seasons_bracket_check" CHECK (("bracket" = ANY (ARRAY['adult'::"text", 'junior'::"text"]))),
    CONSTRAINT "doubles_seasons_state_check" CHECK (("state" = ANY (ARRAY['upcoming'::"text", 'registration_open'::"text", 'late_registration'::"text", 'active'::"text", 'closed'::"text", 'archived'::"text"]))),
    CONSTRAINT "doubles_seasons_window_ordered" CHECK ((("registration_opens_on" < "registration_closes_on") AND ("registration_closes_on" <= "starts_on") AND ("starts_on" <= "late_registration_ends_on") AND ("late_registration_ends_on" <= "ends_on") AND ("starts_on" < "ends_on")))
);


ALTER TABLE "public"."doubles_seasons" OWNER TO "postgres";


COMMENT ON TABLE "public"."doubles_seasons" IS 'Doubles season calendar + lifecycle state (REQ-S1..S3). Independent of the singles season system; see REQ-X9.';



COMMENT ON COLUMN "public"."doubles_seasons"."lifecycle_managed" IS 'true: doubles_season_tick() moves this season through its states by date. false: hand-driven (the pre-launch test season).';



CREATE TABLE IF NOT EXISTS "public"."profiles" (
    "id" "uuid" NOT NULL,
    "display_name" "text" NOT NULL,
    "sport" "text" NOT NULL,
    "rating" integer DEFAULT 1000 NOT NULL,
    "bio" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "rating_system" "text",
    "imported_rating" double precision,
    "age" integer,
    "shot_count" integer,
    "has_strong_serve" boolean,
    "uses_spin" boolean,
    "knows_kick_serve" boolean,
    "organized_play" "text",
    "play_style" "text",
    "player_track" "text",
    "ball_type" "text",
    "rally_length" "text",
    "serve_quality" "text",
    "topspin_skill" "text",
    "match_experience" "text",
    "division" "text",
    "current_rating" double precision,
    "avatar_url" "text",
    "tier" integer DEFAULT 1,
    "utr" double precision,
    "age_range" "text",
    "city" "text",
    "parent_name" "text",
    "favorite_shot" "text",
    "known_for" "text",
    "biggest_moment" "text",
    "outside_tennis" "text",
    "gender" "text",
    "no_show_count" integer DEFAULT 0 NOT NULL,
    "username" "public"."citext",
    "favorite_player" "text",
    "other_sports" "text",
    "date_of_birth" "date",
    "age_group" "text",
    "ntrp" numeric(2,1),
    "ntrp_source" "text",
    "is_managing_parent" boolean DEFAULT false NOT NULL,
    "rating_deviation" numeric(8,4) DEFAULT 100 NOT NULL,
    "rating_volatility" numeric(8,6) DEFAULT 0.06 NOT NULL,
    "last_ranked_match_at" timestamp with time zone,
    "pending_ntrp" numeric(2,1),
    "terms_accepted_at" timestamp with time zone,
    "is_hidden" boolean DEFAULT false NOT NULL,
    "invite_code" "text",
    CONSTRAINT "profiles_age_group_check" CHECK ((("age_group" IS NULL) OR ("age_group" = ANY (ARRAY['12U'::"text", '14U'::"text", '16U'::"text", '18U'::"text"])))),
    CONSTRAINT "profiles_ntrp_check" CHECK ((("ntrp" IS NULL) OR (("ntrp" >= 1.5) AND ("ntrp" <= 7.0) AND (((("ntrp" * (2)::numeric))::integer)::numeric = ("ntrp" * (2)::numeric))))),
    CONSTRAINT "profiles_ntrp_source_check" CHECK ((("ntrp_source" IS NULL) OR ("ntrp_source" = ANY (ARRAY['usta_official'::"text", 'self_rated'::"text", 'pending'::"text"])))),
    CONSTRAINT "profiles_pending_ntrp_check" CHECK ((("pending_ntrp" IS NULL) OR (("pending_ntrp" >= 1.5) AND ("pending_ntrp" <= 7.0)))),
    CONSTRAINT "profiles_sport_check" CHECK (("sport" = ANY (ARRAY['pickleball'::"text", 'tennis'::"text"])))
);


ALTER TABLE "public"."profiles" OWNER TO "postgres";


COMMENT ON COLUMN "public"."profiles"."date_of_birth" IS 'Birth date collected during onboarding. Drives parent-guardian-required gating for under-18 players and the yellow-ball age-group ladder bucket.';



COMMENT ON COLUMN "public"."profiles"."age_group" IS 'USTA-style age group for yellow-ball (T5/T6) players: 12U / 14U / 16U / 18U. Null for orange/green tiers.';



COMMENT ON COLUMN "public"."profiles"."ntrp" IS 'Adult NTRP display bucket (1.5–7.0 in 0.5 steps). Null for juniors.';



COMMENT ON COLUMN "public"."profiles"."ntrp_source" IS 'How the NTRP was obtained: usta_official | self_rated | pending. Null for juniors.';



COMMENT ON COLUMN "public"."profiles"."is_managing_parent" IS 'True for accounts that exist purely to manage a family (no tennis account, never on a ladder, can''t send/accept challenges). Set during family signup when the parent ticks "I''m just managing the family, not playing tennis myself."';



COMMENT ON COLUMN "public"."profiles"."rating_deviation" IS 'Glicko-2 rating deviation (RD). Lower = more confident in the rating. New accounts: 350. Established: ~30-100.';



COMMENT ON COLUMN "public"."profiles"."rating_volatility" IS 'Glicko-2 volatility. Standard default 0.06. Higher = rating swings more on upsets.';



COMMENT ON COLUMN "public"."profiles"."last_ranked_match_at" IS 'Timestamp of the most recent RANKED match this player completed. Drives activity decay (drift toward tier midpoint after 4w idle).';



COMMENT ON COLUMN "public"."profiles"."pending_ntrp" IS 'User-chosen NTRP that takes effect at the next season boundary. NULL = no pending change. Set via Settings ‚Üí USTA NTRP. Tara 2026-05-18.';



COMMENT ON COLUMN "public"."profiles"."terms_accepted_at" IS 'When this account accepted the "Before You Play" disclosures. NULL means never. Lives on the profile, not UserDefaults, so it survives app deletion and follows the account across devices.';



COMMENT ON COLUMN "public"."profiles"."is_hidden" IS 'Invisible to other players at every listing surface (admin/service accounts). 2026-09-10.';



CREATE OR REPLACE VIEW "public"."doubles_sandbag_summary" AS
 SELECT "f"."flagged_player_id",
    "p"."display_name",
    "p"."ntrp",
    "f"."season_id",
    "s"."name" AS "season_name",
    "count"(*) AS "flags_total",
    COALESCE("sum"("f"."weight"), (0)::bigint) AS "flags_weighted",
    "count"(DISTINCT "f"."flagger_id") AS "distinct_flaggers",
    "max"("f"."created_at") AS "last_flagged_at",
    (COALESCE("sum"("f"."weight"), (0)::bigint) >= 5) AS "needs_review"
   FROM (("public"."doubles_sandbag_flags" "f"
     JOIN "public"."profiles" "p" ON (("p"."id" = "f"."flagged_player_id")))
     JOIN "public"."doubles_seasons" "s" ON (("s"."id" = "f"."season_id")))
  GROUP BY "f"."flagged_player_id", "p"."display_name", "p"."ntrp", "f"."season_id", "s"."name";


ALTER VIEW "public"."doubles_sandbag_summary" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."doubles_season_reminders" (
    "player_id" "uuid" NOT NULL,
    "bracket" "text" DEFAULT 'adult'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "doubles_season_reminders_bracket_check" CHECK (("bracket" = ANY (ARRAY['adult'::"text", 'junior'::"text"])))
);


ALTER TABLE "public"."doubles_season_reminders" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."doubles_teams" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "ladder_id" "uuid" NOT NULL,
    "name" "text",
    "created_by" "uuid" NOT NULL,
    "state" "text" DEFAULT 'pending'::"text" NOT NULL,
    "confirmed_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "manual_tiebreak_rank" integer,
    CONSTRAINT "doubles_teams_state_check" CHECK (("state" = ANY (ARRAY['pending'::"text", 'confirmed'::"text", 'withdrawn'::"text", 'disqualified'::"text", 'dissolved'::"text"])))
);


ALTER TABLE "public"."doubles_teams" OWNER TO "postgres";


COMMENT ON TABLE "public"."doubles_teams" IS 'A season team of 2-4 players (REQ-T1). Record and ranking attach here, not to individuals (REQ-T3). A team that never reached two accepted members ends up ''dissolved'' rather than pending forever.';



COMMENT ON COLUMN "public"."doubles_teams"."manual_tiebreak_rank" IS 'REQ-ST3 level 6 (coin toss). Admin-set, lower ranks higher. NULL sorts last.';



CREATE OR REPLACE VIEW "public"."doubles_standings" WITH ("security_invoker"='on') AS
 WITH "counted" AS (
         SELECT "t_1"."id" AS "team_id",
            "t_1"."ladder_id",
            "m"."id" AS "match_id",
            "m"."winner_team_id",
            ("c"."challenger_team_id" = "t_1"."id") AS "team_is_challenger",
            "s"."challenger_games",
            "s"."challenged_games",
            "s"."set_number",
            "s"."is_match_tiebreak"
           FROM ((("public"."doubles_teams" "t_1"
             JOIN "public"."doubles_challenges" "c" ON (((("c"."challenger_team_id" = "t_1"."id") OR ("c"."challenged_team_id" = "t_1"."id")) AND ("c"."match_kind" = 'competitive'::"text"))))
             JOIN "public"."doubles_matches" "m" ON ((("m"."challenge_id" = "c"."id") AND ("m"."status" = 'confirmed'::"text"))))
             LEFT JOIN "public"."doubles_match_sets" "s" ON (("s"."match_id" = "m"."id")))
          WHERE ("t_1"."state" = ANY (ARRAY['confirmed'::"text", 'withdrawn'::"text"]))
        ), "per_team" AS (
         SELECT "counted"."team_id",
            "counted"."ladder_id",
            "count"(DISTINCT "counted"."match_id") FILTER (WHERE ("counted"."winner_team_id" = "counted"."team_id")) AS "wins",
            "count"(DISTINCT "counted"."match_id") FILTER (WHERE (("counted"."winner_team_id" IS NOT NULL) AND ("counted"."winner_team_id" <> "counted"."team_id"))) AS "losses",
            "count"(*) FILTER (WHERE (("counted"."set_number" IS NOT NULL) AND (("counted"."team_is_challenger" AND ("counted"."challenger_games" > "counted"."challenged_games")) OR ((NOT "counted"."team_is_challenger") AND ("counted"."challenged_games" > "counted"."challenger_games"))))) AS "sets_won",
            "count"(*) FILTER (WHERE (("counted"."set_number" IS NOT NULL) AND (("counted"."team_is_challenger" AND ("counted"."challenger_games" < "counted"."challenged_games")) OR ((NOT "counted"."team_is_challenger") AND ("counted"."challenged_games" < "counted"."challenger_games"))))) AS "sets_lost",
            COALESCE("sum"(
                CASE
                    WHEN "counted"."team_is_challenger" THEN "counted"."challenger_games"
                    ELSE "counted"."challenged_games"
                END) FILTER (WHERE (NOT COALESCE("counted"."is_match_tiebreak", false))), (0)::bigint) AS "games_won",
            COALESCE("sum"(
                CASE
                    WHEN "counted"."team_is_challenger" THEN "counted"."challenged_games"
                    ELSE "counted"."challenger_games"
                END) FILTER (WHERE (NOT COALESCE("counted"."is_match_tiebreak", false))), (0)::bigint) AS "games_lost"
           FROM "counted"
          GROUP BY "counted"."team_id", "counted"."ladder_id"
        )
 SELECT "t"."id" AS "team_id",
    "t"."ladder_id",
    "t"."name" AS "team_name",
    "t"."state" AS "team_state",
    COALESCE("pt"."wins", (0)::bigint) AS "wins",
    COALESCE("pt"."losses", (0)::bigint) AS "losses",
    COALESCE("pt"."sets_won", (0)::bigint) AS "sets_won",
    COALESCE("pt"."sets_lost", (0)::bigint) AS "sets_lost",
    COALESCE("pt"."games_won", (0)::bigint) AS "games_won",
    COALESCE("pt"."games_lost", (0)::bigint) AS "games_lost",
    "public"."doubles_team_skill"("t"."id") AS "team_skill",
    "rank"() OVER (PARTITION BY "t"."ladder_id" ORDER BY ("public"."doubles_team_inactive"("t"."id")),
        CASE
            WHEN ((COALESCE("pt"."wins", (0)::bigint) + COALESCE("pt"."losses", (0)::bigint)) = 0) THEN (0)::numeric
            ELSE ((COALESCE("pt"."wins", (0)::bigint))::numeric / ((COALESCE("pt"."wins", (0)::bigint) + COALESCE("pt"."losses", (0)::bigint)))::numeric)
        END DESC, COALESCE("pt"."wins", (0)::bigint) DESC, COALESCE("pt"."losses", (0)::bigint), COALESCE("pt"."sets_won", (0)::bigint) DESC, COALESCE("pt"."sets_lost", (0)::bigint), COALESCE("pt"."games_won", (0)::bigint) DESC, COALESCE("pt"."games_lost", (0)::bigint), "t"."manual_tiebreak_rank") AS "position",
        CASE
            WHEN ((COALESCE("pt"."wins", (0)::bigint) + COALESCE("pt"."losses", (0)::bigint)) = 0) THEN (0)::numeric
            ELSE "round"(((COALESCE("pt"."wins", (0)::bigint))::numeric / ((COALESCE("pt"."wins", (0)::bigint) + COALESCE("pt"."losses", (0)::bigint)))::numeric), 4)
        END AS "win_ratio",
    "public"."doubles_team_inactive"("t"."id") AS "inactive"
   FROM ("public"."doubles_teams" "t"
     LEFT JOIN "per_team" "pt" ON (("pt"."team_id" = "t"."id")))
  WHERE ("t"."state" = ANY (ARRAY['confirmed'::"text", 'withdrawn'::"text"]));


ALTER VIEW "public"."doubles_standings" OWNER TO "postgres";


COMMENT ON VIEW "public"."doubles_standings" IS 'REQ-ST1..ST6 standings, derived from confirmed competitive matches only. Tiebreakers in REQ-ST3 order; coin toss via doubles_teams.manual_tiebreak_rank.';



CREATE TABLE IF NOT EXISTS "public"."doubles_team_members" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "team_id" "uuid" NOT NULL,
    "ladder_id" "uuid" NOT NULL,
    "player_id" "uuid" NOT NULL,
    "role" "text" DEFAULT 'primary'::"text" NOT NULL,
    "skill_system" "text" DEFAULT 'ntrp'::"text" NOT NULL,
    "skill_value" numeric(3,1) NOT NULL,
    "status" "text" DEFAULT 'invited'::"text" NOT NULL,
    "invited_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "responded_at" timestamp with time zone,
    CONSTRAINT "doubles_team_members_role_check" CHECK (("role" = ANY (ARRAY['primary'::"text", 'alternate'::"text"]))),
    CONSTRAINT "doubles_team_members_skill_system_check" CHECK (("skill_system" = ANY (ARRAY['ntrp'::"text", 'tier'::"text"]))),
    CONSTRAINT "doubles_team_members_status_check" CHECK (("status" = ANY (ARRAY['invited'::"text", 'accepted'::"text", 'declined'::"text", 'expired'::"text"])))
);


ALTER TABLE "public"."doubles_team_members" OWNER TO "postgres";


COMMENT ON TABLE "public"."doubles_team_members" IS 'Team roster + invite state. skill_value/skill_system are snapshotted at registration so a mid-season rating change cannot retroactively void a legal pairing (REQ-T2).';



CREATE TABLE IF NOT EXISTS "public"."family_groups" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "owner_id" "uuid" NOT NULL,
    "name" "text",
    "apple_family_id" "text",
    "subscription_status" "text" DEFAULT 'active'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "plan_tier" "text" DEFAULT 'family'::"text" NOT NULL,
    "expires_at" timestamp with time zone,
    "last_renewal_at" timestamp with time zone,
    "storekit_product_id" "text",
    "storekit_original_transaction_id" "text",
    CONSTRAINT "family_groups_plan_tier_check" CHECK (("plan_tier" = ANY (ARRAY['individual'::"text", 'family'::"text", 'family_plus_one'::"text", 'student'::"text"]))),
    CONSTRAINT "family_groups_subscription_status_check" CHECK (("subscription_status" = ANY (ARRAY['active'::"text", 'expired'::"text", 'unknown'::"text"])))
);


ALTER TABLE "public"."family_groups" OWNER TO "postgres";


COMMENT ON TABLE "public"."family_groups" IS 'One row per Volee family plan. Apple handles billing; we handle roster.';



COMMENT ON COLUMN "public"."family_groups"."subscription_status" IS 'Mocked active during beta. Phase 3 wires real Apple IAP receipt validation.';



COMMENT ON COLUMN "public"."family_groups"."plan_tier" IS 'Drives composition CHECK + StoreKit product lookup. ''individual''/''student'' = solo plans (technically a family of 1, owner only).';



COMMENT ON COLUMN "public"."family_groups"."expires_at" IS 'Set by the storekit_notifications webhook on SUBSCRIBED/DID_RENEW. UI can use this to show "renews on X" copy.';



COMMENT ON COLUMN "public"."family_groups"."last_renewal_at" IS 'Updated on every DID_RENEW. Useful for billing-failure detection.';



COMMENT ON COLUMN "public"."family_groups"."storekit_original_transaction_id" IS 'Apple original_transaction_id - the cross-renewal identifier. Joined back to storekit_events for full subscription history.';



CREATE TABLE IF NOT EXISTS "public"."family_members" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "family_id" "uuid" NOT NULL,
    "user_id" "uuid" NOT NULL,
    "role" "text" NOT NULL,
    "pin_hash" "text",
    "joined_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "session_secret" "text",
    "is_playing" boolean DEFAULT true NOT NULL,
    CONSTRAINT "family_members_role_check" CHECK (("role" = ANY (ARRAY['owner'::"text", 'parent'::"text", 'kid'::"text"])))
);


ALTER TABLE "public"."family_members" OWNER TO "postgres";


COMMENT ON TABLE "public"."family_members" IS 'Membership join: which auth.users belong to which family_group.';



COMMENT ON COLUMN "public"."family_members"."session_secret" IS 'Kid auth password (auto-generated). NULL for parents. Read by the family picker via RLS (family owner only) to sign in as the kid transparently. See CLAUDE.md.';



COMMENT ON COLUMN "public"."family_members"."is_playing" IS 'When false the member is a "managing parent" — counts toward the 2-parent cap but not the 4-playing cap. Excluded from ladder, discovery, and social surfaces. Default true so kids + owner stay playing without explicit flag.';



CREATE TABLE IF NOT EXISTS "public"."family_transfers" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "family_id" "uuid" NOT NULL,
    "kid_id" "uuid" NOT NULL,
    "owner_id" "uuid" NOT NULL,
    "new_email" "text" NOT NULL,
    "old_email" "text" NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "settled_at" timestamp with time zone,
    CONSTRAINT "family_transfers_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'completed'::"text", 'cancelled'::"text"])))
);


ALTER TABLE "public"."family_transfers" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."feedback" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid",
    "message" "text" NOT NULL,
    "app_version" "text",
    "os_version" "text",
    "created_at" timestamp with time zone DEFAULT "now"()
);


ALTER TABLE "public"."feedback" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."friend_invites" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "inviter_id" "uuid" NOT NULL,
    "contact_name" "text" NOT NULL,
    "phone_hash" "text",
    "phone_last4" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."friend_invites" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."friendships" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "friend_id" "uuid" NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "friendships_check" CHECK (("user_id" <> "friend_id")),
    CONSTRAINT "friendships_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'accepted'::"text", 'declined'::"text"])))
);


ALTER TABLE "public"."friendships" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."invite_claims" (
    "inviter_id" "uuid" NOT NULL,
    "claimant_id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."invite_claims" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."matches" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "sport" "text" NOT NULL,
    "p1" "uuid" NOT NULL,
    "p2" "uuid",
    "winner" "uuid",
    "reported_by" "uuid" NOT NULL,
    "status" "text" DEFAULT 'pending_confirm'::"text" NOT NULL,
    "score" "text",
    "played_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "challenge_id" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "p1_rank_before" integer,
    "p1_rank_after" integer,
    "p2_rank_before" integer,
    "p2_rank_after" integer,
    "is_ranked" boolean DEFAULT true,
    "is_self_logged" boolean DEFAULT false NOT NULL,
    "opponent_name" "text",
    "notes" "text",
    CONSTRAINT "matches_not_self" CHECK (("p1" <> "p2")),
    CONSTRAINT "matches_reporter_is_player" CHECK ((("reported_by" = "p1") OR ("reported_by" = "p2"))),
    CONSTRAINT "matches_sport_check" CHECK (("sport" = ANY (ARRAY['pickleball'::"text", 'tennis'::"text"]))),
    CONSTRAINT "matches_status_check" CHECK (("status" = ANY (ARRAY['pending_confirm'::"text", 'confirmed'::"text", 'disputed'::"text", 'void'::"text"]))),
    CONSTRAINT "matches_winner_is_player" CHECK ((("winner" IS NULL) OR (("winner" = "p1") OR ("winner" = "p2"))))
);


ALTER TABLE "public"."matches" OWNER TO "postgres";


COMMENT ON COLUMN "public"."matches"."is_self_logged" IS 'True for casual matches the user logged off-record (e.g., played their parent). Excluded from career W/L stats and ladder math. Opponent is a free-text name in opponent_name; p2 is NULL.';



COMMENT ON COLUMN "public"."matches"."opponent_name" IS 'Free-text opponent label for self-logged matches. NULL for normal matches (which use p2 instead).';



COMMENT ON COLUMN "public"."matches"."notes" IS 'Optional user notes — typically "things to work on" (e.g., "need to focus on my backhand"). Self-logged or otherwise.';



CREATE TABLE IF NOT EXISTS "public"."messages" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "from_user" "uuid" NOT NULL,
    "to_user" "uuid" NOT NULL,
    "body" "text" NOT NULL,
    "read_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "messages_body_check" CHECK (("char_length"("body") > 0)),
    CONSTRAINT "messages_check" CHECK (("from_user" <> "to_user"))
);


ALTER TABLE "public"."messages" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."ml_forecasts" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "challenge_id" "uuid" NOT NULL,
    "model_id" "uuid",
    "player_a" "uuid" NOT NULL,
    "player_b" "uuid" NOT NULL,
    "scope" "text" NOT NULL,
    "glicko_prob" double precision NOT NULL,
    "margin_prob" double precision,
    "model_prob" double precision,
    "features" "jsonb",
    "forecast_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "match_id" "uuid",
    "a_won" boolean,
    "resolved_at" timestamp with time zone,
    CONSTRAINT "ml_forecasts_scope_check" CHECK (("scope" = ANY (ARRAY['adult_singles'::"text", 'junior'::"text", 'cross_bracket'::"text", 'no_model'::"text"])))
);


ALTER TABLE "public"."ml_forecasts" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."ml_models" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "version" "text" NOT NULL,
    "spec" "jsonb" NOT NULL,
    "active" boolean DEFAULT false NOT NULL,
    "notes" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."ml_models" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."ml_rating_history" (
    "id" bigint NOT NULL,
    "player_id" "uuid" NOT NULL,
    "match_id" "uuid",
    "rating" double precision NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."ml_rating_history" OWNER TO "postgres";


ALTER TABLE "public"."ml_rating_history" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."ml_rating_history_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."ml_shadow_ratings" (
    "player_id" "uuid" NOT NULL,
    "rating" double precision NOT NULL,
    "rd" double precision NOT NULL,
    "vol" double precision NOT NULL,
    "last_match_at" timestamp with time zone,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."ml_shadow_ratings" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."open_challenges" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "from_user" "uuid" NOT NULL,
    "poster_name" "text" NOT NULL,
    "sport" "text" NOT NULL,
    "message" "text",
    "match_format" "text",
    "scheduled_for" timestamp with time zone,
    "location_name" "text",
    "location_lat" double precision,
    "location_lng" double precision,
    "radius_miles" double precision DEFAULT 25 NOT NULL,
    "status" "text" DEFAULT 'open'::"text" NOT NULL,
    "claimed_by" "uuid",
    "distance_miles" double precision,
    "created_at" timestamp with time zone DEFAULT "now"(),
    CONSTRAINT "open_challenges_status_check" CHECK (("status" = ANY (ARRAY['open'::"text", 'claimed'::"text", 'cancelled'::"text"])))
);


ALTER TABLE "public"."open_challenges" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."player_locations" (
    "user_id" "uuid" NOT NULL,
    "location" "public"."geography"(Point,4326) NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."player_locations" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."promo_code_submissions" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "code" "text" NOT NULL,
    "plan_tier" "text",
    "member_count" integer,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "promo_code_submissions_code_check" CHECK (("length"("btrim"("code")) > 0))
);


ALTER TABLE "public"."promo_code_submissions" OWNER TO "postgres";


COMMENT ON TABLE "public"."promo_code_submissions" IS 'Promo codes typed into the paywall. RLS: users INSERT own rows; admins read via service role. No discount logic - telemetry only.';



CREATE TABLE IF NOT EXISTS "public"."push_tokens" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "token" "text" NOT NULL,
    "platform" "text" DEFAULT 'ios'::"text" NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"()
);


ALTER TABLE "public"."push_tokens" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."reports" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "reporter_id" "uuid" NOT NULL,
    "reported_id" "uuid" NOT NULL,
    "reason" "text" NOT NULL,
    "note" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "resolved" boolean DEFAULT false NOT NULL,
    "resolution_note" "text",
    CONSTRAINT "reports_check" CHECK (("reporter_id" <> "reported_id"))
);


ALTER TABLE "public"."reports" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."season_history" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "season" integer NOT NULL,
    "player_id" "uuid",
    "final_rating" integer,
    "final_tier" integer,
    "archived_at" timestamp with time zone DEFAULT "now"()
);


ALTER TABLE "public"."season_history" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."singles_seasons" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "name" "text" NOT NULL,
    "starts_on" "date" NOT NULL,
    "ends_on" "date" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "singles_seasons_check" CHECK (("ends_on" > "starts_on"))
);


ALTER TABLE "public"."singles_seasons" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."storekit_events" (
    "id" bigint NOT NULL,
    "notification_uuid" "text",
    "notification_type" "text",
    "subtype" "text",
    "bundle_id" "text",
    "environment" "text",
    "original_transaction_id" "text",
    "transaction_id" "text",
    "web_order_line_item_id" "text",
    "app_account_token" "uuid",
    "product_id" "text",
    "expires_date" timestamp with time zone,
    "purchase_date" timestamp with time zone,
    "revocation_date" timestamp with time zone,
    "raw_payload" "jsonb",
    "processed_at" timestamp with time zone,
    "received_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."storekit_events" OWNER TO "postgres";


COMMENT ON TABLE "public"."storekit_events" IS 'Audit log of App Store Server Notifications V2 received by the storekit_notifications edge function. Service-role only.';



CREATE SEQUENCE IF NOT EXISTS "public"."storekit_events_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE "public"."storekit_events_id_seq" OWNER TO "postgres";


ALTER SEQUENCE "public"."storekit_events_id_seq" OWNED BY "public"."storekit_events"."id";



ALTER TABLE ONLY "public"."storekit_events" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."storekit_events_id_seq"'::"regclass");



ALTER TABLE ONLY "public"."admin_actions"
    ADD CONSTRAINT "admin_actions_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."admin_suspensions"
    ADD CONSTRAINT "admin_suspensions_pkey" PRIMARY KEY ("player_id");



ALTER TABLE ONLY "public"."app_admins"
    ADD CONSTRAINT "app_admins_pkey" PRIMARY KEY ("user_id");



ALTER TABLE ONLY "public"."app_settings"
    ADD CONSTRAINT "app_settings_pkey" PRIMARY KEY ("key");



ALTER TABLE ONLY "public"."blocks"
    ADD CONSTRAINT "blocks_blocker_id_blocked_id_key" UNIQUE ("blocker_id", "blocked_id");



ALTER TABLE ONLY "public"."blocks"
    ADD CONSTRAINT "blocks_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."challenges"
    ADD CONSTRAINT "challenges_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."doubles_admin_alerts"
    ADD CONSTRAINT "doubles_admin_alerts_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."doubles_challenges"
    ADD CONSTRAINT "doubles_challenges_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."doubles_flex_challenges"
    ADD CONSTRAINT "doubles_flex_challenges_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."doubles_flex_prefs"
    ADD CONSTRAINT "doubles_flex_prefs_pkey" PRIMARY KEY ("player_id");



ALTER TABLE ONLY "public"."doubles_flex_requests"
    ADD CONSTRAINT "doubles_flex_requests_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."doubles_flex_responses"
    ADD CONSTRAINT "doubles_flex_responses_one_per_player" UNIQUE ("request_id", "responder_id");



ALTER TABLE ONLY "public"."doubles_flex_responses"
    ADD CONSTRAINT "doubles_flex_responses_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."doubles_ladders"
    ADD CONSTRAINT "doubles_ladders_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."doubles_match_ratings"
    ADD CONSTRAINT "doubles_match_ratings_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."doubles_match_sets"
    ADD CONSTRAINT "doubles_match_sets_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."doubles_match_sets"
    ADD CONSTRAINT "doubles_match_sets_unique_set" UNIQUE ("match_id", "set_number");



ALTER TABLE ONLY "public"."doubles_matches"
    ADD CONSTRAINT "doubles_matches_challenge_id_key" UNIQUE ("challenge_id");



ALTER TABLE ONLY "public"."doubles_matches"
    ADD CONSTRAINT "doubles_matches_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."doubles_notifications"
    ADD CONSTRAINT "doubles_notifications_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."doubles_sandbag_flags"
    ADD CONSTRAINT "doubles_sandbag_flags_once" UNIQUE ("match_id", "flagger_id", "flagged_player_id");



ALTER TABLE ONLY "public"."doubles_sandbag_flags"
    ADD CONSTRAINT "doubles_sandbag_flags_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."doubles_season_reminders"
    ADD CONSTRAINT "doubles_season_reminders_pkey" PRIMARY KEY ("player_id", "bracket");



ALTER TABLE ONLY "public"."doubles_seasons"
    ADD CONSTRAINT "doubles_seasons_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."doubles_team_members"
    ADD CONSTRAINT "doubles_team_members_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."doubles_team_members"
    ADD CONSTRAINT "doubles_team_members_team_player_key" UNIQUE ("team_id", "player_id");



ALTER TABLE ONLY "public"."doubles_teams"
    ADD CONSTRAINT "doubles_teams_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."family_groups"
    ADD CONSTRAINT "family_groups_owner_id_unique" UNIQUE ("owner_id");



ALTER TABLE ONLY "public"."family_groups"
    ADD CONSTRAINT "family_groups_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."family_members"
    ADD CONSTRAINT "family_members_family_id_user_id_key" UNIQUE ("family_id", "user_id");



ALTER TABLE ONLY "public"."family_members"
    ADD CONSTRAINT "family_members_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."family_transfers"
    ADD CONSTRAINT "family_transfers_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."feedback"
    ADD CONSTRAINT "feedback_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."friend_invites"
    ADD CONSTRAINT "friend_invites_once" UNIQUE ("inviter_id", "phone_hash");



ALTER TABLE ONLY "public"."friend_invites"
    ADD CONSTRAINT "friend_invites_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."friendships"
    ADD CONSTRAINT "friendships_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."friendships"
    ADD CONSTRAINT "friendships_user_id_friend_id_key" UNIQUE ("user_id", "friend_id");



ALTER TABLE ONLY "public"."invite_claims"
    ADD CONSTRAINT "invite_claims_pkey" PRIMARY KEY ("claimant_id");



ALTER TABLE ONLY "public"."matches"
    ADD CONSTRAINT "matches_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."messages"
    ADD CONSTRAINT "messages_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."ml_forecasts"
    ADD CONSTRAINT "ml_forecasts_challenge_id_key" UNIQUE ("challenge_id");



ALTER TABLE ONLY "public"."ml_forecasts"
    ADD CONSTRAINT "ml_forecasts_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."ml_models"
    ADD CONSTRAINT "ml_models_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."ml_models"
    ADD CONSTRAINT "ml_models_version_key" UNIQUE ("version");



ALTER TABLE ONLY "public"."ml_rating_history"
    ADD CONSTRAINT "ml_rating_history_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."ml_shadow_ratings"
    ADD CONSTRAINT "ml_shadow_ratings_pkey" PRIMARY KEY ("player_id");



ALTER TABLE ONLY "public"."open_challenges"
    ADD CONSTRAINT "open_challenges_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."player_locations"
    ADD CONSTRAINT "player_locations_pkey" PRIMARY KEY ("user_id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_username_key" UNIQUE ("username");



ALTER TABLE ONLY "public"."promo_code_submissions"
    ADD CONSTRAINT "promo_code_submissions_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."push_tokens"
    ADD CONSTRAINT "push_tokens_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."push_tokens"
    ADD CONSTRAINT "push_tokens_user_id_token_key" UNIQUE ("user_id", "token");



ALTER TABLE ONLY "public"."reports"
    ADD CONSTRAINT "reports_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."season_history"
    ADD CONSTRAINT "season_history_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."singles_seasons"
    ADD CONSTRAINT "singles_seasons_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."singles_seasons"
    ADD CONSTRAINT "singles_seasons_starts_on_key" UNIQUE ("starts_on");



ALTER TABLE ONLY "public"."storekit_events"
    ADD CONSTRAINT "storekit_events_notification_uuid_key" UNIQUE ("notification_uuid");



ALTER TABLE ONLY "public"."storekit_events"
    ADD CONSTRAINT "storekit_events_pkey" PRIMARY KEY ("id");



CREATE INDEX "blocks_blocked_id_idx" ON "public"."blocks" USING "btree" ("blocked_id");



CREATE INDEX "blocks_blocker_id_idx" ON "public"."blocks" USING "btree" ("blocker_id");



CREATE INDEX "challenges_from_user_idx" ON "public"."challenges" USING "btree" ("from_user");



CREATE INDEX "challenges_to_user_idx" ON "public"."challenges" USING "btree" ("to_user");



CREATE INDEX "doubles_challenges_challenged_idx" ON "public"."doubles_challenges" USING "btree" ("challenged_team_id", "state");



CREATE INDEX "doubles_challenges_challenger_idx" ON "public"."doubles_challenges" USING "btree" ("challenger_team_id", "state");



CREATE INDEX "doubles_challenges_ladder_state_idx" ON "public"."doubles_challenges" USING "btree" ("ladder_id", "state");



CREATE INDEX "doubles_flex_challenges_from_idx" ON "public"."doubles_flex_challenges" USING "btree" ("from_player", "state");



CREATE UNIQUE INDEX "doubles_flex_challenges_one_live" ON "public"."doubles_flex_challenges" USING "btree" (LEAST("from_player", "to_player"), GREATEST("from_player", "to_player")) WHERE ("state" = ANY (ARRAY['sent'::"text", 'accepted'::"text"]));



CREATE INDEX "doubles_flex_challenges_to_idx" ON "public"."doubles_flex_challenges" USING "btree" ("to_player", "state");



CREATE INDEX "doubles_flex_requests_creator_idx" ON "public"."doubles_flex_requests" USING "btree" ("created_by", "state");



CREATE INDEX "doubles_flex_requests_feed_idx" ON "public"."doubles_flex_requests" USING "btree" ("bracket", "state", "scheduled_for");



CREATE INDEX "doubles_flex_responses_player_idx" ON "public"."doubles_flex_responses" USING "btree" ("responder_id", "state");



CREATE INDEX "doubles_flex_responses_request_idx" ON "public"."doubles_flex_responses" USING "btree" ("request_id", "state");



CREATE UNIQUE INDEX "doubles_ladders_division_key" ON "public"."doubles_ladders" USING "btree" ("season_id", "bracket", "gender", COALESCE("age_group", ''::"text"), COALESCE("skill_band", ('-1'::integer)::numeric), "region");



CREATE INDEX "doubles_ladders_season_idx" ON "public"."doubles_ladders" USING "btree" ("season_id", "state");



CREATE UNIQUE INDEX "doubles_match_ratings_one_per_flex" ON "public"."doubles_match_ratings" USING "btree" ("flex_request_id", "rater_id", COALESCE("about_player_id", '00000000-0000-0000-0000-000000000000'::"uuid")) WHERE ("flex_request_id" IS NOT NULL);



CREATE UNIQUE INDEX "doubles_match_ratings_one_per_match" ON "public"."doubles_match_ratings" USING "btree" ("match_id", "rater_id", COALESCE("about_player_id", '00000000-0000-0000-0000-000000000000'::"uuid")) WHERE ("match_id" IS NOT NULL);



CREATE INDEX "doubles_match_ratings_rater_idx" ON "public"."doubles_match_ratings" USING "btree" ("rater_id", "created_at" DESC);



CREATE INDEX "doubles_match_sets_match_idx" ON "public"."doubles_match_sets" USING "btree" ("match_id", "set_number");



CREATE INDEX "doubles_matches_ladder_status_idx" ON "public"."doubles_matches" USING "btree" ("ladder_id", "status");



CREATE INDEX "doubles_notifications_pending_idx" ON "public"."doubles_notifications" USING "btree" ("created_at") WHERE (("sent_at" IS NULL) AND ("failed_at" IS NULL));



CREATE INDEX "doubles_notifications_recipient_idx" ON "public"."doubles_notifications" USING "btree" ("recipient_id", "created_at" DESC);



CREATE INDEX "doubles_sandbag_flags_player_season_idx" ON "public"."doubles_sandbag_flags" USING "btree" ("flagged_player_id", "season_id");



CREATE UNIQUE INDEX "doubles_seasons_name_bracket_key" ON "public"."doubles_seasons" USING "btree" ("bracket", "name");



CREATE INDEX "doubles_seasons_state_idx" ON "public"."doubles_seasons" USING "btree" ("bracket", "state");



CREATE UNIQUE INDEX "doubles_team_members_one_team_per_ladder" ON "public"."doubles_team_members" USING "btree" ("ladder_id", "player_id") WHERE ("status" = ANY (ARRAY['invited'::"text", 'accepted'::"text"]));



CREATE INDEX "doubles_team_members_player_idx" ON "public"."doubles_team_members" USING "btree" ("player_id", "status");



CREATE INDEX "doubles_teams_ladder_idx" ON "public"."doubles_teams" USING "btree" ("ladder_id", "state");



CREATE INDEX "family_groups_owner_idx" ON "public"."family_groups" USING "btree" ("owner_id");



CREATE INDEX "family_members_family_idx" ON "public"."family_members" USING "btree" ("family_id");



CREATE INDEX "family_members_user_idx" ON "public"."family_members" USING "btree" ("user_id");



CREATE UNIQUE INDEX "family_transfers_one_pending" ON "public"."family_transfers" USING "btree" ("kid_id") WHERE ("status" = 'pending'::"text");



CREATE INDEX "friend_invites_inviter_idx" ON "public"."friend_invites" USING "btree" ("inviter_id", "created_at" DESC);



CREATE INDEX "idx_challenges_created" ON "public"."challenges" USING "btree" ("created_at" DESC);



CREATE INDEX "idx_challenges_from_user" ON "public"."challenges" USING "btree" ("from_user");



CREATE INDEX "idx_challenges_score_pending_proposed_at" ON "public"."challenges" USING "btree" ("score_proposed_at") WHERE ("status" = 'score_pending'::"text");



CREATE INDEX "idx_challenges_status" ON "public"."challenges" USING "btree" ("status");



CREATE INDEX "idx_challenges_type" ON "public"."challenges" USING "btree" ("challenge_type");



CREATE INDEX "idx_doubles_matches_pending_reported_at" ON "public"."doubles_matches" USING "btree" ("reported_at") WHERE ("status" = 'pending_confirm'::"text");



CREATE INDEX "idx_friendships_friend_id" ON "public"."friendships" USING "btree" ("friend_id");



CREATE INDEX "idx_friendships_status" ON "public"."friendships" USING "btree" ("status");



CREATE INDEX "idx_friendships_user_id" ON "public"."friendships" USING "btree" ("user_id");



CREATE INDEX "idx_messages_conversation" ON "public"."messages" USING "btree" ("from_user", "to_user", "created_at");



CREATE INDEX "idx_messages_created_at" ON "public"."messages" USING "btree" ("created_at");



CREATE INDEX "idx_messages_from_user" ON "public"."messages" USING "btree" ("from_user");



CREATE INDEX "idx_messages_to_user" ON "public"."messages" USING "btree" ("to_user");



CREATE INDEX "idx_messages_unread" ON "public"."messages" USING "btree" ("to_user", "read_at") WHERE ("read_at" IS NULL);



CREATE INDEX "matches_challenge_id_idx" ON "public"."matches" USING "btree" ("challenge_id");



CREATE INDEX "matches_p1_idx" ON "public"."matches" USING "btree" ("p1");



CREATE INDEX "matches_p2_idx" ON "public"."matches" USING "btree" ("p2");



CREATE INDEX "ml_forecasts_resolved_idx" ON "public"."ml_forecasts" USING "btree" ("resolved_at") WHERE ("resolved_at" IS NOT NULL);



CREATE UNIQUE INDEX "ml_models_one_active" ON "public"."ml_models" USING "btree" ("active") WHERE "active";



CREATE INDEX "ml_rating_history_player_idx" ON "public"."ml_rating_history" USING "btree" ("player_id", "created_at" DESC);



CREATE INDEX "player_locations_gix" ON "public"."player_locations" USING "gist" ("location");



CREATE UNIQUE INDEX "profiles_invite_code_key" ON "public"."profiles" USING "btree" ("invite_code");



CREATE INDEX "promo_code_submissions_code_lower_idx" ON "public"."promo_code_submissions" USING "btree" ("lower"("code"));



CREATE INDEX "promo_code_submissions_user_id_idx" ON "public"."promo_code_submissions" USING "btree" ("user_id", "created_at" DESC);



CREATE INDEX "reports_created_at_idx" ON "public"."reports" USING "btree" ("created_at" DESC);



CREATE INDEX "reports_reported_id_idx" ON "public"."reports" USING "btree" ("reported_id");



CREATE INDEX "storekit_events_app_account_token_idx" ON "public"."storekit_events" USING "btree" ("app_account_token");



CREATE INDEX "storekit_events_original_tx_idx" ON "public"."storekit_events" USING "btree" ("original_transaction_id");



CREATE OR REPLACE TRIGGER "challenges_guard_client_update_trg" BEFORE UPDATE ON "public"."challenges" FOR EACH ROW EXECUTE FUNCTION "public"."challenges_guard_client_update"();



CREATE OR REPLACE TRIGGER "doubles_challenges_validate_teams_trg" BEFORE INSERT OR UPDATE OF "challenger_team_id", "challenged_team_id" ON "public"."doubles_challenges" FOR EACH ROW EXECUTE FUNCTION "public"."doubles_challenges_validate_teams"();



CREATE OR REPLACE TRIGGER "doubles_flex_challenge_derive_trg" BEFORE INSERT OR UPDATE OF "from_player", "to_player", "from_partner", "to_partner" ON "public"."doubles_flex_challenges" FOR EACH ROW EXECUTE FUNCTION "public"."doubles_flex_challenge_derive"();



CREATE OR REPLACE TRIGGER "doubles_flex_prefs_sanitize_trg" BEFORE INSERT OR UPDATE ON "public"."doubles_flex_prefs" FOR EACH ROW EXECUTE FUNCTION "public"."doubles_flex_prefs_sanitize"();



CREATE OR REPLACE TRIGGER "doubles_flex_set_derived_trg" BEFORE INSERT OR UPDATE OF "created_by", "partner_id" ON "public"."doubles_flex_requests" FOR EACH ROW EXECUTE FUNCTION "public"."doubles_flex_set_derived"();



CREATE OR REPLACE TRIGGER "doubles_notify_on_challenge_trg" AFTER INSERT OR UPDATE OF "state" ON "public"."doubles_challenges" FOR EACH ROW EXECUTE FUNCTION "public"."doubles_notify_on_challenge"();



CREATE OR REPLACE TRIGGER "doubles_notify_on_flex_challenge_trg" AFTER INSERT OR UPDATE OF "state" ON "public"."doubles_flex_challenges" FOR EACH ROW EXECUTE FUNCTION "public"."doubles_notify_on_flex_challenge"();



CREATE OR REPLACE TRIGGER "doubles_notify_on_flex_request_trg" AFTER INSERT ON "public"."doubles_flex_requests" FOR EACH ROW EXECUTE FUNCTION "public"."doubles_notify_on_flex_request"();



CREATE OR REPLACE TRIGGER "doubles_notify_on_flex_response_trg" AFTER INSERT OR UPDATE OF "state" ON "public"."doubles_flex_responses" FOR EACH ROW EXECUTE FUNCTION "public"."doubles_notify_on_flex_response"();



CREATE OR REPLACE TRIGGER "doubles_notify_on_invite_response_trg" AFTER UPDATE OF "status" ON "public"."doubles_team_members" FOR EACH ROW EXECUTE FUNCTION "public"."doubles_notify_on_invite_response"();



CREATE OR REPLACE TRIGGER "doubles_notify_on_invite_trg" AFTER INSERT ON "public"."doubles_team_members" FOR EACH ROW EXECUTE FUNCTION "public"."doubles_notify_on_invite"();



CREATE OR REPLACE TRIGGER "doubles_notify_on_match_trg" AFTER INSERT OR UPDATE OF "status" ON "public"."doubles_matches" FOR EACH ROW EXECUTE FUNCTION "public"."doubles_notify_on_match"();



CREATE OR REPLACE TRIGGER "doubles_push_dispatch_trg" AFTER INSERT ON "public"."doubles_notifications" FOR EACH ROW EXECUTE FUNCTION "public"."doubles_push_dispatch"();



COMMENT ON TRIGGER "doubles_push_dispatch_trg" ON "public"."doubles_notifications" IS 'Pushes every new doubles notification through send-push via pg_net (2026-09-11).';



CREATE OR REPLACE TRIGGER "doubles_seasons_calendar_guard_trg" BEFORE INSERT OR UPDATE ON "public"."doubles_seasons" FOR EACH ROW EXECUTE FUNCTION "public"."doubles_seasons_calendar_guard"();



CREATE OR REPLACE TRIGGER "doubles_team_members_enforce_max_trg" BEFORE INSERT OR UPDATE OF "status" ON "public"."doubles_team_members" FOR EACH ROW EXECUTE FUNCTION "public"."doubles_team_members_enforce_max"();



CREATE OR REPLACE TRIGGER "doubles_team_members_lock_roster_trg" BEFORE INSERT OR DELETE ON "public"."doubles_team_members" FOR EACH ROW EXECUTE FUNCTION "public"."doubles_team_members_lock_roster"();



CREATE OR REPLACE TRIGGER "doubles_team_members_sync_ladder_trg" BEFORE INSERT OR UPDATE OF "team_id" ON "public"."doubles_team_members" FOR EACH ROW EXECUTE FUNCTION "public"."doubles_team_members_sync_ladder"();



CREATE OR REPLACE TRIGGER "enforce_challenge_friend_gate_trg" BEFORE INSERT ON "public"."challenges" FOR EACH ROW EXECUTE FUNCTION "public"."enforce_challenge_friend_gate"();



CREATE OR REPLACE TRIGGER "enforce_challenge_friend_gate_update_trg" BEFORE UPDATE OF "to_user" ON "public"."challenges" FOR EACH ROW EXECUTE FUNCTION "public"."enforce_challenge_friend_gate_on_update"();



CREATE OR REPLACE TRIGGER "enforce_friendship_bracket_gate_trg" BEFORE INSERT ON "public"."friendships" FOR EACH ROW EXECUTE FUNCTION "public"."enforce_friendship_bracket_gate"();



CREATE OR REPLACE TRIGGER "family_members_caps_trigger" BEFORE INSERT ON "public"."family_members" FOR EACH ROW EXECUTE FUNCTION "public"."family_members_enforce_caps"();



CREATE OR REPLACE TRIGGER "family_members_enforce_caps" BEFORE INSERT OR UPDATE ON "public"."family_members" FOR EACH ROW EXECUTE FUNCTION "public"."family_members_enforce_caps"();



CREATE OR REPLACE TRIGGER "family_members_kid_age_guard_trg" BEFORE INSERT OR UPDATE OF "role", "user_id" ON "public"."family_members" FOR EACH ROW EXECUTE FUNCTION "public"."family_members_kid_age_guard"();



CREATE OR REPLACE TRIGGER "ml_forecast_on_accept_trg" AFTER INSERT OR UPDATE OF "status" ON "public"."challenges" FOR EACH ROW EXECUTE FUNCTION "public"."ml_challenges_trigger"();



CREATE OR REPLACE TRIGGER "ml_on_match_trg" AFTER INSERT ON "public"."matches" FOR EACH ROW EXECUTE FUNCTION "public"."ml_matches_trigger"();



CREATE OR REPLACE TRIGGER "profiles_age_guard_trg" BEFORE INSERT OR UPDATE OF "date_of_birth" ON "public"."profiles" FOR EACH ROW EXECUTE FUNCTION "public"."profiles_age_guard"();



CREATE OR REPLACE TRIGGER "profiles_protect_client_fields_trg" BEFORE UPDATE ON "public"."profiles" FOR EACH ROW EXECUTE FUNCTION "public"."profiles_protect_client_fields"();



CREATE OR REPLACE TRIGGER "profiles_set_invite_code_trg" BEFORE INSERT ON "public"."profiles" FOR EACH ROW EXECUTE FUNCTION "public"."profiles_set_invite_code"();



ALTER TABLE ONLY "public"."admin_actions"
    ADD CONSTRAINT "admin_actions_admin_id_fkey" FOREIGN KEY ("admin_id") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."admin_suspensions"
    ADD CONSTRAINT "admin_suspensions_player_id_fkey" FOREIGN KEY ("player_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."app_admins"
    ADD CONSTRAINT "app_admins_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."blocks"
    ADD CONSTRAINT "blocks_blocked_id_fkey" FOREIGN KEY ("blocked_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."blocks"
    ADD CONSTRAINT "blocks_blocker_id_fkey" FOREIGN KEY ("blocker_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."challenges"
    ADD CONSTRAINT "challenges_from_user_fkey" FOREIGN KEY ("from_user") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."challenges"
    ADD CONSTRAINT "challenges_proposed_by_fkey" FOREIGN KEY ("proposed_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."challenges"
    ADD CONSTRAINT "challenges_proposed_winner_fkey" FOREIGN KEY ("proposed_winner") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."challenges"
    ADD CONSTRAINT "challenges_to_user_fkey" FOREIGN KEY ("to_user") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_admin_alerts"
    ADD CONSTRAINT "doubles_admin_alerts_season_id_fkey" FOREIGN KEY ("season_id") REFERENCES "public"."doubles_seasons"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_admin_alerts"
    ADD CONSTRAINT "doubles_admin_alerts_subject_player_id_fkey" FOREIGN KEY ("subject_player_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_challenges"
    ADD CONSTRAINT "doubles_challenges_challenged_team_id_fkey" FOREIGN KEY ("challenged_team_id") REFERENCES "public"."doubles_teams"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_challenges"
    ADD CONSTRAINT "doubles_challenges_challenger_team_id_fkey" FOREIGN KEY ("challenger_team_id") REFERENCES "public"."doubles_teams"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_challenges"
    ADD CONSTRAINT "doubles_challenges_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."doubles_challenges"
    ADD CONSTRAINT "doubles_challenges_ladder_id_fkey" FOREIGN KEY ("ladder_id") REFERENCES "public"."doubles_ladders"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_challenges"
    ADD CONSTRAINT "doubles_challenges_responded_by_fkey" FOREIGN KEY ("responded_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."doubles_flex_challenges"
    ADD CONSTRAINT "doubles_flex_challenges_from_partner_fkey" FOREIGN KEY ("from_partner") REFERENCES "public"."profiles"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."doubles_flex_challenges"
    ADD CONSTRAINT "doubles_flex_challenges_from_player_fkey" FOREIGN KEY ("from_player") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_flex_challenges"
    ADD CONSTRAINT "doubles_flex_challenges_to_partner_fkey" FOREIGN KEY ("to_partner") REFERENCES "public"."profiles"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."doubles_flex_challenges"
    ADD CONSTRAINT "doubles_flex_challenges_to_player_fkey" FOREIGN KEY ("to_player") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_flex_prefs"
    ADD CONSTRAINT "doubles_flex_prefs_player_id_fkey" FOREIGN KEY ("player_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_flex_requests"
    ADD CONSTRAINT "doubles_flex_requests_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_flex_requests"
    ADD CONSTRAINT "doubles_flex_requests_partner_id_fkey" FOREIGN KEY ("partner_id") REFERENCES "public"."profiles"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."doubles_flex_responses"
    ADD CONSTRAINT "doubles_flex_responses_partner_id_fkey" FOREIGN KEY ("partner_id") REFERENCES "public"."profiles"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."doubles_flex_responses"
    ADD CONSTRAINT "doubles_flex_responses_request_id_fkey" FOREIGN KEY ("request_id") REFERENCES "public"."doubles_flex_requests"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_flex_responses"
    ADD CONSTRAINT "doubles_flex_responses_responder_id_fkey" FOREIGN KEY ("responder_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_ladders"
    ADD CONSTRAINT "doubles_ladders_season_id_fkey" FOREIGN KEY ("season_id") REFERENCES "public"."doubles_seasons"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_match_ratings"
    ADD CONSTRAINT "doubles_match_ratings_about_player_id_fkey" FOREIGN KEY ("about_player_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_match_ratings"
    ADD CONSTRAINT "doubles_match_ratings_flex_request_id_fkey" FOREIGN KEY ("flex_request_id") REFERENCES "public"."doubles_flex_requests"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_match_ratings"
    ADD CONSTRAINT "doubles_match_ratings_match_id_fkey" FOREIGN KEY ("match_id") REFERENCES "public"."doubles_matches"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_match_ratings"
    ADD CONSTRAINT "doubles_match_ratings_rater_id_fkey" FOREIGN KEY ("rater_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_match_sets"
    ADD CONSTRAINT "doubles_match_sets_match_id_fkey" FOREIGN KEY ("match_id") REFERENCES "public"."doubles_matches"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_matches"
    ADD CONSTRAINT "doubles_matches_challenge_id_fkey" FOREIGN KEY ("challenge_id") REFERENCES "public"."doubles_challenges"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_matches"
    ADD CONSTRAINT "doubles_matches_confirmed_by_fkey" FOREIGN KEY ("confirmed_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."doubles_matches"
    ADD CONSTRAINT "doubles_matches_defaulting_team_id_fkey" FOREIGN KEY ("defaulting_team_id") REFERENCES "public"."doubles_teams"("id");



ALTER TABLE ONLY "public"."doubles_matches"
    ADD CONSTRAINT "doubles_matches_ladder_id_fkey" FOREIGN KEY ("ladder_id") REFERENCES "public"."doubles_ladders"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_matches"
    ADD CONSTRAINT "doubles_matches_reported_by_fkey" FOREIGN KEY ("reported_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."doubles_matches"
    ADD CONSTRAINT "doubles_matches_winner_team_id_fkey" FOREIGN KEY ("winner_team_id") REFERENCES "public"."doubles_teams"("id");



ALTER TABLE ONLY "public"."doubles_notifications"
    ADD CONSTRAINT "doubles_notifications_recipient_id_fkey" FOREIGN KEY ("recipient_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_sandbag_flags"
    ADD CONSTRAINT "doubles_sandbag_flags_flagged_player_id_fkey" FOREIGN KEY ("flagged_player_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_sandbag_flags"
    ADD CONSTRAINT "doubles_sandbag_flags_flagger_id_fkey" FOREIGN KEY ("flagger_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_sandbag_flags"
    ADD CONSTRAINT "doubles_sandbag_flags_match_id_fkey" FOREIGN KEY ("match_id") REFERENCES "public"."doubles_matches"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_sandbag_flags"
    ADD CONSTRAINT "doubles_sandbag_flags_season_id_fkey" FOREIGN KEY ("season_id") REFERENCES "public"."doubles_seasons"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_season_reminders"
    ADD CONSTRAINT "doubles_season_reminders_player_id_fkey" FOREIGN KEY ("player_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_team_members"
    ADD CONSTRAINT "doubles_team_members_ladder_id_fkey" FOREIGN KEY ("ladder_id") REFERENCES "public"."doubles_ladders"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_team_members"
    ADD CONSTRAINT "doubles_team_members_player_id_fkey" FOREIGN KEY ("player_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."doubles_team_members"
    ADD CONSTRAINT "doubles_team_members_team_id_fkey" FOREIGN KEY ("team_id") REFERENCES "public"."doubles_teams"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doubles_teams"
    ADD CONSTRAINT "doubles_teams_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."doubles_teams"
    ADD CONSTRAINT "doubles_teams_ladder_id_fkey" FOREIGN KEY ("ladder_id") REFERENCES "public"."doubles_ladders"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."family_groups"
    ADD CONSTRAINT "family_groups_owner_id_fkey" FOREIGN KEY ("owner_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."family_members"
    ADD CONSTRAINT "family_members_family_id_fkey" FOREIGN KEY ("family_id") REFERENCES "public"."family_groups"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."family_members"
    ADD CONSTRAINT "family_members_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."family_transfers"
    ADD CONSTRAINT "family_transfers_family_id_fkey" FOREIGN KEY ("family_id") REFERENCES "public"."family_groups"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."family_transfers"
    ADD CONSTRAINT "family_transfers_kid_id_fkey" FOREIGN KEY ("kid_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."family_transfers"
    ADD CONSTRAINT "family_transfers_owner_id_fkey" FOREIGN KEY ("owner_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."feedback"
    ADD CONSTRAINT "feedback_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."friend_invites"
    ADD CONSTRAINT "friend_invites_inviter_id_fkey" FOREIGN KEY ("inviter_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."friendships"
    ADD CONSTRAINT "friendships_friend_id_fkey" FOREIGN KEY ("friend_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."friendships"
    ADD CONSTRAINT "friendships_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."invite_claims"
    ADD CONSTRAINT "invite_claims_claimant_id_fkey" FOREIGN KEY ("claimant_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."invite_claims"
    ADD CONSTRAINT "invite_claims_inviter_id_fkey" FOREIGN KEY ("inviter_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."matches"
    ADD CONSTRAINT "matches_challenge_id_fkey" FOREIGN KEY ("challenge_id") REFERENCES "public"."challenges"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."matches"
    ADD CONSTRAINT "matches_p1_fkey" FOREIGN KEY ("p1") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."matches"
    ADD CONSTRAINT "matches_p2_fkey" FOREIGN KEY ("p2") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."matches"
    ADD CONSTRAINT "matches_reported_by_fkey" FOREIGN KEY ("reported_by") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."matches"
    ADD CONSTRAINT "matches_winner_fkey" FOREIGN KEY ("winner") REFERENCES "public"."profiles"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."messages"
    ADD CONSTRAINT "messages_from_user_fkey" FOREIGN KEY ("from_user") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."messages"
    ADD CONSTRAINT "messages_to_user_fkey" FOREIGN KEY ("to_user") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."ml_forecasts"
    ADD CONSTRAINT "ml_forecasts_challenge_id_fkey" FOREIGN KEY ("challenge_id") REFERENCES "public"."challenges"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."ml_forecasts"
    ADD CONSTRAINT "ml_forecasts_model_id_fkey" FOREIGN KEY ("model_id") REFERENCES "public"."ml_models"("id");



ALTER TABLE ONLY "public"."ml_rating_history"
    ADD CONSTRAINT "ml_rating_history_player_id_fkey" FOREIGN KEY ("player_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."ml_shadow_ratings"
    ADD CONSTRAINT "ml_shadow_ratings_player_id_fkey" FOREIGN KEY ("player_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."open_challenges"
    ADD CONSTRAINT "open_challenges_claimed_by_fkey" FOREIGN KEY ("claimed_by") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "public"."open_challenges"
    ADD CONSTRAINT "open_challenges_from_user_fkey" FOREIGN KEY ("from_user") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "public"."player_locations"
    ADD CONSTRAINT "player_locations_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_id_fkey" FOREIGN KEY ("id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."promo_code_submissions"
    ADD CONSTRAINT "promo_code_submissions_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."push_tokens"
    ADD CONSTRAINT "push_tokens_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."reports"
    ADD CONSTRAINT "reports_reported_id_fkey" FOREIGN KEY ("reported_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."reports"
    ADD CONSTRAINT "reports_reporter_id_fkey" FOREIGN KEY ("reporter_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."season_history"
    ADD CONSTRAINT "season_history_player_id_fkey" FOREIGN KEY ("player_id") REFERENCES "public"."profiles"("id");



CREATE POLICY "Users can cancel their own challenges" ON "public"."challenges" FOR DELETE USING (("auth"."uid"() = "from_user"));



CREATE POLICY "Users can delete their challenges" ON "public"."challenges" FOR DELETE USING (("auth"."uid"() = "from_user"));



CREATE POLICY "Users can insert challenges" ON "public"."challenges" FOR INSERT WITH CHECK (("auth"."uid"() = "from_user"));



CREATE POLICY "Users can insert own open challenges" ON "public"."open_challenges" FOR INSERT WITH CHECK (("auth"."uid"() = "from_user"));



CREATE POLICY "Users can insert own profile" ON "public"."profiles" FOR INSERT WITH CHECK (("auth"."uid"() = "id"));



CREATE POLICY "Users can insert their own feedback" ON "public"."feedback" FOR INSERT TO "authenticated" WITH CHECK (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can mark received messages as read" ON "public"."messages" FOR UPDATE TO "authenticated" USING (("auth"."uid"() = "to_user")) WITH CHECK (("auth"."uid"() = "to_user"));



CREATE POLICY "Users can read their own feedback" ON "public"."feedback" FOR SELECT TO "authenticated" USING (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can remove friendships" ON "public"."friendships" FOR DELETE TO "authenticated" USING ((("auth"."uid"() = "user_id") OR ("auth"."uid"() = "friend_id")));



CREATE POLICY "Users can respond to challenges" ON "public"."challenges" FOR UPDATE USING (("auth"."uid"() = "to_user"));



CREATE POLICY "Users can respond to friend requests" ON "public"."friendships" FOR UPDATE TO "authenticated" USING (("auth"."uid"() = "friend_id"));



CREATE POLICY "Users can send challenges" ON "public"."challenges" FOR INSERT WITH CHECK (("auth"."uid"() = "from_user"));



CREATE POLICY "Users can send friend requests" ON "public"."friendships" FOR INSERT TO "authenticated" WITH CHECK (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can update challenges they received" ON "public"."challenges" FOR UPDATE USING (("auth"."uid"() = "to_user"));



CREATE POLICY "Users can update own or claimed challenges" ON "public"."open_challenges" FOR UPDATE USING ((("auth"."uid"() = "from_user") OR ("auth"."uid"() = "claimed_by")));



CREATE POLICY "Users can update own profile" ON "public"."profiles" FOR UPDATE USING (("auth"."uid"() = "id"));



CREATE POLICY "Users can update their challenges" ON "public"."challenges" FOR UPDATE USING ((("auth"."uid"() = "from_user") OR ("auth"."uid"() = "to_user")));



CREATE POLICY "Users can view their own challenges" ON "public"."challenges" FOR SELECT USING ((("auth"."uid"() = "from_user") OR ("auth"."uid"() = "to_user")));



CREATE POLICY "Users can view their own friendships" ON "public"."friendships" FOR SELECT TO "authenticated" USING ((("auth"."uid"() = "user_id") OR ("auth"."uid"() = "friend_id")));



CREATE POLICY "Users can view their own messages" ON "public"."messages" FOR SELECT TO "authenticated" USING ((("auth"."uid"() = "from_user") OR ("auth"."uid"() = "to_user")));



CREATE POLICY "Users manage their own tokens" ON "public"."push_tokens" USING (("auth"."uid"() = "user_id"));



ALTER TABLE "public"."admin_actions" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."admin_suspensions" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."app_admins" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."app_settings" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."blocks" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "blocks_delete_self" ON "public"."blocks" FOR DELETE TO "authenticated" USING (("auth"."uid"() = "blocker_id"));



CREATE POLICY "blocks_insert_self" ON "public"."blocks" FOR INSERT TO "authenticated" WITH CHECK (("auth"."uid"() = "blocker_id"));



CREATE POLICY "blocks_select_involved" ON "public"."blocks" FOR SELECT TO "authenticated" USING ((("auth"."uid"() = "blocker_id") OR ("auth"."uid"() = "blocked_id")));



ALTER TABLE "public"."challenges" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "challenges create from self" ON "public"."challenges" FOR INSERT TO "authenticated" WITH CHECK (("from_user" = "auth"."uid"()));



CREATE POLICY "challenges read involved" ON "public"."challenges" FOR SELECT TO "authenticated" USING ((("from_user" = "auth"."uid"()) OR ("to_user" = "auth"."uid"())));



CREATE POLICY "challenges recipient update" ON "public"."challenges" FOR UPDATE TO "authenticated" USING ((("to_user" = "auth"."uid"()) OR ("from_user" = "auth"."uid"()))) WITH CHECK ((("to_user" = "auth"."uid"()) OR ("from_user" = "auth"."uid"())));



CREATE POLICY "challenges_insert_sender" ON "public"."challenges" FOR INSERT TO "authenticated" WITH CHECK (("auth"."uid"() = "from_user"));



CREATE POLICY "challenges_select_open_same_bracket" ON "public"."challenges" FOR SELECT TO "authenticated" USING ((("challenge_type" = 'open'::"text") AND (("from_user" = "auth"."uid"()) OR "public"."same_bracket_as_me"("from_user"))));



CREATE POLICY "challenges_select_participants" ON "public"."challenges" FOR SELECT TO "authenticated" USING ((("auth"."uid"() = "from_user") OR ("auth"."uid"() = "to_user")));



CREATE POLICY "challenges_update_participants" ON "public"."challenges" FOR UPDATE TO "authenticated" USING ((("auth"."uid"() = "from_user") OR ("auth"."uid"() = "to_user")));



ALTER TABLE "public"."doubles_admin_alerts" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."doubles_challenges" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "doubles_challenges_select_same_ladder" ON "public"."doubles_challenges" FOR SELECT TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."doubles_ladders" "l"
  WHERE (("l"."id" = "doubles_challenges"."ladder_id") AND ("l"."bracket" = "public"."doubles_bracket_of"("auth"."uid"()))))));



ALTER TABLE "public"."doubles_flex_challenges" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "doubles_flex_challenges_select_involved" ON "public"."doubles_flex_challenges" FOR SELECT TO "authenticated" USING ((("from_player" = "auth"."uid"()) OR ("to_player" = "auth"."uid"()) OR ("from_partner" = "auth"."uid"()) OR ("to_partner" = "auth"."uid"())));



ALTER TABLE "public"."doubles_flex_prefs" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "doubles_flex_prefs_own" ON "public"."doubles_flex_prefs" TO "authenticated" USING (("player_id" = "auth"."uid"())) WITH CHECK (("player_id" = "auth"."uid"()));



ALTER TABLE "public"."doubles_flex_requests" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "doubles_flex_requests_select_same_bracket" ON "public"."doubles_flex_requests" FOR SELECT TO "authenticated" USING ((("created_by" = "auth"."uid"()) OR ("partner_id" = "auth"."uid"()) OR ("bracket" = "public"."doubles_bracket_of"("auth"."uid"()))));



ALTER TABLE "public"."doubles_flex_responses" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "doubles_flex_responses_select_involved" ON "public"."doubles_flex_responses" FOR SELECT TO "authenticated" USING ((("responder_id" = "auth"."uid"()) OR ("partner_id" = "auth"."uid"()) OR (EXISTS ( SELECT 1
   FROM "public"."doubles_flex_requests" "r"
  WHERE (("r"."id" = "doubles_flex_responses"."request_id") AND (("r"."created_by" = "auth"."uid"()) OR ("r"."partner_id" = "auth"."uid"())))))));



ALTER TABLE "public"."doubles_ladders" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "doubles_ladders_select_own_bracket" ON "public"."doubles_ladders" FOR SELECT TO "authenticated" USING (("bracket" = "public"."doubles_bracket_of"("auth"."uid"())));



ALTER TABLE "public"."doubles_match_ratings" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "doubles_match_ratings_select_own" ON "public"."doubles_match_ratings" FOR SELECT TO "authenticated" USING (("rater_id" = "auth"."uid"()));



ALTER TABLE "public"."doubles_match_sets" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "doubles_match_sets_select_via_match" ON "public"."doubles_match_sets" FOR SELECT TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM ("public"."doubles_matches" "m"
     JOIN "public"."doubles_ladders" "l" ON (("l"."id" = "m"."ladder_id")))
  WHERE (("m"."id" = "doubles_match_sets"."match_id") AND ("l"."bracket" = "public"."doubles_bracket_of"("auth"."uid"()))))));



ALTER TABLE "public"."doubles_matches" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "doubles_matches_select_same_ladder" ON "public"."doubles_matches" FOR SELECT TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."doubles_ladders" "l"
  WHERE (("l"."id" = "doubles_matches"."ladder_id") AND ("l"."bracket" = "public"."doubles_bracket_of"("auth"."uid"()))))));



ALTER TABLE "public"."doubles_notifications" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "doubles_notifications_select_own" ON "public"."doubles_notifications" FOR SELECT TO "authenticated" USING (("recipient_id" = "auth"."uid"()));



ALTER TABLE "public"."doubles_sandbag_flags" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."doubles_season_reminders" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."doubles_seasons" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "doubles_seasons_select_own_bracket" ON "public"."doubles_seasons" FOR SELECT TO "authenticated" USING (("bracket" = "public"."doubles_bracket_of"("auth"."uid"())));



ALTER TABLE "public"."doubles_team_members" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "doubles_team_members_select_same_bracket" ON "public"."doubles_team_members" FOR SELECT TO "authenticated" USING ((("player_id" = "auth"."uid"()) OR ("public"."same_bracket_as_me"("player_id") AND (EXISTS ( SELECT 1
   FROM "public"."doubles_ladders" "l"
  WHERE (("l"."id" = "doubles_team_members"."ladder_id") AND ("l"."bracket" = "public"."doubles_bracket_of"("auth"."uid"()))))))));



ALTER TABLE "public"."doubles_teams" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "doubles_teams_select_same_ladder" ON "public"."doubles_teams" FOR SELECT TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."doubles_ladders" "l"
  WHERE (("l"."id" = "doubles_teams"."ladder_id") AND ("l"."bracket" = "public"."doubles_bracket_of"("auth"."uid"()))))));



ALTER TABLE "public"."family_groups" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "family_groups_delete" ON "public"."family_groups" FOR DELETE TO "authenticated" USING (("owner_id" = "auth"."uid"()));



CREATE POLICY "family_groups_insert" ON "public"."family_groups" FOR INSERT TO "authenticated" WITH CHECK (("owner_id" = "auth"."uid"()));



CREATE POLICY "family_groups_select" ON "public"."family_groups" FOR SELECT TO "authenticated" USING ((("owner_id" = "auth"."uid"()) OR "public"."is_family_member"("id")));



CREATE POLICY "family_groups_update" ON "public"."family_groups" FOR UPDATE TO "authenticated" USING (("owner_id" = "auth"."uid"())) WITH CHECK (("owner_id" = "auth"."uid"()));



ALTER TABLE "public"."family_members" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "family_members_delete" ON "public"."family_members" FOR DELETE TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."family_groups" "fg"
  WHERE (("fg"."id" = "family_members"."family_id") AND ("fg"."owner_id" = "auth"."uid"())))));



CREATE POLICY "family_members_insert" ON "public"."family_members" FOR INSERT TO "authenticated" WITH CHECK ((("user_id" = "auth"."uid"()) AND ("role" = 'owner'::"text") AND (EXISTS ( SELECT 1
   FROM "public"."family_groups" "fg"
  WHERE (("fg"."id" = "family_members"."family_id") AND ("fg"."owner_id" = "auth"."uid"()))))));



CREATE POLICY "family_members_select" ON "public"."family_members" FOR SELECT TO "authenticated" USING ((("user_id" = "auth"."uid"()) OR "public"."is_family_member"("family_id")));



ALTER TABLE "public"."family_transfers" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."feedback" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."friend_invites" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."friendships" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."invite_claims" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "locations update own" ON "public"."player_locations" FOR UPDATE TO "authenticated" USING (("user_id" = "auth"."uid"())) WITH CHECK (("user_id" = "auth"."uid"()));



CREATE POLICY "locations upsert own" ON "public"."player_locations" FOR INSERT TO "authenticated" WITH CHECK (("user_id" = "auth"."uid"()));



CREATE POLICY "locations_insert_self" ON "public"."player_locations" FOR INSERT TO "authenticated" WITH CHECK (("auth"."uid"() = "user_id"));



CREATE POLICY "locations_select_self" ON "public"."player_locations" FOR SELECT TO "authenticated" USING (("user_id" = "auth"."uid"()));



CREATE POLICY "locations_update_self" ON "public"."player_locations" FOR UPDATE TO "authenticated" USING (("auth"."uid"() = "user_id"));



ALTER TABLE "public"."matches" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "matches_delete_self_logged" ON "public"."matches" FOR DELETE USING ((("is_self_logged" = true) AND ("auth"."uid"() = "reported_by")));



CREATE POLICY "matches_insert_reporter" ON "public"."matches" FOR INSERT TO "authenticated" WITH CHECK (("auth"."uid"() = "reported_by"));



CREATE POLICY "matches_select_scoped" ON "public"."matches" FOR SELECT TO "authenticated" USING ((((("auth"."uid"() = "p1") OR ("auth"."uid"() = "p2")) OR ("auth"."uid"() = "reported_by")) OR ((("p1" IS NULL) OR "public"."same_bracket_as_me"("p1") OR "public"."shares_family_with_me"("p1")) AND (("p2" IS NULL) OR "public"."same_bracket_as_me"("p2") OR "public"."shares_family_with_me"("p2")))));



CREATE POLICY "matches_update_participants" ON "public"."matches" FOR UPDATE TO "authenticated" USING ((("auth"."uid"() = "p1") OR ("auth"."uid"() = "p2")));



ALTER TABLE "public"."messages" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "messages_insert_not_blocked" ON "public"."messages" FOR INSERT TO "authenticated" WITH CHECK ((("from_user" = "auth"."uid"()) AND (NOT (EXISTS ( SELECT 1
   FROM "public"."blocks" "b"
  WHERE ((("b"."blocker_id" = "messages"."to_user") AND ("b"."blocked_id" = "auth"."uid"())) OR (("b"."blocker_id" = "auth"."uid"()) AND ("b"."blocked_id" = "messages"."to_user")))))) AND "public"."can_message"("to_user")));



ALTER TABLE "public"."ml_forecasts" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."ml_models" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."ml_rating_history" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."ml_shadow_ratings" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."open_challenges" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "open_challenges_select_participants" ON "public"."open_challenges" FOR SELECT TO "authenticated" USING ((("auth"."uid"() = "from_user") OR ("auth"."uid"() = "claimed_by")));



ALTER TABLE "public"."player_locations" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."profiles" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "profiles insert own" ON "public"."profiles" FOR INSERT TO "authenticated" WITH CHECK (("id" = "auth"."uid"()));



CREATE POLICY "profiles update own" ON "public"."profiles" FOR UPDATE TO "authenticated" USING (("id" = "auth"."uid"())) WITH CHECK (("id" = "auth"."uid"()));



CREATE POLICY "profiles_insert_self" ON "public"."profiles" FOR INSERT TO "authenticated" WITH CHECK (("auth"."uid"() = "id"));



CREATE POLICY "profiles_select_scoped" ON "public"."profiles" FOR SELECT TO "authenticated" USING ((("id" = "auth"."uid"()) OR "public"."shares_family_with_me"("id") OR "public"."same_bracket_as_me"("id")));



CREATE POLICY "profiles_update_self" ON "public"."profiles" FOR UPDATE TO "authenticated" USING (("auth"."uid"() = "id"));



ALTER TABLE "public"."promo_code_submissions" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."push_tokens" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."reports" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "reports_insert_self" ON "public"."reports" FOR INSERT TO "authenticated" WITH CHECK (("auth"."uid"() = "reporter_id"));



CREATE POLICY "reports_select_own" ON "public"."reports" FOR SELECT TO "authenticated" USING (("auth"."uid"() = "reporter_id"));



ALTER TABLE "public"."season_history" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."singles_seasons" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "singles_seasons_read" ON "public"."singles_seasons" FOR SELECT TO "authenticated" USING (true);



ALTER TABLE "public"."storekit_events" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "users insert own promo codes" ON "public"."promo_code_submissions" FOR INSERT TO "authenticated" WITH CHECK (("auth"."uid"() = "user_id"));





ALTER PUBLICATION "supabase_realtime" OWNER TO "postgres";








GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";



GRANT ALL ON FUNCTION "public"."box2d_in"("cstring") TO "postgres";
GRANT ALL ON FUNCTION "public"."box2d_in"("cstring") TO "anon";
GRANT ALL ON FUNCTION "public"."box2d_in"("cstring") TO "authenticated";
GRANT ALL ON FUNCTION "public"."box2d_in"("cstring") TO "service_role";



GRANT ALL ON FUNCTION "public"."box2d_out"("public"."box2d") TO "postgres";
GRANT ALL ON FUNCTION "public"."box2d_out"("public"."box2d") TO "anon";
GRANT ALL ON FUNCTION "public"."box2d_out"("public"."box2d") TO "authenticated";
GRANT ALL ON FUNCTION "public"."box2d_out"("public"."box2d") TO "service_role";



GRANT ALL ON FUNCTION "public"."box2df_in"("cstring") TO "postgres";
GRANT ALL ON FUNCTION "public"."box2df_in"("cstring") TO "anon";
GRANT ALL ON FUNCTION "public"."box2df_in"("cstring") TO "authenticated";
GRANT ALL ON FUNCTION "public"."box2df_in"("cstring") TO "service_role";



GRANT ALL ON FUNCTION "public"."box2df_out"("public"."box2df") TO "postgres";
GRANT ALL ON FUNCTION "public"."box2df_out"("public"."box2df") TO "anon";
GRANT ALL ON FUNCTION "public"."box2df_out"("public"."box2df") TO "authenticated";
GRANT ALL ON FUNCTION "public"."box2df_out"("public"."box2df") TO "service_role";



GRANT ALL ON FUNCTION "public"."box3d_in"("cstring") TO "postgres";
GRANT ALL ON FUNCTION "public"."box3d_in"("cstring") TO "anon";
GRANT ALL ON FUNCTION "public"."box3d_in"("cstring") TO "authenticated";
GRANT ALL ON FUNCTION "public"."box3d_in"("cstring") TO "service_role";



GRANT ALL ON FUNCTION "public"."box3d_out"("public"."box3d") TO "postgres";
GRANT ALL ON FUNCTION "public"."box3d_out"("public"."box3d") TO "anon";
GRANT ALL ON FUNCTION "public"."box3d_out"("public"."box3d") TO "authenticated";
GRANT ALL ON FUNCTION "public"."box3d_out"("public"."box3d") TO "service_role";



GRANT ALL ON FUNCTION "public"."citextin"("cstring") TO "postgres";
GRANT ALL ON FUNCTION "public"."citextin"("cstring") TO "anon";
GRANT ALL ON FUNCTION "public"."citextin"("cstring") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citextin"("cstring") TO "service_role";



GRANT ALL ON FUNCTION "public"."citextout"("public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."citextout"("public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."citextout"("public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citextout"("public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."citextrecv"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."citextrecv"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."citextrecv"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citextrecv"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."citextsend"("public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."citextsend"("public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."citextsend"("public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citextsend"("public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_analyze"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_analyze"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_analyze"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_analyze"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_in"("cstring", "oid", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_in"("cstring", "oid", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."geography_in"("cstring", "oid", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_in"("cstring", "oid", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_out"("public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_out"("public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_out"("public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_out"("public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_recv"("internal", "oid", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_recv"("internal", "oid", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."geography_recv"("internal", "oid", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_recv"("internal", "oid", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_send"("public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_send"("public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_send"("public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_send"("public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_typmod_in"("cstring"[]) TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_typmod_in"("cstring"[]) TO "anon";
GRANT ALL ON FUNCTION "public"."geography_typmod_in"("cstring"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_typmod_in"("cstring"[]) TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_typmod_out"(integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_typmod_out"(integer) TO "anon";
GRANT ALL ON FUNCTION "public"."geography_typmod_out"(integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_typmod_out"(integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_analyze"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_analyze"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_analyze"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_analyze"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_in"("cstring") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_in"("cstring") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_in"("cstring") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_in"("cstring") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_out"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_out"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_out"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_out"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_recv"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_recv"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_recv"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_recv"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_send"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_send"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_send"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_send"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_typmod_in"("cstring"[]) TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_typmod_in"("cstring"[]) TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_typmod_in"("cstring"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_typmod_in"("cstring"[]) TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_typmod_out"(integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_typmod_out"(integer) TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_typmod_out"(integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_typmod_out"(integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."gidx_in"("cstring") TO "postgres";
GRANT ALL ON FUNCTION "public"."gidx_in"("cstring") TO "anon";
GRANT ALL ON FUNCTION "public"."gidx_in"("cstring") TO "authenticated";
GRANT ALL ON FUNCTION "public"."gidx_in"("cstring") TO "service_role";



GRANT ALL ON FUNCTION "public"."gidx_out"("public"."gidx") TO "postgres";
GRANT ALL ON FUNCTION "public"."gidx_out"("public"."gidx") TO "anon";
GRANT ALL ON FUNCTION "public"."gidx_out"("public"."gidx") TO "authenticated";
GRANT ALL ON FUNCTION "public"."gidx_out"("public"."gidx") TO "service_role";



GRANT ALL ON FUNCTION "public"."spheroid_in"("cstring") TO "postgres";
GRANT ALL ON FUNCTION "public"."spheroid_in"("cstring") TO "anon";
GRANT ALL ON FUNCTION "public"."spheroid_in"("cstring") TO "authenticated";
GRANT ALL ON FUNCTION "public"."spheroid_in"("cstring") TO "service_role";



GRANT ALL ON FUNCTION "public"."spheroid_out"("public"."spheroid") TO "postgres";
GRANT ALL ON FUNCTION "public"."spheroid_out"("public"."spheroid") TO "anon";
GRANT ALL ON FUNCTION "public"."spheroid_out"("public"."spheroid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."spheroid_out"("public"."spheroid") TO "service_role";



GRANT ALL ON FUNCTION "public"."citext"(boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."citext"(boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."citext"(boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."citext"(boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."box3d"("public"."box2d") TO "postgres";
GRANT ALL ON FUNCTION "public"."box3d"("public"."box2d") TO "anon";
GRANT ALL ON FUNCTION "public"."box3d"("public"."box2d") TO "authenticated";
GRANT ALL ON FUNCTION "public"."box3d"("public"."box2d") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry"("public"."box2d") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry"("public"."box2d") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry"("public"."box2d") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry"("public"."box2d") TO "service_role";



GRANT ALL ON FUNCTION "public"."box"("public"."box3d") TO "postgres";
GRANT ALL ON FUNCTION "public"."box"("public"."box3d") TO "anon";
GRANT ALL ON FUNCTION "public"."box"("public"."box3d") TO "authenticated";
GRANT ALL ON FUNCTION "public"."box"("public"."box3d") TO "service_role";



GRANT ALL ON FUNCTION "public"."box2d"("public"."box3d") TO "postgres";
GRANT ALL ON FUNCTION "public"."box2d"("public"."box3d") TO "anon";
GRANT ALL ON FUNCTION "public"."box2d"("public"."box3d") TO "authenticated";
GRANT ALL ON FUNCTION "public"."box2d"("public"."box3d") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry"("public"."box3d") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry"("public"."box3d") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry"("public"."box3d") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry"("public"."box3d") TO "service_role";



GRANT ALL ON FUNCTION "public"."citext"(character) TO "postgres";
GRANT ALL ON FUNCTION "public"."citext"(character) TO "anon";
GRANT ALL ON FUNCTION "public"."citext"(character) TO "authenticated";
GRANT ALL ON FUNCTION "public"."citext"(character) TO "service_role";



GRANT ALL ON FUNCTION "public"."geography"("bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography"("bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."geography"("bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography"("bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry"("bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry"("bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry"("bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry"("bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."bytea"("public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."bytea"("public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."bytea"("public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."bytea"("public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography"("public"."geography", integer, boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."geography"("public"."geography", integer, boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."geography"("public"."geography", integer, boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography"("public"."geography", integer, boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry"("public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry"("public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry"("public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry"("public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."box"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."box"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."box"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."box"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."box2d"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."box2d"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."box2d"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."box2d"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."box3d"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."box3d"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."box3d"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."box3d"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."bytea"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."bytea"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."bytea"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."bytea"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geography"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry"("public"."geometry", integer, boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry"("public"."geometry", integer, boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."geometry"("public"."geometry", integer, boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry"("public"."geometry", integer, boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."json"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."json"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."json"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."json"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."jsonb"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."jsonb"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."jsonb"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."jsonb"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."path"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."path"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."path"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."path"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."point"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."point"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."point"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."point"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."polygon"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."polygon"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."polygon"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."polygon"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."text"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."text"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."text"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."text"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."citext"("inet") TO "postgres";
GRANT ALL ON FUNCTION "public"."citext"("inet") TO "anon";
GRANT ALL ON FUNCTION "public"."citext"("inet") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citext"("inet") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry"("path") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry"("path") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry"("path") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry"("path") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry"("point") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry"("point") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry"("point") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry"("point") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry"("polygon") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry"("polygon") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry"("polygon") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry"("polygon") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry"("text") TO "service_role";











































































































































































GRANT ALL ON FUNCTION "public"."_postgis_deprecate"("oldname" "text", "newname" "text", "version" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."_postgis_deprecate"("oldname" "text", "newname" "text", "version" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."_postgis_deprecate"("oldname" "text", "newname" "text", "version" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_postgis_deprecate"("oldname" "text", "newname" "text", "version" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."_postgis_index_extent"("tbl" "regclass", "col" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."_postgis_index_extent"("tbl" "regclass", "col" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."_postgis_index_extent"("tbl" "regclass", "col" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_postgis_index_extent"("tbl" "regclass", "col" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."_postgis_join_selectivity"("regclass", "text", "regclass", "text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."_postgis_join_selectivity"("regclass", "text", "regclass", "text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."_postgis_join_selectivity"("regclass", "text", "regclass", "text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_postgis_join_selectivity"("regclass", "text", "regclass", "text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."_postgis_pgsql_version"() TO "postgres";
GRANT ALL ON FUNCTION "public"."_postgis_pgsql_version"() TO "anon";
GRANT ALL ON FUNCTION "public"."_postgis_pgsql_version"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."_postgis_pgsql_version"() TO "service_role";



GRANT ALL ON FUNCTION "public"."_postgis_scripts_pgsql_version"() TO "postgres";
GRANT ALL ON FUNCTION "public"."_postgis_scripts_pgsql_version"() TO "anon";
GRANT ALL ON FUNCTION "public"."_postgis_scripts_pgsql_version"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."_postgis_scripts_pgsql_version"() TO "service_role";



GRANT ALL ON FUNCTION "public"."_postgis_selectivity"("tbl" "regclass", "att_name" "text", "geom" "public"."geometry", "mode" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."_postgis_selectivity"("tbl" "regclass", "att_name" "text", "geom" "public"."geometry", "mode" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."_postgis_selectivity"("tbl" "regclass", "att_name" "text", "geom" "public"."geometry", "mode" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_postgis_selectivity"("tbl" "regclass", "att_name" "text", "geom" "public"."geometry", "mode" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."_postgis_stats"("tbl" "regclass", "att_name" "text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."_postgis_stats"("tbl" "regclass", "att_name" "text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."_postgis_stats"("tbl" "regclass", "att_name" "text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_postgis_stats"("tbl" "regclass", "att_name" "text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_3ddfullywithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_3ddfullywithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."_st_3ddfullywithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_3ddfullywithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_3ddwithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_3ddwithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."_st_3ddwithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_3ddwithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_3dintersects"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_3dintersects"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_3dintersects"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_3dintersects"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_asgml"(integer, "public"."geometry", integer, integer, "text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_asgml"(integer, "public"."geometry", integer, integer, "text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_asgml"(integer, "public"."geometry", integer, integer, "text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_asgml"(integer, "public"."geometry", integer, integer, "text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_asx3d"(integer, "public"."geometry", integer, integer, "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_asx3d"(integer, "public"."geometry", integer, integer, "text") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_asx3d"(integer, "public"."geometry", integer, integer, "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_asx3d"(integer, "public"."geometry", integer, integer, "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_bestsrid"("public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_bestsrid"("public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_bestsrid"("public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_bestsrid"("public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_bestsrid"("public"."geography", "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_bestsrid"("public"."geography", "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_bestsrid"("public"."geography", "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_bestsrid"("public"."geography", "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_contains"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_contains"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_contains"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_contains"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_containsproperly"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_containsproperly"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_containsproperly"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_containsproperly"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_coveredby"("geog1" "public"."geography", "geog2" "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_coveredby"("geog1" "public"."geography", "geog2" "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_coveredby"("geog1" "public"."geography", "geog2" "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_coveredby"("geog1" "public"."geography", "geog2" "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_coveredby"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_coveredby"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_coveredby"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_coveredby"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_covers"("geog1" "public"."geography", "geog2" "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_covers"("geog1" "public"."geography", "geog2" "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_covers"("geog1" "public"."geography", "geog2" "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_covers"("geog1" "public"."geography", "geog2" "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_covers"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_covers"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_covers"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_covers"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_crosses"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_crosses"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_crosses"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_crosses"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_dfullywithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_dfullywithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."_st_dfullywithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_dfullywithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_distancetree"("public"."geography", "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_distancetree"("public"."geography", "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_distancetree"("public"."geography", "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_distancetree"("public"."geography", "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_distancetree"("public"."geography", "public"."geography", double precision, boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_distancetree"("public"."geography", "public"."geography", double precision, boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."_st_distancetree"("public"."geography", "public"."geography", double precision, boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_distancetree"("public"."geography", "public"."geography", double precision, boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_distanceuncached"("public"."geography", "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_distanceuncached"("public"."geography", "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_distanceuncached"("public"."geography", "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_distanceuncached"("public"."geography", "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_distanceuncached"("public"."geography", "public"."geography", boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_distanceuncached"("public"."geography", "public"."geography", boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."_st_distanceuncached"("public"."geography", "public"."geography", boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_distanceuncached"("public"."geography", "public"."geography", boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_distanceuncached"("public"."geography", "public"."geography", double precision, boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_distanceuncached"("public"."geography", "public"."geography", double precision, boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."_st_distanceuncached"("public"."geography", "public"."geography", double precision, boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_distanceuncached"("public"."geography", "public"."geography", double precision, boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_dwithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_dwithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."_st_dwithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_dwithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_dwithin"("geog1" "public"."geography", "geog2" "public"."geography", "tolerance" double precision, "use_spheroid" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_dwithin"("geog1" "public"."geography", "geog2" "public"."geography", "tolerance" double precision, "use_spheroid" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."_st_dwithin"("geog1" "public"."geography", "geog2" "public"."geography", "tolerance" double precision, "use_spheroid" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_dwithin"("geog1" "public"."geography", "geog2" "public"."geography", "tolerance" double precision, "use_spheroid" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_dwithinuncached"("public"."geography", "public"."geography", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_dwithinuncached"("public"."geography", "public"."geography", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."_st_dwithinuncached"("public"."geography", "public"."geography", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_dwithinuncached"("public"."geography", "public"."geography", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_dwithinuncached"("public"."geography", "public"."geography", double precision, boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_dwithinuncached"("public"."geography", "public"."geography", double precision, boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."_st_dwithinuncached"("public"."geography", "public"."geography", double precision, boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_dwithinuncached"("public"."geography", "public"."geography", double precision, boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_equals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_equals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_equals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_equals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_expand"("public"."geography", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_expand"("public"."geography", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."_st_expand"("public"."geography", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_expand"("public"."geography", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_geomfromgml"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_geomfromgml"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."_st_geomfromgml"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_geomfromgml"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_intersects"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_intersects"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_intersects"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_intersects"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_linecrossingdirection"("line1" "public"."geometry", "line2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_linecrossingdirection"("line1" "public"."geometry", "line2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_linecrossingdirection"("line1" "public"."geometry", "line2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_linecrossingdirection"("line1" "public"."geometry", "line2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_longestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_longestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_longestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_longestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_maxdistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_maxdistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_maxdistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_maxdistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_orderingequals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_orderingequals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_orderingequals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_orderingequals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_overlaps"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_overlaps"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_overlaps"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_overlaps"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_pointoutside"("public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_pointoutside"("public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_pointoutside"("public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_pointoutside"("public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_sortablehash"("geom" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_sortablehash"("geom" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_sortablehash"("geom" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_sortablehash"("geom" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_touches"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_touches"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_touches"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_touches"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_voronoi"("g1" "public"."geometry", "clip" "public"."geometry", "tolerance" double precision, "return_polygons" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_voronoi"("g1" "public"."geometry", "clip" "public"."geometry", "tolerance" double precision, "return_polygons" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."_st_voronoi"("g1" "public"."geometry", "clip" "public"."geometry", "tolerance" double precision, "return_polygons" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_voronoi"("g1" "public"."geometry", "clip" "public"."geometry", "tolerance" double precision, "return_polygons" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."_st_within"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."_st_within"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."_st_within"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_st_within"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."accept_counter_challenge"("p_challenge_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."accept_counter_challenge"("p_challenge_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."accept_counter_challenge"("p_challenge_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."accept_open_challenge"("p_challenge_id" "uuid", "p_user_id" "uuid", "p_chosen_time" timestamp with time zone, "p_chosen_end_time" timestamp with time zone) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."accept_open_challenge"("p_challenge_id" "uuid", "p_user_id" "uuid", "p_chosen_time" timestamp with time zone, "p_chosen_end_time" timestamp with time zone) TO "authenticated";
GRANT ALL ON FUNCTION "public"."accept_open_challenge"("p_challenge_id" "uuid", "p_user_id" "uuid", "p_chosen_time" timestamp with time zone, "p_chosen_end_time" timestamp with time zone) TO "service_role";



REVOKE ALL ON FUNCTION "public"."accept_terms"("p_for_user" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."accept_terms"("p_for_user" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."accept_terms"("p_for_user" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."addauth"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."addauth"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."addauth"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."addauth"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."addgeometrycolumn"("table_name" character varying, "column_name" character varying, "new_srid" integer, "new_type" character varying, "new_dim" integer, "use_typmod" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."addgeometrycolumn"("table_name" character varying, "column_name" character varying, "new_srid" integer, "new_type" character varying, "new_dim" integer, "use_typmod" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."addgeometrycolumn"("table_name" character varying, "column_name" character varying, "new_srid" integer, "new_type" character varying, "new_dim" integer, "use_typmod" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."addgeometrycolumn"("table_name" character varying, "column_name" character varying, "new_srid" integer, "new_type" character varying, "new_dim" integer, "use_typmod" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."addgeometrycolumn"("schema_name" character varying, "table_name" character varying, "column_name" character varying, "new_srid" integer, "new_type" character varying, "new_dim" integer, "use_typmod" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."addgeometrycolumn"("schema_name" character varying, "table_name" character varying, "column_name" character varying, "new_srid" integer, "new_type" character varying, "new_dim" integer, "use_typmod" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."addgeometrycolumn"("schema_name" character varying, "table_name" character varying, "column_name" character varying, "new_srid" integer, "new_type" character varying, "new_dim" integer, "use_typmod" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."addgeometrycolumn"("schema_name" character varying, "table_name" character varying, "column_name" character varying, "new_srid" integer, "new_type" character varying, "new_dim" integer, "use_typmod" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."addgeometrycolumn"("catalog_name" character varying, "schema_name" character varying, "table_name" character varying, "column_name" character varying, "new_srid_in" integer, "new_type" character varying, "new_dim" integer, "use_typmod" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."addgeometrycolumn"("catalog_name" character varying, "schema_name" character varying, "table_name" character varying, "column_name" character varying, "new_srid_in" integer, "new_type" character varying, "new_dim" integer, "use_typmod" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."addgeometrycolumn"("catalog_name" character varying, "schema_name" character varying, "table_name" character varying, "column_name" character varying, "new_srid_in" integer, "new_type" character varying, "new_dim" integer, "use_typmod" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."addgeometrycolumn"("catalog_name" character varying, "schema_name" character varying, "table_name" character varying, "column_name" character varying, "new_srid_in" integer, "new_type" character varying, "new_dim" integer, "use_typmod" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_accept_proposed_score"("p_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_accept_proposed_score"("p_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_accept_proposed_score"("p_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_ack_alert"("p_alert" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_ack_alert"("p_alert" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_ack_alert"("p_alert" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_activity"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_activity"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_activity"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_add_ladder"("p_season" "uuid", "p_region" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_add_ladder"("p_season" "uuid", "p_region" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_add_ladder"("p_season" "uuid", "p_region" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_alerts"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_alerts"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_alerts"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_announce"("p_audience" "text", "p_city" "text", "p_player" "uuid", "p_title" "text", "p_body" "text", "p_send" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_announce"("p_audience" "text", "p_city" "text", "p_player" "uuid", "p_title" "text", "p_body" "text", "p_send" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_announce"("p_audience" "text", "p_city" "text", "p_player" "uuid", "p_title" "text", "p_body" "text", "p_send" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_cancel_challenge"("p_id" "uuid", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_cancel_challenge"("p_id" "uuid", "p_reason" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_cancel_challenge"("p_id" "uuid", "p_reason" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_cancel_doubles_challenge"("p_id" "uuid", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_cancel_doubles_challenge"("p_id" "uuid", "p_reason" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_cancel_doubles_challenge"("p_id" "uuid", "p_reason" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_cancel_flex"("p_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_cancel_flex"("p_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_cancel_flex"("p_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_create_doubles_season"("p_name" "text", "p_bracket" "text", "p_registration_opens_on" "date", "p_registration_closes_on" "date", "p_late_registration_ends_on" "date", "p_starts_on" "date", "p_ends_on" "date", "p_regions" "text"[], "p_managed" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_create_doubles_season"("p_name" "text", "p_bracket" "text", "p_registration_opens_on" "date", "p_registration_closes_on" "date", "p_late_registration_ends_on" "date", "p_starts_on" "date", "p_ends_on" "date", "p_regions" "text"[], "p_managed" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_create_doubles_season"("p_name" "text", "p_bracket" "text", "p_registration_opens_on" "date", "p_registration_closes_on" "date", "p_late_registration_ends_on" "date", "p_starts_on" "date", "p_ends_on" "date", "p_regions" "text"[], "p_managed" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_dashboard"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_dashboard"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_dashboard"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_delete_singles_season"("p_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_delete_singles_season"("p_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_delete_singles_season"("p_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_doubles_matches"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_doubles_matches"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_doubles_matches"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_doubles_teams"("p_season" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_doubles_teams"("p_season" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_doubles_teams"("p_season" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_feedback"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_feedback"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_feedback"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_find_players"("p_q" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_find_players"("p_q" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_find_players"("p_q" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_flex_requests"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_flex_requests"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_flex_requests"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_get_setting"("p_key" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_get_setting"("p_key" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_get_setting"("p_key" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_guard"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_guard"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_guard"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_kids_turning_18"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_kids_turning_18"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_kids_turning_18"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_launch_season"("p_name" "text", "p_starts_on" "date", "p_regions" "text"[]) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_launch_season"("p_name" "text", "p_starts_on" "date", "p_regions" "text"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_launch_season"("p_name" "text", "p_starts_on" "date", "p_regions" "text"[]) TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_log"("p_action" "text", "p_target" "text", "p_detail" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_log"("p_action" "text", "p_target" "text", "p_detail" "jsonb") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_ml_scoreboard"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_ml_scoreboard"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_ml_scoreboard"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_player"("p_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_player"("p_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_player"("p_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_player_flags"("p_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_player_flags"("p_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_player_flags"("p_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_remove_team_member"("p_member" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_remove_team_member"("p_member" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_remove_team_member"("p_member" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_reports"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_reports"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_reports"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_resolve_report"("p_id" "uuid", "p_note" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_resolve_report"("p_id" "uuid", "p_note" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_resolve_report"("p_id" "uuid", "p_note" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_run_season_tick"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_run_season_tick"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_run_season_tick"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_sandbag_summary"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_sandbag_summary"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_sandbag_summary"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_save_singles_season"("p_id" "uuid", "p_name" "text", "p_starts_on" "date", "p_ends_on" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_save_singles_season"("p_id" "uuid", "p_name" "text", "p_starts_on" "date", "p_ends_on" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_save_singles_season"("p_id" "uuid", "p_name" "text", "p_starts_on" "date", "p_ends_on" "date") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_seasons"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_seasons"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_seasons"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_set_admin"("p_id" "uuid", "p_on" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_set_admin"("p_id" "uuid", "p_on" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_set_admin"("p_id" "uuid", "p_on" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_set_season_managed"("p_season" "uuid", "p_managed" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_set_season_managed"("p_season" "uuid", "p_managed" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_set_season_managed"("p_season" "uuid", "p_managed" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_set_season_state"("p_season" "uuid", "p_state" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_set_season_state"("p_season" "uuid", "p_state" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_set_season_state"("p_season" "uuid", "p_state" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_set_setting"("p_key" "text", "p_value" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_set_setting"("p_key" "text", "p_value" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_set_setting"("p_key" "text", "p_value" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_shift_season"("p_season" "uuid", "p_days" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_shift_season"("p_season" "uuid", "p_days" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_shift_season"("p_season" "uuid", "p_days" integer) TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_singles_challenges"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_singles_challenges"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_singles_challenges"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_singles_matches"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_singles_matches"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_singles_matches"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_singles_seasons"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_singles_seasons"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_singles_seasons"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_suspend_player"("p_id" "uuid", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_suspend_player"("p_id" "uuid", "p_reason" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_suspend_player"("p_id" "uuid", "p_reason" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_unsuspend_player"("p_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_unsuspend_player"("p_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_unsuspend_player"("p_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_update_doubles_season"("p_id" "uuid", "p_name" "text", "p_registration_opens_on" "date", "p_registration_closes_on" "date", "p_late_registration_ends_on" "date", "p_starts_on" "date", "p_ends_on" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_update_doubles_season"("p_id" "uuid", "p_name" "text", "p_registration_opens_on" "date", "p_registration_closes_on" "date", "p_late_registration_ends_on" "date", "p_starts_on" "date", "p_ends_on" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_update_doubles_season"("p_id" "uuid", "p_name" "text", "p_registration_opens_on" "date", "p_registration_closes_on" "date", "p_late_registration_ends_on" "date", "p_starts_on" "date", "p_ends_on" "date") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_update_player"("p_id" "uuid", "p_patch" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_update_player"("p_id" "uuid", "p_patch" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_update_player"("p_id" "uuid", "p_patch" "jsonb") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_update_team"("p_id" "uuid", "p_name" "text", "p_state" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_update_team"("p_id" "uuid", "p_name" "text", "p_state" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_update_team"("p_id" "uuid", "p_name" "text", "p_state" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_void_doubles_match"("p_id" "uuid", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_void_doubles_match"("p_id" "uuid", "p_reason" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_void_doubles_match"("p_id" "uuid", "p_reason" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_void_match"("p_id" "uuid", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_void_match"("p_id" "uuid", "p_reason" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_void_match"("p_id" "uuid", "p_reason" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."adult_transition_status"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."adult_transition_status"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."adult_transition_status"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."app_is_admin"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."app_is_admin"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."app_is_admin"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."app_require_admin"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."app_require_admin"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."apply_activity_decay"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."apply_activity_decay"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."auth_email_taken"("p_email" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."auth_email_taken"("p_email" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."auto_accept_stale_scores"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."auto_accept_stale_scores"() TO "service_role";



GRANT ALL ON FUNCTION "public"."box3dtobox"("public"."box3d") TO "postgres";
GRANT ALL ON FUNCTION "public"."box3dtobox"("public"."box3d") TO "anon";
GRANT ALL ON FUNCTION "public"."box3dtobox"("public"."box3d") TO "authenticated";
GRANT ALL ON FUNCTION "public"."box3dtobox"("public"."box3d") TO "service_role";



REVOKE ALL ON FUNCTION "public"."can_message"("p_target" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."can_message"("p_target" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."can_message"("p_target" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."challenges_guard_client_update"() TO "anon";
GRANT ALL ON FUNCTION "public"."challenges_guard_client_update"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."challenges_guard_client_update"() TO "service_role";



GRANT ALL ON FUNCTION "public"."checkauth"("text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."checkauth"("text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."checkauth"("text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."checkauth"("text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."checkauth"("text", "text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."checkauth"("text", "text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."checkauth"("text", "text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."checkauth"("text", "text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."checkauthtrigger"() TO "postgres";
GRANT ALL ON FUNCTION "public"."checkauthtrigger"() TO "anon";
GRANT ALL ON FUNCTION "public"."checkauthtrigger"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."checkauthtrigger"() TO "service_role";



GRANT ALL ON FUNCTION "public"."citext_cmp"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."citext_cmp"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."citext_cmp"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citext_cmp"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."citext_eq"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."citext_eq"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."citext_eq"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citext_eq"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."citext_ge"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."citext_ge"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."citext_ge"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citext_ge"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."citext_gt"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."citext_gt"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."citext_gt"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citext_gt"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."citext_hash"("public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."citext_hash"("public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."citext_hash"("public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citext_hash"("public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."citext_hash_extended"("public"."citext", bigint) TO "postgres";
GRANT ALL ON FUNCTION "public"."citext_hash_extended"("public"."citext", bigint) TO "anon";
GRANT ALL ON FUNCTION "public"."citext_hash_extended"("public"."citext", bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."citext_hash_extended"("public"."citext", bigint) TO "service_role";



GRANT ALL ON FUNCTION "public"."citext_larger"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."citext_larger"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."citext_larger"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citext_larger"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."citext_le"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."citext_le"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."citext_le"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citext_le"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."citext_lt"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."citext_lt"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."citext_lt"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citext_lt"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."citext_ne"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."citext_ne"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."citext_ne"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citext_ne"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."citext_pattern_cmp"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."citext_pattern_cmp"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."citext_pattern_cmp"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citext_pattern_cmp"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."citext_pattern_ge"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."citext_pattern_ge"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."citext_pattern_ge"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citext_pattern_ge"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."citext_pattern_gt"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."citext_pattern_gt"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."citext_pattern_gt"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citext_pattern_gt"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."citext_pattern_le"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."citext_pattern_le"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."citext_pattern_le"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citext_pattern_le"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."citext_pattern_lt"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."citext_pattern_lt"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."citext_pattern_lt"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citext_pattern_lt"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."citext_smaller"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."citext_smaller"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."citext_smaller"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."citext_smaller"("public"."citext", "public"."citext") TO "service_role";



REVOKE ALL ON FUNCTION "public"."claim_push_token"("p_token" "text", "p_platform" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."claim_push_token"("p_token" "text", "p_platform" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."claim_push_token"("p_token" "text", "p_platform" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."complete_adult_transition"("p_ntrp" numeric, "p_official" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."complete_adult_transition"("p_ntrp" numeric, "p_official" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."complete_adult_transition"("p_ntrp" numeric, "p_official" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."contains_2d"("public"."box2df", "public"."box2df") TO "postgres";
GRANT ALL ON FUNCTION "public"."contains_2d"("public"."box2df", "public"."box2df") TO "anon";
GRANT ALL ON FUNCTION "public"."contains_2d"("public"."box2df", "public"."box2df") TO "authenticated";
GRANT ALL ON FUNCTION "public"."contains_2d"("public"."box2df", "public"."box2df") TO "service_role";



GRANT ALL ON FUNCTION "public"."contains_2d"("public"."box2df", "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."contains_2d"("public"."box2df", "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."contains_2d"("public"."box2df", "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."contains_2d"("public"."box2df", "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."contains_2d"("public"."geometry", "public"."box2df") TO "postgres";
GRANT ALL ON FUNCTION "public"."contains_2d"("public"."geometry", "public"."box2df") TO "anon";
GRANT ALL ON FUNCTION "public"."contains_2d"("public"."geometry", "public"."box2df") TO "authenticated";
GRANT ALL ON FUNCTION "public"."contains_2d"("public"."geometry", "public"."box2df") TO "service_role";



GRANT ALL ON FUNCTION "public"."counter_challenge"("p_challenge_id" "uuid", "p_new_date" timestamp with time zone, "p_message" "text", "p_location" "text", "p_location_lat" double precision, "p_location_lng" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."counter_challenge"("p_challenge_id" "uuid", "p_new_date" timestamp with time zone, "p_message" "text", "p_location" "text", "p_location_lat" double precision, "p_location_lng" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."counter_challenge"("p_challenge_id" "uuid", "p_new_date" timestamp with time zone, "p_message" "text", "p_location" "text", "p_location_lat" double precision, "p_location_lng" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."current_singles_season"() TO "anon";
GRANT ALL ON FUNCTION "public"."current_singles_season"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."current_singles_season"() TO "service_role";



GRANT ALL ON FUNCTION "public"."disablelongtransactions"() TO "postgres";
GRANT ALL ON FUNCTION "public"."disablelongtransactions"() TO "anon";
GRANT ALL ON FUNCTION "public"."disablelongtransactions"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."disablelongtransactions"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_add_team_member"("p_team_id" "uuid", "p_player_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_add_team_member"("p_team_id" "uuid", "p_player_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_add_team_member"("p_team_id" "uuid", "p_player_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_auto_confirm_stale_scores"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_auto_confirm_stale_scores"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_bracket_of"("target" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_bracket_of"("target" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_bracket_of"("target" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_bracket_of_unhidden"("target" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_bracket_of_unhidden"("target" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_can_rate_flex"("p_request_id" "uuid", "p_user" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_can_rate_flex"("p_request_id" "uuid", "p_user" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_can_rate_flex"("p_request_id" "uuid", "p_user" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_can_rate_match"("p_match_id" "uuid", "p_user" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_can_rate_match"("p_match_id" "uuid", "p_user" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_can_rate_match"("p_match_id" "uuid", "p_user" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_cancel_registration"("p_team_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_cancel_registration"("p_team_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_cancel_registration"("p_team_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."doubles_challenges_validate_teams"() TO "anon";
GRANT ALL ON FUNCTION "public"."doubles_challenges_validate_teams"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_challenges_validate_teams"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_check_lineup"("p_team_id" "uuid", "p_players" "uuid"[]) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_check_lineup"("p_team_id" "uuid", "p_players" "uuid"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_check_lineup"("p_team_id" "uuid", "p_players" "uuid"[]) TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_close_season"("p_season" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_close_season"("p_season" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_expire_stale_challenges"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_expire_stale_challenges"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_flag_sandbagger"("p_match_id" "uuid", "p_player_id" "uuid", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_flag_sandbagger"("p_match_id" "uuid", "p_player_id" "uuid", "p_reason" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_flag_sandbagger"("p_match_id" "uuid", "p_player_id" "uuid", "p_reason" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_flex_approve"("p_response_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_flex_approve"("p_response_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_flex_approve"("p_response_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_flex_cancel"("p_request_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_flex_cancel"("p_request_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_flex_cancel"("p_request_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_flex_challenge_cancel"("p_challenge_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_flex_challenge_cancel"("p_challenge_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_flex_challenge_cancel"("p_challenge_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."doubles_flex_challenge_derive"() TO "anon";
GRANT ALL ON FUNCTION "public"."doubles_flex_challenge_derive"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_flex_challenge_derive"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_flex_challenge_player"("p_to_player" "uuid", "p_scheduled_for" timestamp with time zone, "p_duration_minutes" integer, "p_location_name" "text", "p_location_lat" double precision, "p_location_lng" double precision, "p_message" "text", "p_my_partner" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_flex_challenge_player"("p_to_player" "uuid", "p_scheduled_for" timestamp with time zone, "p_duration_minutes" integer, "p_location_name" "text", "p_location_lat" double precision, "p_location_lng" double precision, "p_message" "text", "p_my_partner" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_flex_challenge_player"("p_to_player" "uuid", "p_scheduled_for" timestamp with time zone, "p_duration_minutes" integer, "p_location_name" "text", "p_location_lat" double precision, "p_location_lng" double precision, "p_message" "text", "p_my_partner" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_flex_challenge_respond"("p_challenge_id" "uuid", "p_accept" boolean, "p_my_partner" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_flex_challenge_respond"("p_challenge_id" "uuid", "p_accept" boolean, "p_my_partner" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_flex_challenge_respond"("p_challenge_id" "uuid", "p_accept" boolean, "p_my_partner" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_flex_challenge_set_partner"("p_challenge_id" "uuid", "p_partner" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_flex_challenge_set_partner"("p_challenge_id" "uuid", "p_partner" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_flex_challenge_set_partner"("p_challenge_id" "uuid", "p_partner" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_flex_challenges_mine"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_flex_challenges_mine"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_flex_challenges_mine"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_flex_create_request"("p_scheduled_for" timestamp with time zone, "p_partner_id" "uuid", "p_duration_minutes" integer, "p_location_name" "text", "p_location_lat" double precision, "p_location_lng" double precision, "p_any_level" boolean, "p_levels" numeric[], "p_gender" "text", "p_approval_mode" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_flex_create_request"("p_scheduled_for" timestamp with time zone, "p_partner_id" "uuid", "p_duration_minutes" integer, "p_location_name" "text", "p_location_lat" double precision, "p_location_lng" double precision, "p_any_level" boolean, "p_levels" numeric[], "p_gender" "text", "p_approval_mode" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_flex_create_request"("p_scheduled_for" timestamp with time zone, "p_partner_id" "uuid", "p_duration_minutes" integer, "p_location_name" "text", "p_location_lat" double precision, "p_location_lng" double precision, "p_any_level" boolean, "p_levels" numeric[], "p_gender" "text", "p_approval_mode" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_flex_feed"("p_limit" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_flex_feed"("p_limit" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_flex_feed"("p_limit" integer) TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_flex_my_matches"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_flex_my_matches"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_flex_my_matches"() TO "service_role";



GRANT ALL ON FUNCTION "public"."doubles_flex_prefs_sanitize"() TO "anon";
GRANT ALL ON FUNCTION "public"."doubles_flex_prefs_sanitize"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_flex_prefs_sanitize"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_flex_respond"("p_request_id" "uuid", "p_partner_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_flex_respond"("p_request_id" "uuid", "p_partner_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_flex_respond"("p_request_id" "uuid", "p_partner_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."doubles_flex_set_derived"() TO "anon";
GRANT ALL ON FUNCTION "public"."doubles_flex_set_derived"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_flex_set_derived"() TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_flex_requests" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_flex_requests" TO "authenticated";
GRANT ALL ON TABLE "public"."doubles_flex_requests" TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_flex_wants"("p_player" "uuid", "p_request" "public"."doubles_flex_requests") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_flex_wants"("p_player" "uuid", "p_request" "public"."doubles_flex_requests") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_friend_candidates"("p_ladder_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_friend_candidates"("p_ladder_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_friend_candidates"("p_ladder_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_has_season_reminder"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_has_season_reminder"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_has_season_reminder"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_is_team_member"("p_team_id" "uuid", "p_user" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_is_team_member"("p_team_id" "uuid", "p_user" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_is_team_member"("p_team_id" "uuid", "p_user" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_mark_notifications_read"("p_ids" "uuid"[]) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_mark_notifications_read"("p_ids" "uuid"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_mark_notifications_read"("p_ids" "uuid"[]) TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_notify"("p_recipient" "uuid", "p_kind" "text", "p_title" "text", "p_body" "text", "p_payload" "jsonb", "p_broadcast" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_notify"("p_recipient" "uuid", "p_kind" "text", "p_title" "text", "p_body" "text", "p_payload" "jsonb", "p_broadcast" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."doubles_notify_on_challenge"() TO "anon";
GRANT ALL ON FUNCTION "public"."doubles_notify_on_challenge"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_notify_on_challenge"() TO "service_role";



GRANT ALL ON FUNCTION "public"."doubles_notify_on_flex_challenge"() TO "anon";
GRANT ALL ON FUNCTION "public"."doubles_notify_on_flex_challenge"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_notify_on_flex_challenge"() TO "service_role";



GRANT ALL ON FUNCTION "public"."doubles_notify_on_flex_request"() TO "anon";
GRANT ALL ON FUNCTION "public"."doubles_notify_on_flex_request"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_notify_on_flex_request"() TO "service_role";



GRANT ALL ON FUNCTION "public"."doubles_notify_on_flex_response"() TO "anon";
GRANT ALL ON FUNCTION "public"."doubles_notify_on_flex_response"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_notify_on_flex_response"() TO "service_role";



GRANT ALL ON FUNCTION "public"."doubles_notify_on_invite"() TO "anon";
GRANT ALL ON FUNCTION "public"."doubles_notify_on_invite"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_notify_on_invite"() TO "service_role";



GRANT ALL ON FUNCTION "public"."doubles_notify_on_invite_response"() TO "anon";
GRANT ALL ON FUNCTION "public"."doubles_notify_on_invite_response"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_notify_on_invite_response"() TO "service_role";



GRANT ALL ON FUNCTION "public"."doubles_notify_on_match"() TO "anon";
GRANT ALL ON FUNCTION "public"."doubles_notify_on_match"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_notify_on_match"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_notify_team"("p_team" "uuid", "p_kind" "text", "p_title" "text", "p_body" "text", "p_payload" "jsonb", "p_exclude" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_notify_team"("p_team" "uuid", "p_kind" "text", "p_title" "text", "p_body" "text", "p_payload" "jsonb", "p_exclude" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_nudge_inactive_teams"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_nudge_inactive_teams"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_partner_eligible"("player_a" "uuid", "player_b" "uuid", "p_ladder_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_partner_eligible"("player_a" "uuid", "player_b" "uuid", "p_ladder_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_partner_eligible"("player_a" "uuid", "player_b" "uuid", "p_ladder_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_pending_ratings"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_pending_ratings"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_pending_ratings"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_push_dispatch"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_push_dispatch"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_rate_match"("p_stars" smallint, "p_match_id" "uuid", "p_flex_request_id" "uuid", "p_tags" "text"[], "p_comment" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_rate_match"("p_stars" smallint, "p_match_id" "uuid", "p_flex_request_id" "uuid", "p_tags" "text"[], "p_comment" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_rate_match"("p_stars" smallint, "p_match_id" "uuid", "p_flex_request_id" "uuid", "p_tags" "text"[], "p_comment" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_recommended_partners"("p_ladder_id" "uuid", "p_limit" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_recommended_partners"("p_ladder_id" "uuid", "p_limit" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_recommended_partners"("p_ladder_id" "uuid", "p_limit" integer) TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_register_team"("p_ladder_id" "uuid", "p_partner_ids" "uuid"[], "p_team_name" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_register_team"("p_ladder_id" "uuid", "p_partner_ids" "uuid"[], "p_team_name" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_register_team"("p_ladder_id" "uuid", "p_partner_ids" "uuid"[], "p_team_name" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_remind_next_season"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_remind_next_season"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_remind_next_season"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_remove_team_member"("p_team_id" "uuid", "p_player_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_remove_team_member"("p_team_id" "uuid", "p_player_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_remove_team_member"("p_team_id" "uuid", "p_player_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_rename_team"("p_team_id" "uuid", "p_name" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_rename_team"("p_team_id" "uuid", "p_name" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_rename_team"("p_team_id" "uuid", "p_name" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_report_score"("p_challenge_id" "uuid", "p_sets" "jsonb", "p_default_reason" "text", "p_defaulting_team_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_report_score"("p_challenge_id" "uuid", "p_sets" "jsonb", "p_default_reason" "text", "p_defaulting_team_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_report_score"("p_challenge_id" "uuid", "p_sets" "jsonb", "p_default_reason" "text", "p_defaulting_team_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_respond_to_challenge"("p_challenge_id" "uuid", "p_action" "text", "p_players" "uuid"[]) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_respond_to_challenge"("p_challenge_id" "uuid", "p_action" "text", "p_players" "uuid"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_respond_to_challenge"("p_challenge_id" "uuid", "p_action" "text", "p_players" "uuid"[]) TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_respond_to_invite"("p_team_id" "uuid", "p_accept" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_respond_to_invite"("p_team_id" "uuid", "p_accept" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_respond_to_invite"("p_team_id" "uuid", "p_accept" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_run_season_drip"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_run_season_drip"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_sandbag_candidates"("p_match_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_sandbag_candidates"("p_match_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_sandbag_candidates"("p_match_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_season_accepts_registrations"("p_season" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_season_accepts_registrations"("p_season" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_season_accepts_registrations"("p_season" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_season_launch"("p_name" "text", "p_starts_on" "date", "p_bracket" "text", "p_regions" "text"[], "p_months" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_season_launch"("p_name" "text", "p_starts_on" "date", "p_bracket" "text", "p_regions" "text"[], "p_months" integer) TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_season_of_team"("p_team" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_season_of_team"("p_team" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_season_of_team"("p_team" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_season_tick"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_season_tick"() TO "service_role";



GRANT ALL ON FUNCTION "public"."doubles_seasons_calendar_guard"() TO "anon";
GRANT ALL ON FUNCTION "public"."doubles_seasons_calendar_guard"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_seasons_calendar_guard"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_send_challenge"("p_challenged_team_id" "uuid", "p_match_kind" "text", "p_scheduled_for" timestamp with time zone, "p_location_name" "text", "p_location_lat" double precision, "p_location_lng" double precision, "p_message" "text", "p_players" "uuid"[]) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_send_challenge"("p_challenged_team_id" "uuid", "p_match_kind" "text", "p_scheduled_for" timestamp with time zone, "p_location_name" "text", "p_location_lat" double precision, "p_location_lng" double precision, "p_message" "text", "p_players" "uuid"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_send_challenge"("p_challenged_team_id" "uuid", "p_match_kind" "text", "p_scheduled_for" timestamp with time zone, "p_location_name" "text", "p_location_lat" double precision, "p_location_lng" double precision, "p_message" "text", "p_players" "uuid"[]) TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_set_lineup"("p_challenge_id" "uuid", "p_players" "uuid"[]) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_set_lineup"("p_challenge_id" "uuid", "p_players" "uuid"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_set_lineup"("p_challenge_id" "uuid", "p_players" "uuid"[]) TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_settle_score"("p_match_id" "uuid", "p_confirm" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_settle_score"("p_match_id" "uuid", "p_confirm" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_settle_score"("p_match_id" "uuid", "p_confirm" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_settle_stale_registrations"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_settle_stale_registrations"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_settle_team"("p_team_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_settle_team"("p_team_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_team_inactive"("p_team" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_team_inactive"("p_team" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_team_inactive"("p_team" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."doubles_team_members_enforce_max"() TO "anon";
GRANT ALL ON FUNCTION "public"."doubles_team_members_enforce_max"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_team_members_enforce_max"() TO "service_role";



GRANT ALL ON FUNCTION "public"."doubles_team_members_lock_roster"() TO "anon";
GRANT ALL ON FUNCTION "public"."doubles_team_members_lock_roster"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_team_members_lock_roster"() TO "service_role";



GRANT ALL ON FUNCTION "public"."doubles_team_members_sync_ladder"() TO "anon";
GRANT ALL ON FUNCTION "public"."doubles_team_members_sync_ladder"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_team_members_sync_ladder"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."doubles_team_skill"("team" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."doubles_team_skill"("team" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."doubles_team_skill"("team" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."dropgeometrycolumn"("table_name" character varying, "column_name" character varying) TO "postgres";
GRANT ALL ON FUNCTION "public"."dropgeometrycolumn"("table_name" character varying, "column_name" character varying) TO "anon";
GRANT ALL ON FUNCTION "public"."dropgeometrycolumn"("table_name" character varying, "column_name" character varying) TO "authenticated";
GRANT ALL ON FUNCTION "public"."dropgeometrycolumn"("table_name" character varying, "column_name" character varying) TO "service_role";



GRANT ALL ON FUNCTION "public"."dropgeometrycolumn"("schema_name" character varying, "table_name" character varying, "column_name" character varying) TO "postgres";
GRANT ALL ON FUNCTION "public"."dropgeometrycolumn"("schema_name" character varying, "table_name" character varying, "column_name" character varying) TO "anon";
GRANT ALL ON FUNCTION "public"."dropgeometrycolumn"("schema_name" character varying, "table_name" character varying, "column_name" character varying) TO "authenticated";
GRANT ALL ON FUNCTION "public"."dropgeometrycolumn"("schema_name" character varying, "table_name" character varying, "column_name" character varying) TO "service_role";



GRANT ALL ON FUNCTION "public"."dropgeometrycolumn"("catalog_name" character varying, "schema_name" character varying, "table_name" character varying, "column_name" character varying) TO "postgres";
GRANT ALL ON FUNCTION "public"."dropgeometrycolumn"("catalog_name" character varying, "schema_name" character varying, "table_name" character varying, "column_name" character varying) TO "anon";
GRANT ALL ON FUNCTION "public"."dropgeometrycolumn"("catalog_name" character varying, "schema_name" character varying, "table_name" character varying, "column_name" character varying) TO "authenticated";
GRANT ALL ON FUNCTION "public"."dropgeometrycolumn"("catalog_name" character varying, "schema_name" character varying, "table_name" character varying, "column_name" character varying) TO "service_role";



GRANT ALL ON FUNCTION "public"."dropgeometrytable"("table_name" character varying) TO "postgres";
GRANT ALL ON FUNCTION "public"."dropgeometrytable"("table_name" character varying) TO "anon";
GRANT ALL ON FUNCTION "public"."dropgeometrytable"("table_name" character varying) TO "authenticated";
GRANT ALL ON FUNCTION "public"."dropgeometrytable"("table_name" character varying) TO "service_role";



GRANT ALL ON FUNCTION "public"."dropgeometrytable"("schema_name" character varying, "table_name" character varying) TO "postgres";
GRANT ALL ON FUNCTION "public"."dropgeometrytable"("schema_name" character varying, "table_name" character varying) TO "anon";
GRANT ALL ON FUNCTION "public"."dropgeometrytable"("schema_name" character varying, "table_name" character varying) TO "authenticated";
GRANT ALL ON FUNCTION "public"."dropgeometrytable"("schema_name" character varying, "table_name" character varying) TO "service_role";



GRANT ALL ON FUNCTION "public"."dropgeometrytable"("catalog_name" character varying, "schema_name" character varying, "table_name" character varying) TO "postgres";
GRANT ALL ON FUNCTION "public"."dropgeometrytable"("catalog_name" character varying, "schema_name" character varying, "table_name" character varying) TO "anon";
GRANT ALL ON FUNCTION "public"."dropgeometrytable"("catalog_name" character varying, "schema_name" character varying, "table_name" character varying) TO "authenticated";
GRANT ALL ON FUNCTION "public"."dropgeometrytable"("catalog_name" character varying, "schema_name" character varying, "table_name" character varying) TO "service_role";



GRANT ALL ON FUNCTION "public"."enablelongtransactions"() TO "postgres";
GRANT ALL ON FUNCTION "public"."enablelongtransactions"() TO "anon";
GRANT ALL ON FUNCTION "public"."enablelongtransactions"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."enablelongtransactions"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."enforce_challenge_friend_gate"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."enforce_challenge_friend_gate"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."enforce_challenge_friend_gate_on_update"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."enforce_challenge_friend_gate_on_update"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."enforce_friendship_bracket_gate"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."enforce_friendship_bracket_gate"() TO "service_role";



GRANT ALL ON FUNCTION "public"."equals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."equals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."equals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."equals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



REVOKE ALL ON FUNCTION "public"."expire_old_open_challenges"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."expire_old_open_challenges"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."expire_old_open_challenges"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."family_member_transferable"("p_kid" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."family_member_transferable"("p_kid" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."family_member_transferable"("p_kid" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."family_members_enforce_caps"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."family_members_enforce_caps"() TO "service_role";



GRANT ALL ON FUNCTION "public"."family_members_kid_age_guard"() TO "anon";
GRANT ALL ON FUNCTION "public"."family_members_kid_age_guard"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."family_members_kid_age_guard"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."family_notify_kids_turning_18"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."family_notify_kids_turning_18"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."family_transfer_accept"("p_ntrp" numeric) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."family_transfer_accept"("p_ntrp" numeric) TO "authenticated";
GRANT ALL ON FUNCTION "public"."family_transfer_accept"("p_ntrp" numeric) TO "service_role";



REVOKE ALL ON FUNCTION "public"."family_transfer_overview"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."family_transfer_overview"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."family_transfer_overview"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."family_transfer_pending"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."family_transfer_pending"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."family_transfer_pending"() TO "service_role";



GRANT ALL ON FUNCTION "public"."find_srid"(character varying, character varying, character varying) TO "postgres";
GRANT ALL ON FUNCTION "public"."find_srid"(character varying, character varying, character varying) TO "anon";
GRANT ALL ON FUNCTION "public"."find_srid"(character varying, character varying, character varying) TO "authenticated";
GRANT ALL ON FUNCTION "public"."find_srid"(character varying, character varying, character varying) TO "service_role";



GRANT ALL ON FUNCTION "public"."generate_invite_code"() TO "anon";
GRANT ALL ON FUNCTION "public"."generate_invite_code"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."generate_invite_code"() TO "service_role";



GRANT ALL ON FUNCTION "public"."geog_brin_inclusion_add_value"("internal", "internal", "internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geog_brin_inclusion_add_value"("internal", "internal", "internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geog_brin_inclusion_add_value"("internal", "internal", "internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geog_brin_inclusion_add_value"("internal", "internal", "internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_cmp"("public"."geography", "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_cmp"("public"."geography", "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_cmp"("public"."geography", "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_cmp"("public"."geography", "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_distance_knn"("public"."geography", "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_distance_knn"("public"."geography", "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_distance_knn"("public"."geography", "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_distance_knn"("public"."geography", "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_eq"("public"."geography", "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_eq"("public"."geography", "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_eq"("public"."geography", "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_eq"("public"."geography", "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_ge"("public"."geography", "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_ge"("public"."geography", "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_ge"("public"."geography", "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_ge"("public"."geography", "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_gist_compress"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_gist_compress"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_gist_compress"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_gist_compress"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_gist_consistent"("internal", "public"."geography", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_gist_consistent"("internal", "public"."geography", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."geography_gist_consistent"("internal", "public"."geography", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_gist_consistent"("internal", "public"."geography", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_gist_decompress"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_gist_decompress"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_gist_decompress"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_gist_decompress"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_gist_distance"("internal", "public"."geography", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_gist_distance"("internal", "public"."geography", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."geography_gist_distance"("internal", "public"."geography", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_gist_distance"("internal", "public"."geography", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_gist_penalty"("internal", "internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_gist_penalty"("internal", "internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_gist_penalty"("internal", "internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_gist_penalty"("internal", "internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_gist_picksplit"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_gist_picksplit"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_gist_picksplit"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_gist_picksplit"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_gist_same"("public"."box2d", "public"."box2d", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_gist_same"("public"."box2d", "public"."box2d", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_gist_same"("public"."box2d", "public"."box2d", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_gist_same"("public"."box2d", "public"."box2d", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_gist_union"("bytea", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_gist_union"("bytea", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_gist_union"("bytea", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_gist_union"("bytea", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_gt"("public"."geography", "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_gt"("public"."geography", "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_gt"("public"."geography", "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_gt"("public"."geography", "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_le"("public"."geography", "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_le"("public"."geography", "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_le"("public"."geography", "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_le"("public"."geography", "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_lt"("public"."geography", "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_lt"("public"."geography", "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_lt"("public"."geography", "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_lt"("public"."geography", "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_overlaps"("public"."geography", "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_overlaps"("public"."geography", "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_overlaps"("public"."geography", "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_overlaps"("public"."geography", "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_spgist_choose_nd"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_spgist_choose_nd"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_spgist_choose_nd"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_spgist_choose_nd"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_spgist_compress_nd"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_spgist_compress_nd"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_spgist_compress_nd"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_spgist_compress_nd"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_spgist_config_nd"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_spgist_config_nd"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_spgist_config_nd"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_spgist_config_nd"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_spgist_inner_consistent_nd"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_spgist_inner_consistent_nd"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_spgist_inner_consistent_nd"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_spgist_inner_consistent_nd"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_spgist_leaf_consistent_nd"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_spgist_leaf_consistent_nd"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_spgist_leaf_consistent_nd"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_spgist_leaf_consistent_nd"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geography_spgist_picksplit_nd"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geography_spgist_picksplit_nd"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geography_spgist_picksplit_nd"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geography_spgist_picksplit_nd"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geom2d_brin_inclusion_add_value"("internal", "internal", "internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geom2d_brin_inclusion_add_value"("internal", "internal", "internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geom2d_brin_inclusion_add_value"("internal", "internal", "internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geom2d_brin_inclusion_add_value"("internal", "internal", "internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geom3d_brin_inclusion_add_value"("internal", "internal", "internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geom3d_brin_inclusion_add_value"("internal", "internal", "internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geom3d_brin_inclusion_add_value"("internal", "internal", "internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geom3d_brin_inclusion_add_value"("internal", "internal", "internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geom4d_brin_inclusion_add_value"("internal", "internal", "internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geom4d_brin_inclusion_add_value"("internal", "internal", "internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geom4d_brin_inclusion_add_value"("internal", "internal", "internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geom4d_brin_inclusion_add_value"("internal", "internal", "internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_above"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_above"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_above"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_above"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_below"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_below"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_below"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_below"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_cmp"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_cmp"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_cmp"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_cmp"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_contained_3d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_contained_3d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_contained_3d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_contained_3d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_contains"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_contains"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_contains"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_contains"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_contains_3d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_contains_3d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_contains_3d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_contains_3d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_contains_nd"("public"."geometry", "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_contains_nd"("public"."geometry", "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_contains_nd"("public"."geometry", "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_contains_nd"("public"."geometry", "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_distance_box"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_distance_box"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_distance_box"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_distance_box"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_distance_centroid"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_distance_centroid"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_distance_centroid"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_distance_centroid"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_distance_centroid_nd"("public"."geometry", "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_distance_centroid_nd"("public"."geometry", "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_distance_centroid_nd"("public"."geometry", "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_distance_centroid_nd"("public"."geometry", "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_distance_cpa"("public"."geometry", "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_distance_cpa"("public"."geometry", "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_distance_cpa"("public"."geometry", "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_distance_cpa"("public"."geometry", "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_eq"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_eq"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_eq"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_eq"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_ge"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_ge"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_ge"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_ge"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_gist_compress_2d"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_gist_compress_2d"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_gist_compress_2d"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_gist_compress_2d"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_gist_compress_nd"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_gist_compress_nd"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_gist_compress_nd"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_gist_compress_nd"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_gist_consistent_2d"("internal", "public"."geometry", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_gist_consistent_2d"("internal", "public"."geometry", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_gist_consistent_2d"("internal", "public"."geometry", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_gist_consistent_2d"("internal", "public"."geometry", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_gist_consistent_nd"("internal", "public"."geometry", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_gist_consistent_nd"("internal", "public"."geometry", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_gist_consistent_nd"("internal", "public"."geometry", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_gist_consistent_nd"("internal", "public"."geometry", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_gist_decompress_2d"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_gist_decompress_2d"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_gist_decompress_2d"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_gist_decompress_2d"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_gist_decompress_nd"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_gist_decompress_nd"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_gist_decompress_nd"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_gist_decompress_nd"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_gist_distance_2d"("internal", "public"."geometry", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_gist_distance_2d"("internal", "public"."geometry", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_gist_distance_2d"("internal", "public"."geometry", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_gist_distance_2d"("internal", "public"."geometry", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_gist_distance_nd"("internal", "public"."geometry", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_gist_distance_nd"("internal", "public"."geometry", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_gist_distance_nd"("internal", "public"."geometry", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_gist_distance_nd"("internal", "public"."geometry", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_gist_penalty_2d"("internal", "internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_gist_penalty_2d"("internal", "internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_gist_penalty_2d"("internal", "internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_gist_penalty_2d"("internal", "internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_gist_penalty_nd"("internal", "internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_gist_penalty_nd"("internal", "internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_gist_penalty_nd"("internal", "internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_gist_penalty_nd"("internal", "internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_gist_picksplit_2d"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_gist_picksplit_2d"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_gist_picksplit_2d"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_gist_picksplit_2d"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_gist_picksplit_nd"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_gist_picksplit_nd"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_gist_picksplit_nd"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_gist_picksplit_nd"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_gist_same_2d"("geom1" "public"."geometry", "geom2" "public"."geometry", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_gist_same_2d"("geom1" "public"."geometry", "geom2" "public"."geometry", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_gist_same_2d"("geom1" "public"."geometry", "geom2" "public"."geometry", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_gist_same_2d"("geom1" "public"."geometry", "geom2" "public"."geometry", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_gist_same_nd"("public"."geometry", "public"."geometry", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_gist_same_nd"("public"."geometry", "public"."geometry", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_gist_same_nd"("public"."geometry", "public"."geometry", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_gist_same_nd"("public"."geometry", "public"."geometry", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_gist_sortsupport_2d"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_gist_sortsupport_2d"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_gist_sortsupport_2d"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_gist_sortsupport_2d"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_gist_union_2d"("bytea", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_gist_union_2d"("bytea", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_gist_union_2d"("bytea", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_gist_union_2d"("bytea", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_gist_union_nd"("bytea", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_gist_union_nd"("bytea", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_gist_union_nd"("bytea", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_gist_union_nd"("bytea", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_gt"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_gt"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_gt"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_gt"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_hash"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_hash"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_hash"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_hash"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_le"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_le"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_le"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_le"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_left"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_left"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_left"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_left"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_lt"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_lt"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_lt"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_lt"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_overabove"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_overabove"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_overabove"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_overabove"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_overbelow"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_overbelow"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_overbelow"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_overbelow"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_overlaps"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_overlaps"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_overlaps"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_overlaps"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_overlaps_3d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_overlaps_3d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_overlaps_3d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_overlaps_3d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_overlaps_nd"("public"."geometry", "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_overlaps_nd"("public"."geometry", "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_overlaps_nd"("public"."geometry", "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_overlaps_nd"("public"."geometry", "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_overleft"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_overleft"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_overleft"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_overleft"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_overright"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_overright"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_overright"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_overright"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_right"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_right"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_right"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_right"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_same"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_same"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_same"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_same"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_same_3d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_same_3d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_same_3d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_same_3d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_same_nd"("public"."geometry", "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_same_nd"("public"."geometry", "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_same_nd"("public"."geometry", "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_same_nd"("public"."geometry", "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_sortsupport"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_sortsupport"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_sortsupport"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_sortsupport"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_spgist_choose_2d"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_spgist_choose_2d"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_spgist_choose_2d"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_spgist_choose_2d"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_spgist_choose_3d"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_spgist_choose_3d"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_spgist_choose_3d"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_spgist_choose_3d"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_spgist_choose_nd"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_spgist_choose_nd"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_spgist_choose_nd"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_spgist_choose_nd"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_spgist_compress_2d"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_spgist_compress_2d"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_spgist_compress_2d"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_spgist_compress_2d"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_spgist_compress_3d"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_spgist_compress_3d"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_spgist_compress_3d"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_spgist_compress_3d"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_spgist_compress_nd"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_spgist_compress_nd"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_spgist_compress_nd"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_spgist_compress_nd"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_spgist_config_2d"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_spgist_config_2d"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_spgist_config_2d"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_spgist_config_2d"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_spgist_config_3d"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_spgist_config_3d"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_spgist_config_3d"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_spgist_config_3d"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_spgist_config_nd"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_spgist_config_nd"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_spgist_config_nd"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_spgist_config_nd"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_spgist_inner_consistent_2d"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_spgist_inner_consistent_2d"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_spgist_inner_consistent_2d"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_spgist_inner_consistent_2d"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_spgist_inner_consistent_3d"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_spgist_inner_consistent_3d"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_spgist_inner_consistent_3d"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_spgist_inner_consistent_3d"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_spgist_inner_consistent_nd"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_spgist_inner_consistent_nd"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_spgist_inner_consistent_nd"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_spgist_inner_consistent_nd"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_spgist_leaf_consistent_2d"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_spgist_leaf_consistent_2d"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_spgist_leaf_consistent_2d"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_spgist_leaf_consistent_2d"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_spgist_leaf_consistent_3d"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_spgist_leaf_consistent_3d"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_spgist_leaf_consistent_3d"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_spgist_leaf_consistent_3d"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_spgist_leaf_consistent_nd"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_spgist_leaf_consistent_nd"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_spgist_leaf_consistent_nd"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_spgist_leaf_consistent_nd"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_spgist_picksplit_2d"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_spgist_picksplit_2d"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_spgist_picksplit_2d"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_spgist_picksplit_2d"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_spgist_picksplit_3d"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_spgist_picksplit_3d"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_spgist_picksplit_3d"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_spgist_picksplit_3d"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_spgist_picksplit_nd"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_spgist_picksplit_nd"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_spgist_picksplit_nd"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_spgist_picksplit_nd"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_within"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_within"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_within"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_within"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometry_within_nd"("public"."geometry", "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometry_within_nd"("public"."geometry", "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometry_within_nd"("public"."geometry", "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometry_within_nd"("public"."geometry", "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometrytype"("public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometrytype"("public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."geometrytype"("public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometrytype"("public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."geometrytype"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."geometrytype"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."geometrytype"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geometrytype"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."geomfromewkb"("bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."geomfromewkb"("bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."geomfromewkb"("bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geomfromewkb"("bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."geomfromewkt"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."geomfromewkt"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."geomfromewkt"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."geomfromewkt"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."get_conversations"("p_user_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."get_conversations"("p_user_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_conversations"("p_user_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."get_email_for_username"("p_username" "public"."citext") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_email_for_username"("p_username" "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."get_proj4_from_srid"(integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."get_proj4_from_srid"(integer) TO "anon";
GRANT ALL ON FUNCTION "public"."get_proj4_from_srid"(integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_proj4_from_srid"(integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."gettransactionid"() TO "postgres";
GRANT ALL ON FUNCTION "public"."gettransactionid"() TO "anon";
GRANT ALL ON FUNCTION "public"."gettransactionid"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."gettransactionid"() TO "service_role";



GRANT ALL ON FUNCTION "public"."glicko2_f"("x" numeric, "a" numeric, "d2" numeric, "p2" numeric, "v" numeric, "tau" numeric) TO "anon";
GRANT ALL ON FUNCTION "public"."glicko2_f"("x" numeric, "a" numeric, "d2" numeric, "p2" numeric, "v" numeric, "tau" numeric) TO "authenticated";
GRANT ALL ON FUNCTION "public"."glicko2_f"("x" numeric, "a" numeric, "d2" numeric, "p2" numeric, "v" numeric, "tau" numeric) TO "service_role";



GRANT ALL ON FUNCTION "public"."glicko2_glickman_worked_example_test"() TO "anon";
GRANT ALL ON FUNCTION "public"."glicko2_glickman_worked_example_test"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."glicko2_glickman_worked_example_test"() TO "service_role";



GRANT ALL ON FUNCTION "public"."glicko2_update_after_period"("p_rating" numeric, "p_rd" numeric, "p_vol" numeric, "p_opponents" "jsonb") TO "anon";
GRANT ALL ON FUNCTION "public"."glicko2_update_after_period"("p_rating" numeric, "p_rd" numeric, "p_vol" numeric, "p_opponents" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."glicko2_update_after_period"("p_rating" numeric, "p_rd" numeric, "p_vol" numeric, "p_opponents" "jsonb") TO "service_role";



GRANT ALL ON FUNCTION "public"."gserialized_gist_joinsel_2d"("internal", "oid", "internal", smallint) TO "postgres";
GRANT ALL ON FUNCTION "public"."gserialized_gist_joinsel_2d"("internal", "oid", "internal", smallint) TO "anon";
GRANT ALL ON FUNCTION "public"."gserialized_gist_joinsel_2d"("internal", "oid", "internal", smallint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."gserialized_gist_joinsel_2d"("internal", "oid", "internal", smallint) TO "service_role";



GRANT ALL ON FUNCTION "public"."gserialized_gist_joinsel_nd"("internal", "oid", "internal", smallint) TO "postgres";
GRANT ALL ON FUNCTION "public"."gserialized_gist_joinsel_nd"("internal", "oid", "internal", smallint) TO "anon";
GRANT ALL ON FUNCTION "public"."gserialized_gist_joinsel_nd"("internal", "oid", "internal", smallint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."gserialized_gist_joinsel_nd"("internal", "oid", "internal", smallint) TO "service_role";



GRANT ALL ON FUNCTION "public"."gserialized_gist_sel_2d"("internal", "oid", "internal", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."gserialized_gist_sel_2d"("internal", "oid", "internal", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."gserialized_gist_sel_2d"("internal", "oid", "internal", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."gserialized_gist_sel_2d"("internal", "oid", "internal", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."gserialized_gist_sel_nd"("internal", "oid", "internal", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."gserialized_gist_sel_nd"("internal", "oid", "internal", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."gserialized_gist_sel_nd"("internal", "oid", "internal", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."gserialized_gist_sel_nd"("internal", "oid", "internal", integer) TO "service_role";



REVOKE ALL ON FUNCTION "public"."increment_no_show"("p_challenge_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."increment_no_show"("p_challenge_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."increment_no_show"("p_challenge_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."invite_claim"("p_code" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."invite_claim"("p_code" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."invite_claim"("p_code" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."invite_message"("p_code" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."invite_message"("p_code" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."invite_record"("p_contacts" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."invite_record"("p_contacts" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."invite_record"("p_contacts" "jsonb") TO "service_role";



REVOKE ALL ON FUNCTION "public"."invite_status"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."invite_status"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."invite_status"() TO "service_role";



GRANT ALL ON FUNCTION "public"."is_contained_2d"("public"."box2df", "public"."box2df") TO "postgres";
GRANT ALL ON FUNCTION "public"."is_contained_2d"("public"."box2df", "public"."box2df") TO "anon";
GRANT ALL ON FUNCTION "public"."is_contained_2d"("public"."box2df", "public"."box2df") TO "authenticated";
GRANT ALL ON FUNCTION "public"."is_contained_2d"("public"."box2df", "public"."box2df") TO "service_role";



GRANT ALL ON FUNCTION "public"."is_contained_2d"("public"."box2df", "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."is_contained_2d"("public"."box2df", "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."is_contained_2d"("public"."box2df", "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."is_contained_2d"("public"."box2df", "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."is_contained_2d"("public"."geometry", "public"."box2df") TO "postgres";
GRANT ALL ON FUNCTION "public"."is_contained_2d"("public"."geometry", "public"."box2df") TO "anon";
GRANT ALL ON FUNCTION "public"."is_contained_2d"("public"."geometry", "public"."box2df") TO "authenticated";
GRANT ALL ON FUNCTION "public"."is_contained_2d"("public"."geometry", "public"."box2df") TO "service_role";



GRANT ALL ON FUNCTION "public"."is_family_member"("fid" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."is_family_member"("fid" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."is_family_member"("fid" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."lockrow"("text", "text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."lockrow"("text", "text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."lockrow"("text", "text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."lockrow"("text", "text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."lockrow"("text", "text", "text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."lockrow"("text", "text", "text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."lockrow"("text", "text", "text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."lockrow"("text", "text", "text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."lockrow"("text", "text", "text", timestamp without time zone) TO "postgres";
GRANT ALL ON FUNCTION "public"."lockrow"("text", "text", "text", timestamp without time zone) TO "anon";
GRANT ALL ON FUNCTION "public"."lockrow"("text", "text", "text", timestamp without time zone) TO "authenticated";
GRANT ALL ON FUNCTION "public"."lockrow"("text", "text", "text", timestamp without time zone) TO "service_role";



GRANT ALL ON FUNCTION "public"."lockrow"("text", "text", "text", "text", timestamp without time zone) TO "postgres";
GRANT ALL ON FUNCTION "public"."lockrow"("text", "text", "text", "text", timestamp without time zone) TO "anon";
GRANT ALL ON FUNCTION "public"."lockrow"("text", "text", "text", "text", timestamp without time zone) TO "authenticated";
GRANT ALL ON FUNCTION "public"."lockrow"("text", "text", "text", "text", timestamp without time zone) TO "service_role";



GRANT ALL ON FUNCTION "public"."longtransactionsenabled"() TO "postgres";
GRANT ALL ON FUNCTION "public"."longtransactionsenabled"() TO "anon";
GRANT ALL ON FUNCTION "public"."longtransactionsenabled"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."longtransactionsenabled"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."ml_challenges_trigger"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."ml_challenges_trigger"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."ml_ensure_shadow"("p_player" "uuid", "p_settings" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."ml_ensure_shadow"("p_player" "uuid", "p_settings" "jsonb") TO "service_role";



REVOKE ALL ON FUNCTION "public"."ml_features"("p_a" "uuid", "p_b" "uuid", "p_at" timestamp with time zone, "p_settings" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."ml_features"("p_a" "uuid", "p_b" "uuid", "p_at" timestamp with time zone, "p_settings" "jsonb") TO "service_role";



GRANT ALL ON FUNCTION "public"."ml_glicko_prob"("ra" double precision, "rda" double precision, "rb" double precision, "rdb" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."ml_glicko_prob"("ra" double precision, "rda" double precision, "rb" double precision, "rdb" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."ml_glicko_prob"("ra" double precision, "rda" double precision, "rb" double precision, "rdb" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."ml_inflate_rd"("rd" double precision, "vol" double precision, "idle_days" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."ml_inflate_rd"("rd" double precision, "vol" double precision, "idle_days" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."ml_inflate_rd"("rd" double precision, "vol" double precision, "idle_days" double precision) TO "service_role";



REVOKE ALL ON FUNCTION "public"."ml_matches_trigger"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."ml_matches_trigger"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."ml_player_summary"("p_player" "uuid", "p_at" timestamp with time zone, OUT "matches_played" integer, OUT "last_played" timestamp with time zone, OUT "form" double precision, OUT "games_share" double precision, OUT "momentum" double precision) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."ml_player_summary"("p_player" "uuid", "p_at" timestamp with time zone, OUT "matches_played" integer, OUT "last_played" timestamp with time zone, OUT "form" double precision, OUT "games_share" double precision, OUT "momentum" double precision) TO "service_role";



REVOKE ALL ON FUNCTION "public"."ml_predict"("p_spec" "jsonb", "p_features" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."ml_predict"("p_spec" "jsonb", "p_features" "jsonb") TO "service_role";



REVOKE ALL ON FUNCTION "public"."ml_record_forecast"("p_challenge" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."ml_record_forecast"("p_challenge" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."ml_score_games"("p_score" "text", OUT "winner_games" integer, OUT "loser_games" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."ml_score_games"("p_score" "text", OUT "winner_games" integer, OUT "loser_games" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."ml_score_games"("p_score" "text", OUT "winner_games" integer, OUT "loser_games" integer) TO "service_role";



REVOKE ALL ON FUNCTION "public"."nearby_players"("user_lat" double precision, "user_lng" double precision, "radius_miles" double precision) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."nearby_players"("user_lat" double precision, "user_lng" double precision, "radius_miles" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."nearby_players"("user_lat" double precision, "user_lng" double precision, "radius_miles" double precision) TO "service_role";



REVOKE ALL ON FUNCTION "public"."nearest_player"("user_lat" double precision, "user_lng" double precision) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."nearest_player"("user_lat" double precision, "user_lng" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."nearest_player"("user_lat" double precision, "user_lng" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."overlaps_2d"("public"."box2df", "public"."box2df") TO "postgres";
GRANT ALL ON FUNCTION "public"."overlaps_2d"("public"."box2df", "public"."box2df") TO "anon";
GRANT ALL ON FUNCTION "public"."overlaps_2d"("public"."box2df", "public"."box2df") TO "authenticated";
GRANT ALL ON FUNCTION "public"."overlaps_2d"("public"."box2df", "public"."box2df") TO "service_role";



GRANT ALL ON FUNCTION "public"."overlaps_2d"("public"."box2df", "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."overlaps_2d"("public"."box2df", "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."overlaps_2d"("public"."box2df", "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."overlaps_2d"("public"."box2df", "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."overlaps_2d"("public"."geometry", "public"."box2df") TO "postgres";
GRANT ALL ON FUNCTION "public"."overlaps_2d"("public"."geometry", "public"."box2df") TO "anon";
GRANT ALL ON FUNCTION "public"."overlaps_2d"("public"."geometry", "public"."box2df") TO "authenticated";
GRANT ALL ON FUNCTION "public"."overlaps_2d"("public"."geometry", "public"."box2df") TO "service_role";



GRANT ALL ON FUNCTION "public"."overlaps_geog"("public"."geography", "public"."gidx") TO "postgres";
GRANT ALL ON FUNCTION "public"."overlaps_geog"("public"."geography", "public"."gidx") TO "anon";
GRANT ALL ON FUNCTION "public"."overlaps_geog"("public"."geography", "public"."gidx") TO "authenticated";
GRANT ALL ON FUNCTION "public"."overlaps_geog"("public"."geography", "public"."gidx") TO "service_role";



GRANT ALL ON FUNCTION "public"."overlaps_geog"("public"."gidx", "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."overlaps_geog"("public"."gidx", "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."overlaps_geog"("public"."gidx", "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."overlaps_geog"("public"."gidx", "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."overlaps_geog"("public"."gidx", "public"."gidx") TO "postgres";
GRANT ALL ON FUNCTION "public"."overlaps_geog"("public"."gidx", "public"."gidx") TO "anon";
GRANT ALL ON FUNCTION "public"."overlaps_geog"("public"."gidx", "public"."gidx") TO "authenticated";
GRANT ALL ON FUNCTION "public"."overlaps_geog"("public"."gidx", "public"."gidx") TO "service_role";



GRANT ALL ON FUNCTION "public"."overlaps_nd"("public"."geometry", "public"."gidx") TO "postgres";
GRANT ALL ON FUNCTION "public"."overlaps_nd"("public"."geometry", "public"."gidx") TO "anon";
GRANT ALL ON FUNCTION "public"."overlaps_nd"("public"."geometry", "public"."gidx") TO "authenticated";
GRANT ALL ON FUNCTION "public"."overlaps_nd"("public"."geometry", "public"."gidx") TO "service_role";



GRANT ALL ON FUNCTION "public"."overlaps_nd"("public"."gidx", "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."overlaps_nd"("public"."gidx", "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."overlaps_nd"("public"."gidx", "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."overlaps_nd"("public"."gidx", "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."overlaps_nd"("public"."gidx", "public"."gidx") TO "postgres";
GRANT ALL ON FUNCTION "public"."overlaps_nd"("public"."gidx", "public"."gidx") TO "anon";
GRANT ALL ON FUNCTION "public"."overlaps_nd"("public"."gidx", "public"."gidx") TO "authenticated";
GRANT ALL ON FUNCTION "public"."overlaps_nd"("public"."gidx", "public"."gidx") TO "service_role";



REVOKE ALL ON FUNCTION "public"."perform_season_reset"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."perform_season_reset"() TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_asflatgeobuf_finalfn"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_asflatgeobuf_finalfn"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_asflatgeobuf_finalfn"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_asflatgeobuf_finalfn"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_asflatgeobuf_transfn"("internal", "anyelement") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_asflatgeobuf_transfn"("internal", "anyelement") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_asflatgeobuf_transfn"("internal", "anyelement") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_asflatgeobuf_transfn"("internal", "anyelement") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_asflatgeobuf_transfn"("internal", "anyelement", boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_asflatgeobuf_transfn"("internal", "anyelement", boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_asflatgeobuf_transfn"("internal", "anyelement", boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_asflatgeobuf_transfn"("internal", "anyelement", boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_asflatgeobuf_transfn"("internal", "anyelement", boolean, "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_asflatgeobuf_transfn"("internal", "anyelement", boolean, "text") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_asflatgeobuf_transfn"("internal", "anyelement", boolean, "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_asflatgeobuf_transfn"("internal", "anyelement", boolean, "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_asgeobuf_finalfn"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_asgeobuf_finalfn"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_asgeobuf_finalfn"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_asgeobuf_finalfn"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_asgeobuf_transfn"("internal", "anyelement") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_asgeobuf_transfn"("internal", "anyelement") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_asgeobuf_transfn"("internal", "anyelement") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_asgeobuf_transfn"("internal", "anyelement") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_asgeobuf_transfn"("internal", "anyelement", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_asgeobuf_transfn"("internal", "anyelement", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_asgeobuf_transfn"("internal", "anyelement", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_asgeobuf_transfn"("internal", "anyelement", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_asmvt_combinefn"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_combinefn"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_combinefn"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_combinefn"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_asmvt_deserialfn"("bytea", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_deserialfn"("bytea", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_deserialfn"("bytea", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_deserialfn"("bytea", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_asmvt_finalfn"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_finalfn"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_finalfn"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_finalfn"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_asmvt_serialfn"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_serialfn"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_serialfn"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_serialfn"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement", "text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement", "text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement", "text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement", "text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement", "text", integer, "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement", "text", integer, "text") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement", "text", integer, "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement", "text", integer, "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement", "text", integer, "text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement", "text", integer, "text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement", "text", integer, "text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_asmvt_transfn"("internal", "anyelement", "text", integer, "text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_geometry_accum_transfn"("internal", "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_geometry_accum_transfn"("internal", "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_geometry_accum_transfn"("internal", "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_geometry_accum_transfn"("internal", "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_geometry_accum_transfn"("internal", "public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_geometry_accum_transfn"("internal", "public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_geometry_accum_transfn"("internal", "public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_geometry_accum_transfn"("internal", "public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_geometry_accum_transfn"("internal", "public"."geometry", double precision, integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_geometry_accum_transfn"("internal", "public"."geometry", double precision, integer) TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_geometry_accum_transfn"("internal", "public"."geometry", double precision, integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_geometry_accum_transfn"("internal", "public"."geometry", double precision, integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_geometry_clusterintersecting_finalfn"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_geometry_clusterintersecting_finalfn"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_geometry_clusterintersecting_finalfn"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_geometry_clusterintersecting_finalfn"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_geometry_clusterwithin_finalfn"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_geometry_clusterwithin_finalfn"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_geometry_clusterwithin_finalfn"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_geometry_clusterwithin_finalfn"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_geometry_collect_finalfn"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_geometry_collect_finalfn"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_geometry_collect_finalfn"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_geometry_collect_finalfn"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_geometry_makeline_finalfn"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_geometry_makeline_finalfn"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_geometry_makeline_finalfn"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_geometry_makeline_finalfn"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_geometry_polygonize_finalfn"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_geometry_polygonize_finalfn"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_geometry_polygonize_finalfn"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_geometry_polygonize_finalfn"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_combinefn"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_combinefn"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_combinefn"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_combinefn"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_deserialfn"("bytea", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_deserialfn"("bytea", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_deserialfn"("bytea", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_deserialfn"("bytea", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_finalfn"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_finalfn"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_finalfn"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_finalfn"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_serialfn"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_serialfn"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_serialfn"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_serialfn"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_transfn"("internal", "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_transfn"("internal", "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_transfn"("internal", "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_transfn"("internal", "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_transfn"("internal", "public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_transfn"("internal", "public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_transfn"("internal", "public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."pgis_geometry_union_parallel_transfn"("internal", "public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."populate_geometry_columns"("use_typmod" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."populate_geometry_columns"("use_typmod" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."populate_geometry_columns"("use_typmod" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."populate_geometry_columns"("use_typmod" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."populate_geometry_columns"("tbl_oid" "oid", "use_typmod" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."populate_geometry_columns"("tbl_oid" "oid", "use_typmod" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."populate_geometry_columns"("tbl_oid" "oid", "use_typmod" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."populate_geometry_columns"("tbl_oid" "oid", "use_typmod" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_addbbox"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_addbbox"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_addbbox"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_addbbox"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_cache_bbox"() TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_cache_bbox"() TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_cache_bbox"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_cache_bbox"() TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_constraint_dims"("geomschema" "text", "geomtable" "text", "geomcolumn" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_constraint_dims"("geomschema" "text", "geomtable" "text", "geomcolumn" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_constraint_dims"("geomschema" "text", "geomtable" "text", "geomcolumn" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_constraint_dims"("geomschema" "text", "geomtable" "text", "geomcolumn" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_constraint_srid"("geomschema" "text", "geomtable" "text", "geomcolumn" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_constraint_srid"("geomschema" "text", "geomtable" "text", "geomcolumn" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_constraint_srid"("geomschema" "text", "geomtable" "text", "geomcolumn" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_constraint_srid"("geomschema" "text", "geomtable" "text", "geomcolumn" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_constraint_type"("geomschema" "text", "geomtable" "text", "geomcolumn" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_constraint_type"("geomschema" "text", "geomtable" "text", "geomcolumn" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_constraint_type"("geomschema" "text", "geomtable" "text", "geomcolumn" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_constraint_type"("geomschema" "text", "geomtable" "text", "geomcolumn" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_dropbbox"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_dropbbox"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_dropbbox"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_dropbbox"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_extensions_upgrade"() TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_extensions_upgrade"() TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_extensions_upgrade"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_extensions_upgrade"() TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_full_version"() TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_full_version"() TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_full_version"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_full_version"() TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_geos_noop"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_geos_noop"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_geos_noop"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_geos_noop"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_geos_version"() TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_geos_version"() TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_geos_version"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_geos_version"() TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_getbbox"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_getbbox"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_getbbox"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_getbbox"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_hasbbox"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_hasbbox"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_hasbbox"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_hasbbox"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_index_supportfn"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_index_supportfn"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_index_supportfn"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_index_supportfn"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_lib_build_date"() TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_lib_build_date"() TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_lib_build_date"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_lib_build_date"() TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_lib_revision"() TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_lib_revision"() TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_lib_revision"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_lib_revision"() TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_lib_version"() TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_lib_version"() TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_lib_version"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_lib_version"() TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_libjson_version"() TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_libjson_version"() TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_libjson_version"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_libjson_version"() TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_liblwgeom_version"() TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_liblwgeom_version"() TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_liblwgeom_version"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_liblwgeom_version"() TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_libprotobuf_version"() TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_libprotobuf_version"() TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_libprotobuf_version"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_libprotobuf_version"() TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_libxml_version"() TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_libxml_version"() TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_libxml_version"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_libxml_version"() TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_noop"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_noop"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_noop"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_noop"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_proj_version"() TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_proj_version"() TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_proj_version"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_proj_version"() TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_scripts_build_date"() TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_scripts_build_date"() TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_scripts_build_date"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_scripts_build_date"() TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_scripts_installed"() TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_scripts_installed"() TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_scripts_installed"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_scripts_installed"() TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_scripts_released"() TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_scripts_released"() TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_scripts_released"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_scripts_released"() TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_svn_version"() TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_svn_version"() TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_svn_version"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_svn_version"() TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_transform_geometry"("geom" "public"."geometry", "text", "text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_transform_geometry"("geom" "public"."geometry", "text", "text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_transform_geometry"("geom" "public"."geometry", "text", "text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_transform_geometry"("geom" "public"."geometry", "text", "text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_type_name"("geomname" character varying, "coord_dimension" integer, "use_new_name" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_type_name"("geomname" character varying, "coord_dimension" integer, "use_new_name" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_type_name"("geomname" character varying, "coord_dimension" integer, "use_new_name" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_type_name"("geomname" character varying, "coord_dimension" integer, "use_new_name" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_typmod_dims"(integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_typmod_dims"(integer) TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_typmod_dims"(integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_typmod_dims"(integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_typmod_srid"(integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_typmod_srid"(integer) TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_typmod_srid"(integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_typmod_srid"(integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_typmod_type"(integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_typmod_type"(integer) TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_typmod_type"(integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_typmod_type"(integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_version"() TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_version"() TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_version"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_version"() TO "service_role";



GRANT ALL ON FUNCTION "public"."postgis_wagyu_version"() TO "postgres";
GRANT ALL ON FUNCTION "public"."postgis_wagyu_version"() TO "anon";
GRANT ALL ON FUNCTION "public"."postgis_wagyu_version"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."postgis_wagyu_version"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."profile_adult_transition_due"("p_dob" "date", "p_tier" integer, "p_ntrp" numeric, "p_managing" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."profile_adult_transition_due"("p_dob" "date", "p_tier" integer, "p_ntrp" numeric, "p_managing" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."profile_adult_transition_due"("p_dob" "date", "p_tier" integer, "p_ntrp" numeric, "p_managing" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."profile_is_minor"("p_dob" "date", "p_tier" integer, "p_ntrp" numeric, "p_managing" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."profile_is_minor"("p_dob" "date", "p_tier" integer, "p_ntrp" numeric, "p_managing" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."profile_is_minor"("p_dob" "date", "p_tier" integer, "p_ntrp" numeric, "p_managing" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."profiles_age_guard"() TO "anon";
GRANT ALL ON FUNCTION "public"."profiles_age_guard"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."profiles_age_guard"() TO "service_role";



GRANT ALL ON FUNCTION "public"."profiles_protect_client_fields"() TO "anon";
GRANT ALL ON FUNCTION "public"."profiles_protect_client_fields"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."profiles_protect_client_fields"() TO "service_role";



GRANT ALL ON FUNCTION "public"."profiles_set_invite_code"() TO "anon";
GRANT ALL ON FUNCTION "public"."profiles_set_invite_code"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."profiles_set_invite_code"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."rate_myself"("p_ntrp" numeric) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."rate_myself"("p_ntrp" numeric) TO "authenticated";
GRANT ALL ON FUNCTION "public"."rate_myself"("p_ntrp" numeric) TO "service_role";



GRANT ALL ON FUNCTION "public"."regexp_match"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."regexp_match"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."regexp_match"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."regexp_match"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."regexp_match"("public"."citext", "public"."citext", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."regexp_match"("public"."citext", "public"."citext", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."regexp_match"("public"."citext", "public"."citext", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."regexp_match"("public"."citext", "public"."citext", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."regexp_matches"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."regexp_matches"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."regexp_matches"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."regexp_matches"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."regexp_matches"("public"."citext", "public"."citext", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."regexp_matches"("public"."citext", "public"."citext", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."regexp_matches"("public"."citext", "public"."citext", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."regexp_matches"("public"."citext", "public"."citext", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."regexp_replace"("public"."citext", "public"."citext", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."regexp_replace"("public"."citext", "public"."citext", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."regexp_replace"("public"."citext", "public"."citext", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."regexp_replace"("public"."citext", "public"."citext", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."regexp_replace"("public"."citext", "public"."citext", "text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."regexp_replace"("public"."citext", "public"."citext", "text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."regexp_replace"("public"."citext", "public"."citext", "text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."regexp_replace"("public"."citext", "public"."citext", "text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."regexp_split_to_array"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."regexp_split_to_array"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."regexp_split_to_array"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."regexp_split_to_array"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."regexp_split_to_array"("public"."citext", "public"."citext", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."regexp_split_to_array"("public"."citext", "public"."citext", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."regexp_split_to_array"("public"."citext", "public"."citext", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."regexp_split_to_array"("public"."citext", "public"."citext", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."regexp_split_to_table"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."regexp_split_to_table"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."regexp_split_to_table"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."regexp_split_to_table"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."regexp_split_to_table"("public"."citext", "public"."citext", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."regexp_split_to_table"("public"."citext", "public"."citext", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."regexp_split_to_table"("public"."citext", "public"."citext", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."regexp_split_to_table"("public"."citext", "public"."citext", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."replace"("public"."citext", "public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."replace"("public"."citext", "public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."replace"("public"."citext", "public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."replace"("public"."citext", "public"."citext", "public"."citext") TO "service_role";



REVOKE ALL ON FUNCTION "public"."report_match_result"("p_challenge_id" "uuid", "p_winner_id" "uuid", "p_score" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."report_match_result"("p_challenge_id" "uuid", "p_winner_id" "uuid", "p_score" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."report_match_result"("p_challenge_id" "uuid", "p_winner_id" "uuid", "p_score" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."report_match_result_impl"("p_challenge_id" "uuid", "p_winner_id" "uuid", "p_score" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."report_match_result_impl"("p_challenge_id" "uuid", "p_winner_id" "uuid", "p_score" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."rls_auto_enable"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."rls_auto_enable"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."same_bracket_as_me"("target" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."same_bracket_as_me"("target" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."same_bracket_as_me"("target" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."shares_family_with_me"("target" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."shares_family_with_me"("target" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."shares_family_with_me"("target" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."singles_season_start"("d" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."singles_season_start"("d" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."singles_season_start"("d" "date") TO "service_role";



GRANT ALL ON FUNCTION "public"."split_part"("public"."citext", "public"."citext", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."split_part"("public"."citext", "public"."citext", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."split_part"("public"."citext", "public"."citext", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."split_part"("public"."citext", "public"."citext", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_3dclosestpoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_3dclosestpoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_3dclosestpoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_3dclosestpoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_3ddfullywithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_3ddfullywithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_3ddfullywithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_3ddfullywithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_3ddistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_3ddistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_3ddistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_3ddistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_3ddwithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_3ddwithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_3ddwithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_3ddwithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_3dintersects"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_3dintersects"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_3dintersects"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_3dintersects"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_3dlength"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_3dlength"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_3dlength"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_3dlength"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_3dlineinterpolatepoint"("public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_3dlineinterpolatepoint"("public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_3dlineinterpolatepoint"("public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_3dlineinterpolatepoint"("public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_3dlongestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_3dlongestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_3dlongestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_3dlongestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_3dmakebox"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_3dmakebox"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_3dmakebox"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_3dmakebox"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_3dmaxdistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_3dmaxdistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_3dmaxdistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_3dmaxdistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_3dperimeter"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_3dperimeter"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_3dperimeter"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_3dperimeter"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_3dshortestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_3dshortestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_3dshortestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_3dshortestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_addmeasure"("public"."geometry", double precision, double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_addmeasure"("public"."geometry", double precision, double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_addmeasure"("public"."geometry", double precision, double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_addmeasure"("public"."geometry", double precision, double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_addpoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_addpoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_addpoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_addpoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_addpoint"("geom1" "public"."geometry", "geom2" "public"."geometry", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_addpoint"("geom1" "public"."geometry", "geom2" "public"."geometry", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_addpoint"("geom1" "public"."geometry", "geom2" "public"."geometry", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_addpoint"("geom1" "public"."geometry", "geom2" "public"."geometry", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_affine"("public"."geometry", double precision, double precision, double precision, double precision, double precision, double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_affine"("public"."geometry", double precision, double precision, double precision, double precision, double precision, double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_affine"("public"."geometry", double precision, double precision, double precision, double precision, double precision, double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_affine"("public"."geometry", double precision, double precision, double precision, double precision, double precision, double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_affine"("public"."geometry", double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_affine"("public"."geometry", double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_affine"("public"."geometry", double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_affine"("public"."geometry", double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision, double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_angle"("line1" "public"."geometry", "line2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_angle"("line1" "public"."geometry", "line2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_angle"("line1" "public"."geometry", "line2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_angle"("line1" "public"."geometry", "line2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_angle"("pt1" "public"."geometry", "pt2" "public"."geometry", "pt3" "public"."geometry", "pt4" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_angle"("pt1" "public"."geometry", "pt2" "public"."geometry", "pt3" "public"."geometry", "pt4" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_angle"("pt1" "public"."geometry", "pt2" "public"."geometry", "pt3" "public"."geometry", "pt4" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_angle"("pt1" "public"."geometry", "pt2" "public"."geometry", "pt3" "public"."geometry", "pt4" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_area"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_area"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_area"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_area"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_area"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_area"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_area"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_area"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_area"("geog" "public"."geography", "use_spheroid" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_area"("geog" "public"."geography", "use_spheroid" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_area"("geog" "public"."geography", "use_spheroid" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_area"("geog" "public"."geography", "use_spheroid" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_area2d"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_area2d"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_area2d"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_area2d"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asbinary"("public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asbinary"("public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asbinary"("public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asbinary"("public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asbinary"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asbinary"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asbinary"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asbinary"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asbinary"("public"."geography", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asbinary"("public"."geography", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asbinary"("public"."geography", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asbinary"("public"."geography", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asbinary"("public"."geometry", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asbinary"("public"."geometry", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asbinary"("public"."geometry", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asbinary"("public"."geometry", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asencodedpolyline"("geom" "public"."geometry", "nprecision" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asencodedpolyline"("geom" "public"."geometry", "nprecision" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_asencodedpolyline"("geom" "public"."geometry", "nprecision" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asencodedpolyline"("geom" "public"."geometry", "nprecision" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asewkb"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asewkb"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asewkb"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asewkb"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asewkb"("public"."geometry", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asewkb"("public"."geometry", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asewkb"("public"."geometry", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asewkb"("public"."geometry", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asewkt"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asewkt"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asewkt"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asewkt"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asewkt"("public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asewkt"("public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asewkt"("public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asewkt"("public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asewkt"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asewkt"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asewkt"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asewkt"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asewkt"("public"."geography", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asewkt"("public"."geography", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_asewkt"("public"."geography", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asewkt"("public"."geography", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asewkt"("public"."geometry", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asewkt"("public"."geometry", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_asewkt"("public"."geometry", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asewkt"("public"."geometry", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asgeojson"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asgeojson"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asgeojson"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asgeojson"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asgeojson"("geog" "public"."geography", "maxdecimaldigits" integer, "options" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asgeojson"("geog" "public"."geography", "maxdecimaldigits" integer, "options" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_asgeojson"("geog" "public"."geography", "maxdecimaldigits" integer, "options" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asgeojson"("geog" "public"."geography", "maxdecimaldigits" integer, "options" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asgeojson"("geom" "public"."geometry", "maxdecimaldigits" integer, "options" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asgeojson"("geom" "public"."geometry", "maxdecimaldigits" integer, "options" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_asgeojson"("geom" "public"."geometry", "maxdecimaldigits" integer, "options" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asgeojson"("geom" "public"."geometry", "maxdecimaldigits" integer, "options" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asgeojson"("r" "record", "geom_column" "text", "maxdecimaldigits" integer, "pretty_bool" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asgeojson"("r" "record", "geom_column" "text", "maxdecimaldigits" integer, "pretty_bool" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_asgeojson"("r" "record", "geom_column" "text", "maxdecimaldigits" integer, "pretty_bool" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asgeojson"("r" "record", "geom_column" "text", "maxdecimaldigits" integer, "pretty_bool" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asgml"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asgml"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asgml"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asgml"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asgml"("geom" "public"."geometry", "maxdecimaldigits" integer, "options" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asgml"("geom" "public"."geometry", "maxdecimaldigits" integer, "options" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_asgml"("geom" "public"."geometry", "maxdecimaldigits" integer, "options" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asgml"("geom" "public"."geometry", "maxdecimaldigits" integer, "options" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asgml"("geog" "public"."geography", "maxdecimaldigits" integer, "options" integer, "nprefix" "text", "id" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asgml"("geog" "public"."geography", "maxdecimaldigits" integer, "options" integer, "nprefix" "text", "id" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asgml"("geog" "public"."geography", "maxdecimaldigits" integer, "options" integer, "nprefix" "text", "id" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asgml"("geog" "public"."geography", "maxdecimaldigits" integer, "options" integer, "nprefix" "text", "id" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asgml"("version" integer, "geog" "public"."geography", "maxdecimaldigits" integer, "options" integer, "nprefix" "text", "id" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asgml"("version" integer, "geog" "public"."geography", "maxdecimaldigits" integer, "options" integer, "nprefix" "text", "id" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asgml"("version" integer, "geog" "public"."geography", "maxdecimaldigits" integer, "options" integer, "nprefix" "text", "id" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asgml"("version" integer, "geog" "public"."geography", "maxdecimaldigits" integer, "options" integer, "nprefix" "text", "id" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asgml"("version" integer, "geom" "public"."geometry", "maxdecimaldigits" integer, "options" integer, "nprefix" "text", "id" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asgml"("version" integer, "geom" "public"."geometry", "maxdecimaldigits" integer, "options" integer, "nprefix" "text", "id" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asgml"("version" integer, "geom" "public"."geometry", "maxdecimaldigits" integer, "options" integer, "nprefix" "text", "id" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asgml"("version" integer, "geom" "public"."geometry", "maxdecimaldigits" integer, "options" integer, "nprefix" "text", "id" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_ashexewkb"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_ashexewkb"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_ashexewkb"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_ashexewkb"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_ashexewkb"("public"."geometry", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_ashexewkb"("public"."geometry", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_ashexewkb"("public"."geometry", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_ashexewkb"("public"."geometry", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_askml"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_askml"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_askml"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_askml"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_askml"("geog" "public"."geography", "maxdecimaldigits" integer, "nprefix" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_askml"("geog" "public"."geography", "maxdecimaldigits" integer, "nprefix" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_askml"("geog" "public"."geography", "maxdecimaldigits" integer, "nprefix" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_askml"("geog" "public"."geography", "maxdecimaldigits" integer, "nprefix" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_askml"("geom" "public"."geometry", "maxdecimaldigits" integer, "nprefix" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_askml"("geom" "public"."geometry", "maxdecimaldigits" integer, "nprefix" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_askml"("geom" "public"."geometry", "maxdecimaldigits" integer, "nprefix" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_askml"("geom" "public"."geometry", "maxdecimaldigits" integer, "nprefix" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_aslatlontext"("geom" "public"."geometry", "tmpl" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_aslatlontext"("geom" "public"."geometry", "tmpl" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_aslatlontext"("geom" "public"."geometry", "tmpl" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_aslatlontext"("geom" "public"."geometry", "tmpl" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asmarc21"("geom" "public"."geometry", "format" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asmarc21"("geom" "public"."geometry", "format" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asmarc21"("geom" "public"."geometry", "format" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asmarc21"("geom" "public"."geometry", "format" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asmvtgeom"("geom" "public"."geometry", "bounds" "public"."box2d", "extent" integer, "buffer" integer, "clip_geom" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asmvtgeom"("geom" "public"."geometry", "bounds" "public"."box2d", "extent" integer, "buffer" integer, "clip_geom" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_asmvtgeom"("geom" "public"."geometry", "bounds" "public"."box2d", "extent" integer, "buffer" integer, "clip_geom" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asmvtgeom"("geom" "public"."geometry", "bounds" "public"."box2d", "extent" integer, "buffer" integer, "clip_geom" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_assvg"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_assvg"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_assvg"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_assvg"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_assvg"("geog" "public"."geography", "rel" integer, "maxdecimaldigits" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_assvg"("geog" "public"."geography", "rel" integer, "maxdecimaldigits" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_assvg"("geog" "public"."geography", "rel" integer, "maxdecimaldigits" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_assvg"("geog" "public"."geography", "rel" integer, "maxdecimaldigits" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_assvg"("geom" "public"."geometry", "rel" integer, "maxdecimaldigits" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_assvg"("geom" "public"."geometry", "rel" integer, "maxdecimaldigits" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_assvg"("geom" "public"."geometry", "rel" integer, "maxdecimaldigits" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_assvg"("geom" "public"."geometry", "rel" integer, "maxdecimaldigits" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_astext"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_astext"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_astext"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_astext"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_astext"("public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_astext"("public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."st_astext"("public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_astext"("public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_astext"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_astext"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_astext"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_astext"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_astext"("public"."geography", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_astext"("public"."geography", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_astext"("public"."geography", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_astext"("public"."geography", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_astext"("public"."geometry", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_astext"("public"."geometry", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_astext"("public"."geometry", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_astext"("public"."geometry", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_astwkb"("geom" "public"."geometry", "prec" integer, "prec_z" integer, "prec_m" integer, "with_sizes" boolean, "with_boxes" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_astwkb"("geom" "public"."geometry", "prec" integer, "prec_z" integer, "prec_m" integer, "with_sizes" boolean, "with_boxes" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_astwkb"("geom" "public"."geometry", "prec" integer, "prec_z" integer, "prec_m" integer, "with_sizes" boolean, "with_boxes" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_astwkb"("geom" "public"."geometry", "prec" integer, "prec_z" integer, "prec_m" integer, "with_sizes" boolean, "with_boxes" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_astwkb"("geom" "public"."geometry"[], "ids" bigint[], "prec" integer, "prec_z" integer, "prec_m" integer, "with_sizes" boolean, "with_boxes" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_astwkb"("geom" "public"."geometry"[], "ids" bigint[], "prec" integer, "prec_z" integer, "prec_m" integer, "with_sizes" boolean, "with_boxes" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_astwkb"("geom" "public"."geometry"[], "ids" bigint[], "prec" integer, "prec_z" integer, "prec_m" integer, "with_sizes" boolean, "with_boxes" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_astwkb"("geom" "public"."geometry"[], "ids" bigint[], "prec" integer, "prec_z" integer, "prec_m" integer, "with_sizes" boolean, "with_boxes" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asx3d"("geom" "public"."geometry", "maxdecimaldigits" integer, "options" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asx3d"("geom" "public"."geometry", "maxdecimaldigits" integer, "options" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_asx3d"("geom" "public"."geometry", "maxdecimaldigits" integer, "options" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asx3d"("geom" "public"."geometry", "maxdecimaldigits" integer, "options" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_azimuth"("geog1" "public"."geography", "geog2" "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_azimuth"("geog1" "public"."geography", "geog2" "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."st_azimuth"("geog1" "public"."geography", "geog2" "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_azimuth"("geog1" "public"."geography", "geog2" "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_azimuth"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_azimuth"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_azimuth"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_azimuth"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_bdmpolyfromtext"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_bdmpolyfromtext"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_bdmpolyfromtext"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_bdmpolyfromtext"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_bdpolyfromtext"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_bdpolyfromtext"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_bdpolyfromtext"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_bdpolyfromtext"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_boundary"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_boundary"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_boundary"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_boundary"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_boundingdiagonal"("geom" "public"."geometry", "fits" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_boundingdiagonal"("geom" "public"."geometry", "fits" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_boundingdiagonal"("geom" "public"."geometry", "fits" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_boundingdiagonal"("geom" "public"."geometry", "fits" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_box2dfromgeohash"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_box2dfromgeohash"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_box2dfromgeohash"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_box2dfromgeohash"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_buffer"("text", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_buffer"("text", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_buffer"("text", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_buffer"("text", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_buffer"("public"."geography", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_buffer"("public"."geography", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_buffer"("public"."geography", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_buffer"("public"."geography", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_buffer"("text", double precision, integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_buffer"("text", double precision, integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_buffer"("text", double precision, integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_buffer"("text", double precision, integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_buffer"("text", double precision, "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_buffer"("text", double precision, "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_buffer"("text", double precision, "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_buffer"("text", double precision, "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_buffer"("public"."geography", double precision, integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_buffer"("public"."geography", double precision, integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_buffer"("public"."geography", double precision, integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_buffer"("public"."geography", double precision, integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_buffer"("public"."geography", double precision, "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_buffer"("public"."geography", double precision, "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_buffer"("public"."geography", double precision, "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_buffer"("public"."geography", double precision, "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_buffer"("geom" "public"."geometry", "radius" double precision, "quadsegs" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_buffer"("geom" "public"."geometry", "radius" double precision, "quadsegs" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_buffer"("geom" "public"."geometry", "radius" double precision, "quadsegs" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_buffer"("geom" "public"."geometry", "radius" double precision, "quadsegs" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_buffer"("geom" "public"."geometry", "radius" double precision, "options" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_buffer"("geom" "public"."geometry", "radius" double precision, "options" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_buffer"("geom" "public"."geometry", "radius" double precision, "options" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_buffer"("geom" "public"."geometry", "radius" double precision, "options" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_buildarea"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_buildarea"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_buildarea"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_buildarea"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_centroid"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_centroid"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_centroid"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_centroid"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_centroid"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_centroid"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_centroid"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_centroid"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_centroid"("public"."geography", "use_spheroid" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_centroid"("public"."geography", "use_spheroid" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_centroid"("public"."geography", "use_spheroid" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_centroid"("public"."geography", "use_spheroid" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_chaikinsmoothing"("public"."geometry", integer, boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_chaikinsmoothing"("public"."geometry", integer, boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_chaikinsmoothing"("public"."geometry", integer, boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_chaikinsmoothing"("public"."geometry", integer, boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_cleangeometry"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_cleangeometry"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_cleangeometry"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_cleangeometry"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_clipbybox2d"("geom" "public"."geometry", "box" "public"."box2d") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_clipbybox2d"("geom" "public"."geometry", "box" "public"."box2d") TO "anon";
GRANT ALL ON FUNCTION "public"."st_clipbybox2d"("geom" "public"."geometry", "box" "public"."box2d") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_clipbybox2d"("geom" "public"."geometry", "box" "public"."box2d") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_closestpoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_closestpoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_closestpoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_closestpoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_closestpointofapproach"("public"."geometry", "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_closestpointofapproach"("public"."geometry", "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_closestpointofapproach"("public"."geometry", "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_closestpointofapproach"("public"."geometry", "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_clusterdbscan"("public"."geometry", "eps" double precision, "minpoints" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_clusterdbscan"("public"."geometry", "eps" double precision, "minpoints" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_clusterdbscan"("public"."geometry", "eps" double precision, "minpoints" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_clusterdbscan"("public"."geometry", "eps" double precision, "minpoints" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_clusterintersecting"("public"."geometry"[]) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_clusterintersecting"("public"."geometry"[]) TO "anon";
GRANT ALL ON FUNCTION "public"."st_clusterintersecting"("public"."geometry"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_clusterintersecting"("public"."geometry"[]) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_clusterkmeans"("geom" "public"."geometry", "k" integer, "max_radius" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_clusterkmeans"("geom" "public"."geometry", "k" integer, "max_radius" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_clusterkmeans"("geom" "public"."geometry", "k" integer, "max_radius" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_clusterkmeans"("geom" "public"."geometry", "k" integer, "max_radius" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_clusterwithin"("public"."geometry"[], double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_clusterwithin"("public"."geometry"[], double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_clusterwithin"("public"."geometry"[], double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_clusterwithin"("public"."geometry"[], double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_collect"("public"."geometry"[]) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_collect"("public"."geometry"[]) TO "anon";
GRANT ALL ON FUNCTION "public"."st_collect"("public"."geometry"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_collect"("public"."geometry"[]) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_collect"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_collect"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_collect"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_collect"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_collectionextract"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_collectionextract"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_collectionextract"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_collectionextract"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_collectionextract"("public"."geometry", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_collectionextract"("public"."geometry", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_collectionextract"("public"."geometry", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_collectionextract"("public"."geometry", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_collectionhomogenize"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_collectionhomogenize"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_collectionhomogenize"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_collectionhomogenize"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_combinebbox"("public"."box2d", "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_combinebbox"("public"."box2d", "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_combinebbox"("public"."box2d", "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_combinebbox"("public"."box2d", "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_combinebbox"("public"."box3d", "public"."box3d") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_combinebbox"("public"."box3d", "public"."box3d") TO "anon";
GRANT ALL ON FUNCTION "public"."st_combinebbox"("public"."box3d", "public"."box3d") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_combinebbox"("public"."box3d", "public"."box3d") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_combinebbox"("public"."box3d", "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_combinebbox"("public"."box3d", "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_combinebbox"("public"."box3d", "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_combinebbox"("public"."box3d", "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_concavehull"("param_geom" "public"."geometry", "param_pctconvex" double precision, "param_allow_holes" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_concavehull"("param_geom" "public"."geometry", "param_pctconvex" double precision, "param_allow_holes" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_concavehull"("param_geom" "public"."geometry", "param_pctconvex" double precision, "param_allow_holes" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_concavehull"("param_geom" "public"."geometry", "param_pctconvex" double precision, "param_allow_holes" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_contains"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_contains"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_contains"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_contains"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_containsproperly"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_containsproperly"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_containsproperly"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_containsproperly"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_convexhull"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_convexhull"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_convexhull"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_convexhull"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_coorddim"("geometry" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_coorddim"("geometry" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_coorddim"("geometry" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_coorddim"("geometry" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_coveredby"("text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_coveredby"("text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_coveredby"("text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_coveredby"("text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_coveredby"("geog1" "public"."geography", "geog2" "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_coveredby"("geog1" "public"."geography", "geog2" "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."st_coveredby"("geog1" "public"."geography", "geog2" "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_coveredby"("geog1" "public"."geography", "geog2" "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_coveredby"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_coveredby"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_coveredby"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_coveredby"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_covers"("text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_covers"("text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_covers"("text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_covers"("text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_covers"("geog1" "public"."geography", "geog2" "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_covers"("geog1" "public"."geography", "geog2" "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."st_covers"("geog1" "public"."geography", "geog2" "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_covers"("geog1" "public"."geography", "geog2" "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_covers"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_covers"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_covers"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_covers"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_cpawithin"("public"."geometry", "public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_cpawithin"("public"."geometry", "public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_cpawithin"("public"."geometry", "public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_cpawithin"("public"."geometry", "public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_crosses"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_crosses"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_crosses"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_crosses"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_curvetoline"("geom" "public"."geometry", "tol" double precision, "toltype" integer, "flags" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_curvetoline"("geom" "public"."geometry", "tol" double precision, "toltype" integer, "flags" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_curvetoline"("geom" "public"."geometry", "tol" double precision, "toltype" integer, "flags" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_curvetoline"("geom" "public"."geometry", "tol" double precision, "toltype" integer, "flags" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_delaunaytriangles"("g1" "public"."geometry", "tolerance" double precision, "flags" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_delaunaytriangles"("g1" "public"."geometry", "tolerance" double precision, "flags" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_delaunaytriangles"("g1" "public"."geometry", "tolerance" double precision, "flags" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_delaunaytriangles"("g1" "public"."geometry", "tolerance" double precision, "flags" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_dfullywithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_dfullywithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_dfullywithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_dfullywithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_difference"("geom1" "public"."geometry", "geom2" "public"."geometry", "gridsize" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_difference"("geom1" "public"."geometry", "geom2" "public"."geometry", "gridsize" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_difference"("geom1" "public"."geometry", "geom2" "public"."geometry", "gridsize" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_difference"("geom1" "public"."geometry", "geom2" "public"."geometry", "gridsize" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_dimension"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_dimension"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_dimension"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_dimension"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_disjoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_disjoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_disjoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_disjoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_distance"("text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_distance"("text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_distance"("text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_distance"("text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_distance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_distance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_distance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_distance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_distance"("geog1" "public"."geography", "geog2" "public"."geography", "use_spheroid" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_distance"("geog1" "public"."geography", "geog2" "public"."geography", "use_spheroid" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_distance"("geog1" "public"."geography", "geog2" "public"."geography", "use_spheroid" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_distance"("geog1" "public"."geography", "geog2" "public"."geography", "use_spheroid" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_distancecpa"("public"."geometry", "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_distancecpa"("public"."geometry", "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_distancecpa"("public"."geometry", "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_distancecpa"("public"."geometry", "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_distancesphere"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_distancesphere"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_distancesphere"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_distancesphere"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_distancesphere"("geom1" "public"."geometry", "geom2" "public"."geometry", "radius" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_distancesphere"("geom1" "public"."geometry", "geom2" "public"."geometry", "radius" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_distancesphere"("geom1" "public"."geometry", "geom2" "public"."geometry", "radius" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_distancesphere"("geom1" "public"."geometry", "geom2" "public"."geometry", "radius" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_distancespheroid"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_distancespheroid"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_distancespheroid"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_distancespheroid"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_distancespheroid"("geom1" "public"."geometry", "geom2" "public"."geometry", "public"."spheroid") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_distancespheroid"("geom1" "public"."geometry", "geom2" "public"."geometry", "public"."spheroid") TO "anon";
GRANT ALL ON FUNCTION "public"."st_distancespheroid"("geom1" "public"."geometry", "geom2" "public"."geometry", "public"."spheroid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_distancespheroid"("geom1" "public"."geometry", "geom2" "public"."geometry", "public"."spheroid") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_dump"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_dump"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_dump"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_dump"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_dumppoints"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_dumppoints"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_dumppoints"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_dumppoints"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_dumprings"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_dumprings"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_dumprings"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_dumprings"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_dumpsegments"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_dumpsegments"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_dumpsegments"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_dumpsegments"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_dwithin"("text", "text", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_dwithin"("text", "text", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_dwithin"("text", "text", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_dwithin"("text", "text", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_dwithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_dwithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_dwithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_dwithin"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_dwithin"("geog1" "public"."geography", "geog2" "public"."geography", "tolerance" double precision, "use_spheroid" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_dwithin"("geog1" "public"."geography", "geog2" "public"."geography", "tolerance" double precision, "use_spheroid" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_dwithin"("geog1" "public"."geography", "geog2" "public"."geography", "tolerance" double precision, "use_spheroid" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_dwithin"("geog1" "public"."geography", "geog2" "public"."geography", "tolerance" double precision, "use_spheroid" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_endpoint"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_endpoint"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_endpoint"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_endpoint"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_envelope"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_envelope"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_envelope"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_envelope"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_equals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_equals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_equals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_equals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_estimatedextent"("text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_estimatedextent"("text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_estimatedextent"("text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_estimatedextent"("text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_estimatedextent"("text", "text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_estimatedextent"("text", "text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_estimatedextent"("text", "text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_estimatedextent"("text", "text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_estimatedextent"("text", "text", "text", boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_estimatedextent"("text", "text", "text", boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_estimatedextent"("text", "text", "text", boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_estimatedextent"("text", "text", "text", boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_expand"("public"."box2d", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_expand"("public"."box2d", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_expand"("public"."box2d", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_expand"("public"."box2d", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_expand"("public"."box3d", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_expand"("public"."box3d", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_expand"("public"."box3d", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_expand"("public"."box3d", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_expand"("public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_expand"("public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_expand"("public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_expand"("public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_expand"("box" "public"."box2d", "dx" double precision, "dy" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_expand"("box" "public"."box2d", "dx" double precision, "dy" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_expand"("box" "public"."box2d", "dx" double precision, "dy" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_expand"("box" "public"."box2d", "dx" double precision, "dy" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_expand"("box" "public"."box3d", "dx" double precision, "dy" double precision, "dz" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_expand"("box" "public"."box3d", "dx" double precision, "dy" double precision, "dz" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_expand"("box" "public"."box3d", "dx" double precision, "dy" double precision, "dz" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_expand"("box" "public"."box3d", "dx" double precision, "dy" double precision, "dz" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_expand"("geom" "public"."geometry", "dx" double precision, "dy" double precision, "dz" double precision, "dm" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_expand"("geom" "public"."geometry", "dx" double precision, "dy" double precision, "dz" double precision, "dm" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_expand"("geom" "public"."geometry", "dx" double precision, "dy" double precision, "dz" double precision, "dm" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_expand"("geom" "public"."geometry", "dx" double precision, "dy" double precision, "dz" double precision, "dm" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_exteriorring"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_exteriorring"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_exteriorring"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_exteriorring"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_filterbym"("public"."geometry", double precision, double precision, boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_filterbym"("public"."geometry", double precision, double precision, boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_filterbym"("public"."geometry", double precision, double precision, boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_filterbym"("public"."geometry", double precision, double precision, boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_findextent"("text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_findextent"("text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_findextent"("text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_findextent"("text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_findextent"("text", "text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_findextent"("text", "text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_findextent"("text", "text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_findextent"("text", "text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_flipcoordinates"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_flipcoordinates"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_flipcoordinates"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_flipcoordinates"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_force2d"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_force2d"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_force2d"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_force2d"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_force3d"("geom" "public"."geometry", "zvalue" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_force3d"("geom" "public"."geometry", "zvalue" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_force3d"("geom" "public"."geometry", "zvalue" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_force3d"("geom" "public"."geometry", "zvalue" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_force3dm"("geom" "public"."geometry", "mvalue" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_force3dm"("geom" "public"."geometry", "mvalue" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_force3dm"("geom" "public"."geometry", "mvalue" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_force3dm"("geom" "public"."geometry", "mvalue" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_force3dz"("geom" "public"."geometry", "zvalue" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_force3dz"("geom" "public"."geometry", "zvalue" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_force3dz"("geom" "public"."geometry", "zvalue" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_force3dz"("geom" "public"."geometry", "zvalue" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_force4d"("geom" "public"."geometry", "zvalue" double precision, "mvalue" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_force4d"("geom" "public"."geometry", "zvalue" double precision, "mvalue" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_force4d"("geom" "public"."geometry", "zvalue" double precision, "mvalue" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_force4d"("geom" "public"."geometry", "zvalue" double precision, "mvalue" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_forcecollection"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_forcecollection"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_forcecollection"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_forcecollection"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_forcecurve"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_forcecurve"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_forcecurve"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_forcecurve"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_forcepolygonccw"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_forcepolygonccw"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_forcepolygonccw"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_forcepolygonccw"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_forcepolygoncw"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_forcepolygoncw"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_forcepolygoncw"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_forcepolygoncw"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_forcerhr"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_forcerhr"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_forcerhr"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_forcerhr"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_forcesfs"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_forcesfs"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_forcesfs"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_forcesfs"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_forcesfs"("public"."geometry", "version" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_forcesfs"("public"."geometry", "version" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_forcesfs"("public"."geometry", "version" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_forcesfs"("public"."geometry", "version" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_frechetdistance"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_frechetdistance"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_frechetdistance"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_frechetdistance"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_fromflatgeobuf"("anyelement", "bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_fromflatgeobuf"("anyelement", "bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."st_fromflatgeobuf"("anyelement", "bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_fromflatgeobuf"("anyelement", "bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_fromflatgeobuftotable"("text", "text", "bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_fromflatgeobuftotable"("text", "text", "bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."st_fromflatgeobuftotable"("text", "text", "bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_fromflatgeobuftotable"("text", "text", "bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_generatepoints"("area" "public"."geometry", "npoints" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_generatepoints"("area" "public"."geometry", "npoints" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_generatepoints"("area" "public"."geometry", "npoints" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_generatepoints"("area" "public"."geometry", "npoints" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_generatepoints"("area" "public"."geometry", "npoints" integer, "seed" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_generatepoints"("area" "public"."geometry", "npoints" integer, "seed" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_generatepoints"("area" "public"."geometry", "npoints" integer, "seed" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_generatepoints"("area" "public"."geometry", "npoints" integer, "seed" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geogfromtext"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geogfromtext"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_geogfromtext"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geogfromtext"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geogfromwkb"("bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geogfromwkb"("bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."st_geogfromwkb"("bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geogfromwkb"("bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geographyfromtext"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geographyfromtext"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_geographyfromtext"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geographyfromtext"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geohash"("geog" "public"."geography", "maxchars" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geohash"("geog" "public"."geography", "maxchars" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_geohash"("geog" "public"."geography", "maxchars" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geohash"("geog" "public"."geography", "maxchars" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geohash"("geom" "public"."geometry", "maxchars" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geohash"("geom" "public"."geometry", "maxchars" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_geohash"("geom" "public"."geometry", "maxchars" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geohash"("geom" "public"."geometry", "maxchars" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geomcollfromtext"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geomcollfromtext"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_geomcollfromtext"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geomcollfromtext"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geomcollfromtext"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geomcollfromtext"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_geomcollfromtext"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geomcollfromtext"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geomcollfromwkb"("bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geomcollfromwkb"("bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."st_geomcollfromwkb"("bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geomcollfromwkb"("bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geomcollfromwkb"("bytea", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geomcollfromwkb"("bytea", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_geomcollfromwkb"("bytea", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geomcollfromwkb"("bytea", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geometricmedian"("g" "public"."geometry", "tolerance" double precision, "max_iter" integer, "fail_if_not_converged" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geometricmedian"("g" "public"."geometry", "tolerance" double precision, "max_iter" integer, "fail_if_not_converged" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_geometricmedian"("g" "public"."geometry", "tolerance" double precision, "max_iter" integer, "fail_if_not_converged" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geometricmedian"("g" "public"."geometry", "tolerance" double precision, "max_iter" integer, "fail_if_not_converged" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geometryfromtext"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geometryfromtext"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_geometryfromtext"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geometryfromtext"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geometryfromtext"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geometryfromtext"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_geometryfromtext"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geometryfromtext"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geometryn"("public"."geometry", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geometryn"("public"."geometry", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_geometryn"("public"."geometry", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geometryn"("public"."geometry", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geometrytype"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geometrytype"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_geometrytype"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geometrytype"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geomfromewkb"("bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geomfromewkb"("bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."st_geomfromewkb"("bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geomfromewkb"("bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geomfromewkt"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geomfromewkt"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_geomfromewkt"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geomfromewkt"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geomfromgeohash"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geomfromgeohash"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_geomfromgeohash"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geomfromgeohash"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geomfromgeojson"(json) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geomfromgeojson"(json) TO "anon";
GRANT ALL ON FUNCTION "public"."st_geomfromgeojson"(json) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geomfromgeojson"(json) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geomfromgeojson"("jsonb") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geomfromgeojson"("jsonb") TO "anon";
GRANT ALL ON FUNCTION "public"."st_geomfromgeojson"("jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geomfromgeojson"("jsonb") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geomfromgeojson"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geomfromgeojson"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_geomfromgeojson"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geomfromgeojson"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geomfromgml"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geomfromgml"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_geomfromgml"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geomfromgml"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geomfromgml"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geomfromgml"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_geomfromgml"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geomfromgml"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geomfromkml"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geomfromkml"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_geomfromkml"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geomfromkml"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geomfrommarc21"("marc21xml" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geomfrommarc21"("marc21xml" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_geomfrommarc21"("marc21xml" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geomfrommarc21"("marc21xml" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geomfromtext"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geomfromtext"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_geomfromtext"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geomfromtext"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geomfromtext"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geomfromtext"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_geomfromtext"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geomfromtext"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geomfromtwkb"("bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geomfromtwkb"("bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."st_geomfromtwkb"("bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geomfromtwkb"("bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geomfromwkb"("bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geomfromwkb"("bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."st_geomfromwkb"("bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geomfromwkb"("bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_geomfromwkb"("bytea", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_geomfromwkb"("bytea", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_geomfromwkb"("bytea", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_geomfromwkb"("bytea", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_gmltosql"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_gmltosql"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_gmltosql"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_gmltosql"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_gmltosql"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_gmltosql"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_gmltosql"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_gmltosql"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_hasarc"("geometry" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_hasarc"("geometry" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_hasarc"("geometry" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_hasarc"("geometry" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_hausdorffdistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_hausdorffdistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_hausdorffdistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_hausdorffdistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_hausdorffdistance"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_hausdorffdistance"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_hausdorffdistance"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_hausdorffdistance"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_hexagon"("size" double precision, "cell_i" integer, "cell_j" integer, "origin" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_hexagon"("size" double precision, "cell_i" integer, "cell_j" integer, "origin" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_hexagon"("size" double precision, "cell_i" integer, "cell_j" integer, "origin" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_hexagon"("size" double precision, "cell_i" integer, "cell_j" integer, "origin" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_hexagongrid"("size" double precision, "bounds" "public"."geometry", OUT "geom" "public"."geometry", OUT "i" integer, OUT "j" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_hexagongrid"("size" double precision, "bounds" "public"."geometry", OUT "geom" "public"."geometry", OUT "i" integer, OUT "j" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_hexagongrid"("size" double precision, "bounds" "public"."geometry", OUT "geom" "public"."geometry", OUT "i" integer, OUT "j" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_hexagongrid"("size" double precision, "bounds" "public"."geometry", OUT "geom" "public"."geometry", OUT "i" integer, OUT "j" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_interiorringn"("public"."geometry", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_interiorringn"("public"."geometry", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_interiorringn"("public"."geometry", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_interiorringn"("public"."geometry", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_interpolatepoint"("line" "public"."geometry", "point" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_interpolatepoint"("line" "public"."geometry", "point" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_interpolatepoint"("line" "public"."geometry", "point" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_interpolatepoint"("line" "public"."geometry", "point" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_intersection"("text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_intersection"("text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_intersection"("text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_intersection"("text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_intersection"("public"."geography", "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_intersection"("public"."geography", "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."st_intersection"("public"."geography", "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_intersection"("public"."geography", "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_intersection"("geom1" "public"."geometry", "geom2" "public"."geometry", "gridsize" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_intersection"("geom1" "public"."geometry", "geom2" "public"."geometry", "gridsize" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_intersection"("geom1" "public"."geometry", "geom2" "public"."geometry", "gridsize" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_intersection"("geom1" "public"."geometry", "geom2" "public"."geometry", "gridsize" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_intersects"("text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_intersects"("text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_intersects"("text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_intersects"("text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_intersects"("geog1" "public"."geography", "geog2" "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_intersects"("geog1" "public"."geography", "geog2" "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."st_intersects"("geog1" "public"."geography", "geog2" "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_intersects"("geog1" "public"."geography", "geog2" "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_intersects"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_intersects"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_intersects"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_intersects"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_isclosed"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_isclosed"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_isclosed"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_isclosed"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_iscollection"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_iscollection"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_iscollection"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_iscollection"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_isempty"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_isempty"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_isempty"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_isempty"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_ispolygonccw"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_ispolygonccw"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_ispolygonccw"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_ispolygonccw"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_ispolygoncw"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_ispolygoncw"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_ispolygoncw"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_ispolygoncw"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_isring"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_isring"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_isring"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_isring"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_issimple"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_issimple"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_issimple"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_issimple"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_isvalid"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_isvalid"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_isvalid"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_isvalid"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_isvalid"("public"."geometry", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_isvalid"("public"."geometry", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_isvalid"("public"."geometry", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_isvalid"("public"."geometry", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_isvaliddetail"("geom" "public"."geometry", "flags" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_isvaliddetail"("geom" "public"."geometry", "flags" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_isvaliddetail"("geom" "public"."geometry", "flags" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_isvaliddetail"("geom" "public"."geometry", "flags" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_isvalidreason"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_isvalidreason"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_isvalidreason"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_isvalidreason"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_isvalidreason"("public"."geometry", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_isvalidreason"("public"."geometry", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_isvalidreason"("public"."geometry", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_isvalidreason"("public"."geometry", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_isvalidtrajectory"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_isvalidtrajectory"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_isvalidtrajectory"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_isvalidtrajectory"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_length"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_length"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_length"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_length"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_length"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_length"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_length"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_length"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_length"("geog" "public"."geography", "use_spheroid" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_length"("geog" "public"."geography", "use_spheroid" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_length"("geog" "public"."geography", "use_spheroid" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_length"("geog" "public"."geography", "use_spheroid" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_length2d"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_length2d"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_length2d"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_length2d"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_length2dspheroid"("public"."geometry", "public"."spheroid") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_length2dspheroid"("public"."geometry", "public"."spheroid") TO "anon";
GRANT ALL ON FUNCTION "public"."st_length2dspheroid"("public"."geometry", "public"."spheroid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_length2dspheroid"("public"."geometry", "public"."spheroid") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_lengthspheroid"("public"."geometry", "public"."spheroid") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_lengthspheroid"("public"."geometry", "public"."spheroid") TO "anon";
GRANT ALL ON FUNCTION "public"."st_lengthspheroid"("public"."geometry", "public"."spheroid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_lengthspheroid"("public"."geometry", "public"."spheroid") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_letters"("letters" "text", "font" json) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_letters"("letters" "text", "font" json) TO "anon";
GRANT ALL ON FUNCTION "public"."st_letters"("letters" "text", "font" json) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_letters"("letters" "text", "font" json) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_linecrossingdirection"("line1" "public"."geometry", "line2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_linecrossingdirection"("line1" "public"."geometry", "line2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_linecrossingdirection"("line1" "public"."geometry", "line2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_linecrossingdirection"("line1" "public"."geometry", "line2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_linefromencodedpolyline"("txtin" "text", "nprecision" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_linefromencodedpolyline"("txtin" "text", "nprecision" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_linefromencodedpolyline"("txtin" "text", "nprecision" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_linefromencodedpolyline"("txtin" "text", "nprecision" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_linefrommultipoint"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_linefrommultipoint"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_linefrommultipoint"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_linefrommultipoint"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_linefromtext"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_linefromtext"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_linefromtext"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_linefromtext"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_linefromtext"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_linefromtext"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_linefromtext"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_linefromtext"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_linefromwkb"("bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_linefromwkb"("bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."st_linefromwkb"("bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_linefromwkb"("bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_linefromwkb"("bytea", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_linefromwkb"("bytea", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_linefromwkb"("bytea", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_linefromwkb"("bytea", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_lineinterpolatepoint"("public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_lineinterpolatepoint"("public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_lineinterpolatepoint"("public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_lineinterpolatepoint"("public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_lineinterpolatepoints"("public"."geometry", double precision, "repeat" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_lineinterpolatepoints"("public"."geometry", double precision, "repeat" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_lineinterpolatepoints"("public"."geometry", double precision, "repeat" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_lineinterpolatepoints"("public"."geometry", double precision, "repeat" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_linelocatepoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_linelocatepoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_linelocatepoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_linelocatepoint"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_linemerge"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_linemerge"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_linemerge"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_linemerge"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_linemerge"("public"."geometry", boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_linemerge"("public"."geometry", boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_linemerge"("public"."geometry", boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_linemerge"("public"."geometry", boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_linestringfromwkb"("bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_linestringfromwkb"("bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."st_linestringfromwkb"("bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_linestringfromwkb"("bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_linestringfromwkb"("bytea", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_linestringfromwkb"("bytea", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_linestringfromwkb"("bytea", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_linestringfromwkb"("bytea", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_linesubstring"("public"."geometry", double precision, double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_linesubstring"("public"."geometry", double precision, double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_linesubstring"("public"."geometry", double precision, double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_linesubstring"("public"."geometry", double precision, double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_linetocurve"("geometry" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_linetocurve"("geometry" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_linetocurve"("geometry" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_linetocurve"("geometry" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_locatealong"("geometry" "public"."geometry", "measure" double precision, "leftrightoffset" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_locatealong"("geometry" "public"."geometry", "measure" double precision, "leftrightoffset" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_locatealong"("geometry" "public"."geometry", "measure" double precision, "leftrightoffset" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_locatealong"("geometry" "public"."geometry", "measure" double precision, "leftrightoffset" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_locatebetween"("geometry" "public"."geometry", "frommeasure" double precision, "tomeasure" double precision, "leftrightoffset" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_locatebetween"("geometry" "public"."geometry", "frommeasure" double precision, "tomeasure" double precision, "leftrightoffset" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_locatebetween"("geometry" "public"."geometry", "frommeasure" double precision, "tomeasure" double precision, "leftrightoffset" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_locatebetween"("geometry" "public"."geometry", "frommeasure" double precision, "tomeasure" double precision, "leftrightoffset" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_locatebetweenelevations"("geometry" "public"."geometry", "fromelevation" double precision, "toelevation" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_locatebetweenelevations"("geometry" "public"."geometry", "fromelevation" double precision, "toelevation" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_locatebetweenelevations"("geometry" "public"."geometry", "fromelevation" double precision, "toelevation" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_locatebetweenelevations"("geometry" "public"."geometry", "fromelevation" double precision, "toelevation" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_longestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_longestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_longestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_longestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_m"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_m"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_m"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_m"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_makebox2d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_makebox2d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_makebox2d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_makebox2d"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_makeenvelope"(double precision, double precision, double precision, double precision, integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_makeenvelope"(double precision, double precision, double precision, double precision, integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_makeenvelope"(double precision, double precision, double precision, double precision, integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_makeenvelope"(double precision, double precision, double precision, double precision, integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_makeline"("public"."geometry"[]) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_makeline"("public"."geometry"[]) TO "anon";
GRANT ALL ON FUNCTION "public"."st_makeline"("public"."geometry"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_makeline"("public"."geometry"[]) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_makeline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_makeline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_makeline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_makeline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_makepoint"(double precision, double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_makepoint"(double precision, double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_makepoint"(double precision, double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_makepoint"(double precision, double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_makepoint"(double precision, double precision, double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_makepoint"(double precision, double precision, double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_makepoint"(double precision, double precision, double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_makepoint"(double precision, double precision, double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_makepoint"(double precision, double precision, double precision, double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_makepoint"(double precision, double precision, double precision, double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_makepoint"(double precision, double precision, double precision, double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_makepoint"(double precision, double precision, double precision, double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_makepointm"(double precision, double precision, double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_makepointm"(double precision, double precision, double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_makepointm"(double precision, double precision, double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_makepointm"(double precision, double precision, double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_makepolygon"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_makepolygon"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_makepolygon"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_makepolygon"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_makepolygon"("public"."geometry", "public"."geometry"[]) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_makepolygon"("public"."geometry", "public"."geometry"[]) TO "anon";
GRANT ALL ON FUNCTION "public"."st_makepolygon"("public"."geometry", "public"."geometry"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_makepolygon"("public"."geometry", "public"."geometry"[]) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_makevalid"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_makevalid"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_makevalid"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_makevalid"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_makevalid"("geom" "public"."geometry", "params" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_makevalid"("geom" "public"."geometry", "params" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_makevalid"("geom" "public"."geometry", "params" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_makevalid"("geom" "public"."geometry", "params" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_maxdistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_maxdistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_maxdistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_maxdistance"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_maximuminscribedcircle"("public"."geometry", OUT "center" "public"."geometry", OUT "nearest" "public"."geometry", OUT "radius" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_maximuminscribedcircle"("public"."geometry", OUT "center" "public"."geometry", OUT "nearest" "public"."geometry", OUT "radius" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_maximuminscribedcircle"("public"."geometry", OUT "center" "public"."geometry", OUT "nearest" "public"."geometry", OUT "radius" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_maximuminscribedcircle"("public"."geometry", OUT "center" "public"."geometry", OUT "nearest" "public"."geometry", OUT "radius" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_memsize"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_memsize"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_memsize"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_memsize"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_minimumboundingcircle"("inputgeom" "public"."geometry", "segs_per_quarter" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_minimumboundingcircle"("inputgeom" "public"."geometry", "segs_per_quarter" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_minimumboundingcircle"("inputgeom" "public"."geometry", "segs_per_quarter" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_minimumboundingcircle"("inputgeom" "public"."geometry", "segs_per_quarter" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_minimumboundingradius"("public"."geometry", OUT "center" "public"."geometry", OUT "radius" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_minimumboundingradius"("public"."geometry", OUT "center" "public"."geometry", OUT "radius" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_minimumboundingradius"("public"."geometry", OUT "center" "public"."geometry", OUT "radius" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_minimumboundingradius"("public"."geometry", OUT "center" "public"."geometry", OUT "radius" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_minimumclearance"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_minimumclearance"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_minimumclearance"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_minimumclearance"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_minimumclearanceline"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_minimumclearanceline"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_minimumclearanceline"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_minimumclearanceline"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_mlinefromtext"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_mlinefromtext"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_mlinefromtext"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_mlinefromtext"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_mlinefromtext"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_mlinefromtext"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_mlinefromtext"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_mlinefromtext"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_mlinefromwkb"("bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_mlinefromwkb"("bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."st_mlinefromwkb"("bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_mlinefromwkb"("bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_mlinefromwkb"("bytea", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_mlinefromwkb"("bytea", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_mlinefromwkb"("bytea", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_mlinefromwkb"("bytea", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_mpointfromtext"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_mpointfromtext"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_mpointfromtext"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_mpointfromtext"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_mpointfromtext"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_mpointfromtext"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_mpointfromtext"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_mpointfromtext"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_mpointfromwkb"("bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_mpointfromwkb"("bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."st_mpointfromwkb"("bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_mpointfromwkb"("bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_mpointfromwkb"("bytea", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_mpointfromwkb"("bytea", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_mpointfromwkb"("bytea", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_mpointfromwkb"("bytea", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_mpolyfromtext"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_mpolyfromtext"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_mpolyfromtext"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_mpolyfromtext"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_mpolyfromtext"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_mpolyfromtext"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_mpolyfromtext"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_mpolyfromtext"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_mpolyfromwkb"("bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_mpolyfromwkb"("bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."st_mpolyfromwkb"("bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_mpolyfromwkb"("bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_mpolyfromwkb"("bytea", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_mpolyfromwkb"("bytea", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_mpolyfromwkb"("bytea", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_mpolyfromwkb"("bytea", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_multi"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_multi"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_multi"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_multi"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_multilinefromwkb"("bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_multilinefromwkb"("bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."st_multilinefromwkb"("bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_multilinefromwkb"("bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_multilinestringfromtext"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_multilinestringfromtext"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_multilinestringfromtext"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_multilinestringfromtext"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_multilinestringfromtext"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_multilinestringfromtext"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_multilinestringfromtext"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_multilinestringfromtext"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_multipointfromtext"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_multipointfromtext"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_multipointfromtext"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_multipointfromtext"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_multipointfromwkb"("bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_multipointfromwkb"("bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."st_multipointfromwkb"("bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_multipointfromwkb"("bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_multipointfromwkb"("bytea", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_multipointfromwkb"("bytea", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_multipointfromwkb"("bytea", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_multipointfromwkb"("bytea", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_multipolyfromwkb"("bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_multipolyfromwkb"("bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."st_multipolyfromwkb"("bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_multipolyfromwkb"("bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_multipolyfromwkb"("bytea", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_multipolyfromwkb"("bytea", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_multipolyfromwkb"("bytea", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_multipolyfromwkb"("bytea", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_multipolygonfromtext"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_multipolygonfromtext"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_multipolygonfromtext"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_multipolygonfromtext"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_multipolygonfromtext"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_multipolygonfromtext"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_multipolygonfromtext"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_multipolygonfromtext"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_ndims"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_ndims"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_ndims"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_ndims"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_node"("g" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_node"("g" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_node"("g" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_node"("g" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_normalize"("geom" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_normalize"("geom" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_normalize"("geom" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_normalize"("geom" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_npoints"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_npoints"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_npoints"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_npoints"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_nrings"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_nrings"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_nrings"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_nrings"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_numgeometries"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_numgeometries"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_numgeometries"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_numgeometries"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_numinteriorring"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_numinteriorring"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_numinteriorring"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_numinteriorring"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_numinteriorrings"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_numinteriorrings"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_numinteriorrings"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_numinteriorrings"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_numpatches"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_numpatches"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_numpatches"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_numpatches"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_numpoints"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_numpoints"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_numpoints"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_numpoints"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_offsetcurve"("line" "public"."geometry", "distance" double precision, "params" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_offsetcurve"("line" "public"."geometry", "distance" double precision, "params" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_offsetcurve"("line" "public"."geometry", "distance" double precision, "params" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_offsetcurve"("line" "public"."geometry", "distance" double precision, "params" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_orderingequals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_orderingequals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_orderingequals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_orderingequals"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_orientedenvelope"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_orientedenvelope"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_orientedenvelope"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_orientedenvelope"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_overlaps"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_overlaps"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_overlaps"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_overlaps"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_patchn"("public"."geometry", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_patchn"("public"."geometry", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_patchn"("public"."geometry", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_patchn"("public"."geometry", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_perimeter"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_perimeter"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_perimeter"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_perimeter"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_perimeter"("geog" "public"."geography", "use_spheroid" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_perimeter"("geog" "public"."geography", "use_spheroid" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_perimeter"("geog" "public"."geography", "use_spheroid" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_perimeter"("geog" "public"."geography", "use_spheroid" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_perimeter2d"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_perimeter2d"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_perimeter2d"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_perimeter2d"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_point"(double precision, double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_point"(double precision, double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_point"(double precision, double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_point"(double precision, double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_point"(double precision, double precision, "srid" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_point"(double precision, double precision, "srid" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_point"(double precision, double precision, "srid" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_point"(double precision, double precision, "srid" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_pointfromgeohash"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_pointfromgeohash"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_pointfromgeohash"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_pointfromgeohash"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_pointfromtext"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_pointfromtext"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_pointfromtext"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_pointfromtext"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_pointfromtext"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_pointfromtext"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_pointfromtext"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_pointfromtext"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_pointfromwkb"("bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_pointfromwkb"("bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."st_pointfromwkb"("bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_pointfromwkb"("bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_pointfromwkb"("bytea", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_pointfromwkb"("bytea", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_pointfromwkb"("bytea", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_pointfromwkb"("bytea", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_pointinsidecircle"("public"."geometry", double precision, double precision, double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_pointinsidecircle"("public"."geometry", double precision, double precision, double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_pointinsidecircle"("public"."geometry", double precision, double precision, double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_pointinsidecircle"("public"."geometry", double precision, double precision, double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_pointm"("xcoordinate" double precision, "ycoordinate" double precision, "mcoordinate" double precision, "srid" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_pointm"("xcoordinate" double precision, "ycoordinate" double precision, "mcoordinate" double precision, "srid" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_pointm"("xcoordinate" double precision, "ycoordinate" double precision, "mcoordinate" double precision, "srid" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_pointm"("xcoordinate" double precision, "ycoordinate" double precision, "mcoordinate" double precision, "srid" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_pointn"("public"."geometry", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_pointn"("public"."geometry", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_pointn"("public"."geometry", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_pointn"("public"."geometry", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_pointonsurface"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_pointonsurface"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_pointonsurface"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_pointonsurface"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_points"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_points"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_points"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_points"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_pointz"("xcoordinate" double precision, "ycoordinate" double precision, "zcoordinate" double precision, "srid" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_pointz"("xcoordinate" double precision, "ycoordinate" double precision, "zcoordinate" double precision, "srid" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_pointz"("xcoordinate" double precision, "ycoordinate" double precision, "zcoordinate" double precision, "srid" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_pointz"("xcoordinate" double precision, "ycoordinate" double precision, "zcoordinate" double precision, "srid" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_pointzm"("xcoordinate" double precision, "ycoordinate" double precision, "zcoordinate" double precision, "mcoordinate" double precision, "srid" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_pointzm"("xcoordinate" double precision, "ycoordinate" double precision, "zcoordinate" double precision, "mcoordinate" double precision, "srid" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_pointzm"("xcoordinate" double precision, "ycoordinate" double precision, "zcoordinate" double precision, "mcoordinate" double precision, "srid" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_pointzm"("xcoordinate" double precision, "ycoordinate" double precision, "zcoordinate" double precision, "mcoordinate" double precision, "srid" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_polyfromtext"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_polyfromtext"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_polyfromtext"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_polyfromtext"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_polyfromtext"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_polyfromtext"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_polyfromtext"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_polyfromtext"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_polyfromwkb"("bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_polyfromwkb"("bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."st_polyfromwkb"("bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_polyfromwkb"("bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_polyfromwkb"("bytea", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_polyfromwkb"("bytea", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_polyfromwkb"("bytea", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_polyfromwkb"("bytea", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_polygon"("public"."geometry", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_polygon"("public"."geometry", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_polygon"("public"."geometry", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_polygon"("public"."geometry", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_polygonfromtext"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_polygonfromtext"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_polygonfromtext"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_polygonfromtext"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_polygonfromtext"("text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_polygonfromtext"("text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_polygonfromtext"("text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_polygonfromtext"("text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_polygonfromwkb"("bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_polygonfromwkb"("bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."st_polygonfromwkb"("bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_polygonfromwkb"("bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_polygonfromwkb"("bytea", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_polygonfromwkb"("bytea", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_polygonfromwkb"("bytea", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_polygonfromwkb"("bytea", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_polygonize"("public"."geometry"[]) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_polygonize"("public"."geometry"[]) TO "anon";
GRANT ALL ON FUNCTION "public"."st_polygonize"("public"."geometry"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_polygonize"("public"."geometry"[]) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_project"("geog" "public"."geography", "distance" double precision, "azimuth" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_project"("geog" "public"."geography", "distance" double precision, "azimuth" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_project"("geog" "public"."geography", "distance" double precision, "azimuth" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_project"("geog" "public"."geography", "distance" double precision, "azimuth" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_quantizecoordinates"("g" "public"."geometry", "prec_x" integer, "prec_y" integer, "prec_z" integer, "prec_m" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_quantizecoordinates"("g" "public"."geometry", "prec_x" integer, "prec_y" integer, "prec_z" integer, "prec_m" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_quantizecoordinates"("g" "public"."geometry", "prec_x" integer, "prec_y" integer, "prec_z" integer, "prec_m" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_quantizecoordinates"("g" "public"."geometry", "prec_x" integer, "prec_y" integer, "prec_z" integer, "prec_m" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_reduceprecision"("geom" "public"."geometry", "gridsize" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_reduceprecision"("geom" "public"."geometry", "gridsize" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_reduceprecision"("geom" "public"."geometry", "gridsize" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_reduceprecision"("geom" "public"."geometry", "gridsize" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_relate"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_relate"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_relate"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_relate"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_relate"("geom1" "public"."geometry", "geom2" "public"."geometry", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_relate"("geom1" "public"."geometry", "geom2" "public"."geometry", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_relate"("geom1" "public"."geometry", "geom2" "public"."geometry", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_relate"("geom1" "public"."geometry", "geom2" "public"."geometry", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_relate"("geom1" "public"."geometry", "geom2" "public"."geometry", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_relate"("geom1" "public"."geometry", "geom2" "public"."geometry", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_relate"("geom1" "public"."geometry", "geom2" "public"."geometry", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_relate"("geom1" "public"."geometry", "geom2" "public"."geometry", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_relatematch"("text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_relatematch"("text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_relatematch"("text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_relatematch"("text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_removepoint"("public"."geometry", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_removepoint"("public"."geometry", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_removepoint"("public"."geometry", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_removepoint"("public"."geometry", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_removerepeatedpoints"("geom" "public"."geometry", "tolerance" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_removerepeatedpoints"("geom" "public"."geometry", "tolerance" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_removerepeatedpoints"("geom" "public"."geometry", "tolerance" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_removerepeatedpoints"("geom" "public"."geometry", "tolerance" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_reverse"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_reverse"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_reverse"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_reverse"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_rotate"("public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_rotate"("public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_rotate"("public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_rotate"("public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_rotate"("public"."geometry", double precision, "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_rotate"("public"."geometry", double precision, "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_rotate"("public"."geometry", double precision, "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_rotate"("public"."geometry", double precision, "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_rotate"("public"."geometry", double precision, double precision, double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_rotate"("public"."geometry", double precision, double precision, double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_rotate"("public"."geometry", double precision, double precision, double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_rotate"("public"."geometry", double precision, double precision, double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_rotatex"("public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_rotatex"("public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_rotatex"("public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_rotatex"("public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_rotatey"("public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_rotatey"("public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_rotatey"("public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_rotatey"("public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_rotatez"("public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_rotatez"("public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_rotatez"("public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_rotatez"("public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_scale"("public"."geometry", "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_scale"("public"."geometry", "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_scale"("public"."geometry", "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_scale"("public"."geometry", "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_scale"("public"."geometry", double precision, double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_scale"("public"."geometry", double precision, double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_scale"("public"."geometry", double precision, double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_scale"("public"."geometry", double precision, double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_scale"("public"."geometry", "public"."geometry", "origin" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_scale"("public"."geometry", "public"."geometry", "origin" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_scale"("public"."geometry", "public"."geometry", "origin" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_scale"("public"."geometry", "public"."geometry", "origin" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_scale"("public"."geometry", double precision, double precision, double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_scale"("public"."geometry", double precision, double precision, double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_scale"("public"."geometry", double precision, double precision, double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_scale"("public"."geometry", double precision, double precision, double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_scroll"("public"."geometry", "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_scroll"("public"."geometry", "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_scroll"("public"."geometry", "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_scroll"("public"."geometry", "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_segmentize"("geog" "public"."geography", "max_segment_length" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_segmentize"("geog" "public"."geography", "max_segment_length" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_segmentize"("geog" "public"."geography", "max_segment_length" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_segmentize"("geog" "public"."geography", "max_segment_length" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_segmentize"("public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_segmentize"("public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_segmentize"("public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_segmentize"("public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_seteffectivearea"("public"."geometry", double precision, integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_seteffectivearea"("public"."geometry", double precision, integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_seteffectivearea"("public"."geometry", double precision, integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_seteffectivearea"("public"."geometry", double precision, integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_setpoint"("public"."geometry", integer, "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_setpoint"("public"."geometry", integer, "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_setpoint"("public"."geometry", integer, "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_setpoint"("public"."geometry", integer, "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_setsrid"("geog" "public"."geography", "srid" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_setsrid"("geog" "public"."geography", "srid" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_setsrid"("geog" "public"."geography", "srid" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_setsrid"("geog" "public"."geography", "srid" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_setsrid"("geom" "public"."geometry", "srid" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_setsrid"("geom" "public"."geometry", "srid" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_setsrid"("geom" "public"."geometry", "srid" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_setsrid"("geom" "public"."geometry", "srid" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_sharedpaths"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_sharedpaths"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_sharedpaths"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_sharedpaths"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_shiftlongitude"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_shiftlongitude"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_shiftlongitude"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_shiftlongitude"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_shortestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_shortestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_shortestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_shortestline"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_simplify"("public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_simplify"("public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_simplify"("public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_simplify"("public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_simplify"("public"."geometry", double precision, boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_simplify"("public"."geometry", double precision, boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_simplify"("public"."geometry", double precision, boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_simplify"("public"."geometry", double precision, boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_simplifypolygonhull"("geom" "public"."geometry", "vertex_fraction" double precision, "is_outer" boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_simplifypolygonhull"("geom" "public"."geometry", "vertex_fraction" double precision, "is_outer" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_simplifypolygonhull"("geom" "public"."geometry", "vertex_fraction" double precision, "is_outer" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_simplifypolygonhull"("geom" "public"."geometry", "vertex_fraction" double precision, "is_outer" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_simplifypreservetopology"("public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_simplifypreservetopology"("public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_simplifypreservetopology"("public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_simplifypreservetopology"("public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_simplifyvw"("public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_simplifyvw"("public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_simplifyvw"("public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_simplifyvw"("public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_snap"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_snap"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_snap"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_snap"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_snaptogrid"("public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_snaptogrid"("public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_snaptogrid"("public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_snaptogrid"("public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_snaptogrid"("public"."geometry", double precision, double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_snaptogrid"("public"."geometry", double precision, double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_snaptogrid"("public"."geometry", double precision, double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_snaptogrid"("public"."geometry", double precision, double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_snaptogrid"("public"."geometry", double precision, double precision, double precision, double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_snaptogrid"("public"."geometry", double precision, double precision, double precision, double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_snaptogrid"("public"."geometry", double precision, double precision, double precision, double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_snaptogrid"("public"."geometry", double precision, double precision, double precision, double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_snaptogrid"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision, double precision, double precision, double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_snaptogrid"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision, double precision, double precision, double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_snaptogrid"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision, double precision, double precision, double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_snaptogrid"("geom1" "public"."geometry", "geom2" "public"."geometry", double precision, double precision, double precision, double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_split"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_split"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_split"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_split"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_square"("size" double precision, "cell_i" integer, "cell_j" integer, "origin" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_square"("size" double precision, "cell_i" integer, "cell_j" integer, "origin" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_square"("size" double precision, "cell_i" integer, "cell_j" integer, "origin" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_square"("size" double precision, "cell_i" integer, "cell_j" integer, "origin" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_squaregrid"("size" double precision, "bounds" "public"."geometry", OUT "geom" "public"."geometry", OUT "i" integer, OUT "j" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_squaregrid"("size" double precision, "bounds" "public"."geometry", OUT "geom" "public"."geometry", OUT "i" integer, OUT "j" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_squaregrid"("size" double precision, "bounds" "public"."geometry", OUT "geom" "public"."geometry", OUT "i" integer, OUT "j" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_squaregrid"("size" double precision, "bounds" "public"."geometry", OUT "geom" "public"."geometry", OUT "i" integer, OUT "j" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_srid"("geog" "public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_srid"("geog" "public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."st_srid"("geog" "public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_srid"("geog" "public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_srid"("geom" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_srid"("geom" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_srid"("geom" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_srid"("geom" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_startpoint"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_startpoint"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_startpoint"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_startpoint"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_subdivide"("geom" "public"."geometry", "maxvertices" integer, "gridsize" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_subdivide"("geom" "public"."geometry", "maxvertices" integer, "gridsize" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_subdivide"("geom" "public"."geometry", "maxvertices" integer, "gridsize" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_subdivide"("geom" "public"."geometry", "maxvertices" integer, "gridsize" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_summary"("public"."geography") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_summary"("public"."geography") TO "anon";
GRANT ALL ON FUNCTION "public"."st_summary"("public"."geography") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_summary"("public"."geography") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_summary"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_summary"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_summary"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_summary"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_swapordinates"("geom" "public"."geometry", "ords" "cstring") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_swapordinates"("geom" "public"."geometry", "ords" "cstring") TO "anon";
GRANT ALL ON FUNCTION "public"."st_swapordinates"("geom" "public"."geometry", "ords" "cstring") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_swapordinates"("geom" "public"."geometry", "ords" "cstring") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_symdifference"("geom1" "public"."geometry", "geom2" "public"."geometry", "gridsize" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_symdifference"("geom1" "public"."geometry", "geom2" "public"."geometry", "gridsize" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_symdifference"("geom1" "public"."geometry", "geom2" "public"."geometry", "gridsize" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_symdifference"("geom1" "public"."geometry", "geom2" "public"."geometry", "gridsize" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_symmetricdifference"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_symmetricdifference"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_symmetricdifference"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_symmetricdifference"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_tileenvelope"("zoom" integer, "x" integer, "y" integer, "bounds" "public"."geometry", "margin" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_tileenvelope"("zoom" integer, "x" integer, "y" integer, "bounds" "public"."geometry", "margin" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_tileenvelope"("zoom" integer, "x" integer, "y" integer, "bounds" "public"."geometry", "margin" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_tileenvelope"("zoom" integer, "x" integer, "y" integer, "bounds" "public"."geometry", "margin" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_touches"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_touches"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_touches"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_touches"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_transform"("public"."geometry", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_transform"("public"."geometry", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_transform"("public"."geometry", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_transform"("public"."geometry", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_transform"("geom" "public"."geometry", "to_proj" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_transform"("geom" "public"."geometry", "to_proj" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_transform"("geom" "public"."geometry", "to_proj" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_transform"("geom" "public"."geometry", "to_proj" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_transform"("geom" "public"."geometry", "from_proj" "text", "to_srid" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_transform"("geom" "public"."geometry", "from_proj" "text", "to_srid" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_transform"("geom" "public"."geometry", "from_proj" "text", "to_srid" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_transform"("geom" "public"."geometry", "from_proj" "text", "to_srid" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_transform"("geom" "public"."geometry", "from_proj" "text", "to_proj" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_transform"("geom" "public"."geometry", "from_proj" "text", "to_proj" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_transform"("geom" "public"."geometry", "from_proj" "text", "to_proj" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_transform"("geom" "public"."geometry", "from_proj" "text", "to_proj" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_translate"("public"."geometry", double precision, double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_translate"("public"."geometry", double precision, double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_translate"("public"."geometry", double precision, double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_translate"("public"."geometry", double precision, double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_translate"("public"."geometry", double precision, double precision, double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_translate"("public"."geometry", double precision, double precision, double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_translate"("public"."geometry", double precision, double precision, double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_translate"("public"."geometry", double precision, double precision, double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_transscale"("public"."geometry", double precision, double precision, double precision, double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_transscale"("public"."geometry", double precision, double precision, double precision, double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_transscale"("public"."geometry", double precision, double precision, double precision, double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_transscale"("public"."geometry", double precision, double precision, double precision, double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_triangulatepolygon"("g1" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_triangulatepolygon"("g1" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_triangulatepolygon"("g1" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_triangulatepolygon"("g1" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_unaryunion"("public"."geometry", "gridsize" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_unaryunion"("public"."geometry", "gridsize" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_unaryunion"("public"."geometry", "gridsize" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_unaryunion"("public"."geometry", "gridsize" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_union"("public"."geometry"[]) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_union"("public"."geometry"[]) TO "anon";
GRANT ALL ON FUNCTION "public"."st_union"("public"."geometry"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_union"("public"."geometry"[]) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_union"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_union"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_union"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_union"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_union"("geom1" "public"."geometry", "geom2" "public"."geometry", "gridsize" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_union"("geom1" "public"."geometry", "geom2" "public"."geometry", "gridsize" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_union"("geom1" "public"."geometry", "geom2" "public"."geometry", "gridsize" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_union"("geom1" "public"."geometry", "geom2" "public"."geometry", "gridsize" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_voronoilines"("g1" "public"."geometry", "tolerance" double precision, "extend_to" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_voronoilines"("g1" "public"."geometry", "tolerance" double precision, "extend_to" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_voronoilines"("g1" "public"."geometry", "tolerance" double precision, "extend_to" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_voronoilines"("g1" "public"."geometry", "tolerance" double precision, "extend_to" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_voronoipolygons"("g1" "public"."geometry", "tolerance" double precision, "extend_to" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_voronoipolygons"("g1" "public"."geometry", "tolerance" double precision, "extend_to" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_voronoipolygons"("g1" "public"."geometry", "tolerance" double precision, "extend_to" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_voronoipolygons"("g1" "public"."geometry", "tolerance" double precision, "extend_to" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_within"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_within"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_within"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_within"("geom1" "public"."geometry", "geom2" "public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_wkbtosql"("wkb" "bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_wkbtosql"("wkb" "bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."st_wkbtosql"("wkb" "bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_wkbtosql"("wkb" "bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_wkttosql"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_wkttosql"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_wkttosql"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_wkttosql"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_wrapx"("geom" "public"."geometry", "wrap" double precision, "move" double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_wrapx"("geom" "public"."geometry", "wrap" double precision, "move" double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_wrapx"("geom" "public"."geometry", "wrap" double precision, "move" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_wrapx"("geom" "public"."geometry", "wrap" double precision, "move" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_x"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_x"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_x"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_x"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_xmax"("public"."box3d") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_xmax"("public"."box3d") TO "anon";
GRANT ALL ON FUNCTION "public"."st_xmax"("public"."box3d") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_xmax"("public"."box3d") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_xmin"("public"."box3d") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_xmin"("public"."box3d") TO "anon";
GRANT ALL ON FUNCTION "public"."st_xmin"("public"."box3d") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_xmin"("public"."box3d") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_y"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_y"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_y"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_y"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_ymax"("public"."box3d") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_ymax"("public"."box3d") TO "anon";
GRANT ALL ON FUNCTION "public"."st_ymax"("public"."box3d") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_ymax"("public"."box3d") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_ymin"("public"."box3d") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_ymin"("public"."box3d") TO "anon";
GRANT ALL ON FUNCTION "public"."st_ymin"("public"."box3d") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_ymin"("public"."box3d") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_z"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_z"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_z"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_z"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_zmax"("public"."box3d") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_zmax"("public"."box3d") TO "anon";
GRANT ALL ON FUNCTION "public"."st_zmax"("public"."box3d") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_zmax"("public"."box3d") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_zmflag"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_zmflag"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_zmflag"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_zmflag"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_zmin"("public"."box3d") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_zmin"("public"."box3d") TO "anon";
GRANT ALL ON FUNCTION "public"."st_zmin"("public"."box3d") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_zmin"("public"."box3d") TO "service_role";



GRANT ALL ON FUNCTION "public"."strpos"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."strpos"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."strpos"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."strpos"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."texticlike"("public"."citext", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."texticlike"("public"."citext", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."texticlike"("public"."citext", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."texticlike"("public"."citext", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."texticlike"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."texticlike"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."texticlike"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."texticlike"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."texticnlike"("public"."citext", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."texticnlike"("public"."citext", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."texticnlike"("public"."citext", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."texticnlike"("public"."citext", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."texticnlike"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."texticnlike"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."texticnlike"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."texticnlike"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."texticregexeq"("public"."citext", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."texticregexeq"("public"."citext", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."texticregexeq"("public"."citext", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."texticregexeq"("public"."citext", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."texticregexeq"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."texticregexeq"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."texticregexeq"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."texticregexeq"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."texticregexne"("public"."citext", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."texticregexne"("public"."citext", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."texticregexne"("public"."citext", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."texticregexne"("public"."citext", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."texticregexne"("public"."citext", "public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."texticregexne"("public"."citext", "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."texticregexne"("public"."citext", "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."texticregexne"("public"."citext", "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."translate"("public"."citext", "public"."citext", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."translate"("public"."citext", "public"."citext", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."translate"("public"."citext", "public"."citext", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."translate"("public"."citext", "public"."citext", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."unlockrows"("text") TO "postgres";
GRANT ALL ON FUNCTION "public"."unlockrows"("text") TO "anon";
GRANT ALL ON FUNCTION "public"."unlockrows"("text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."unlockrows"("text") TO "service_role";



GRANT ALL ON FUNCTION "public"."updategeometrysrid"(character varying, character varying, integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."updategeometrysrid"(character varying, character varying, integer) TO "anon";
GRANT ALL ON FUNCTION "public"."updategeometrysrid"(character varying, character varying, integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."updategeometrysrid"(character varying, character varying, integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."updategeometrysrid"(character varying, character varying, character varying, integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."updategeometrysrid"(character varying, character varying, character varying, integer) TO "anon";
GRANT ALL ON FUNCTION "public"."updategeometrysrid"(character varying, character varying, character varying, integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."updategeometrysrid"(character varying, character varying, character varying, integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."updategeometrysrid"("catalogn_name" character varying, "schema_name" character varying, "table_name" character varying, "column_name" character varying, "new_srid_in" integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."updategeometrysrid"("catalogn_name" character varying, "schema_name" character varying, "table_name" character varying, "column_name" character varying, "new_srid_in" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."updategeometrysrid"("catalogn_name" character varying, "schema_name" character varying, "table_name" character varying, "column_name" character varying, "new_srid_in" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."updategeometrysrid"("catalogn_name" character varying, "schema_name" character varying, "table_name" character varying, "column_name" character varying, "new_srid_in" integer) TO "service_role";



REVOKE ALL ON FUNCTION "public"."upsert_my_location"("lat" double precision, "lon" double precision) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."upsert_my_location"("lat" double precision, "lon" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."upsert_my_location"("lat" double precision, "lon" double precision) TO "service_role";



REVOKE ALL ON FUNCTION "public"."upsert_player_location"("user_lat" double precision, "user_lng" double precision) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."upsert_player_location"("user_lat" double precision, "user_lng" double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."upsert_player_location"("user_lat" double precision, "user_lng" double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."username_available"("p_username" "public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."username_available"("p_username" "public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."username_available"("p_username" "public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."yellow_age_group"("p_dob" "date") TO "anon";
GRANT ALL ON FUNCTION "public"."yellow_age_group"("p_dob" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."yellow_age_group"("p_dob" "date") TO "service_role";












GRANT ALL ON FUNCTION "public"."max"("public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."max"("public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."max"("public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."max"("public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."min"("public"."citext") TO "postgres";
GRANT ALL ON FUNCTION "public"."min"("public"."citext") TO "anon";
GRANT ALL ON FUNCTION "public"."min"("public"."citext") TO "authenticated";
GRANT ALL ON FUNCTION "public"."min"("public"."citext") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_3dextent"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_3dextent"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_3dextent"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_3dextent"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asflatgeobuf"("anyelement") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asflatgeobuf"("anyelement") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asflatgeobuf"("anyelement") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asflatgeobuf"("anyelement") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asflatgeobuf"("anyelement", boolean) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asflatgeobuf"("anyelement", boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."st_asflatgeobuf"("anyelement", boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asflatgeobuf"("anyelement", boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asflatgeobuf"("anyelement", boolean, "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asflatgeobuf"("anyelement", boolean, "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asflatgeobuf"("anyelement", boolean, "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asflatgeobuf"("anyelement", boolean, "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asgeobuf"("anyelement") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asgeobuf"("anyelement") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asgeobuf"("anyelement") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asgeobuf"("anyelement") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asgeobuf"("anyelement", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asgeobuf"("anyelement", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asgeobuf"("anyelement", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asgeobuf"("anyelement", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement", "text", integer) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement", "text", integer) TO "anon";
GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement", "text", integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement", "text", integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement", "text", integer, "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement", "text", integer, "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement", "text", integer, "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement", "text", integer, "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement", "text", integer, "text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement", "text", integer, "text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement", "text", integer, "text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_asmvt"("anyelement", "text", integer, "text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_clusterintersecting"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_clusterintersecting"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_clusterintersecting"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_clusterintersecting"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_clusterwithin"("public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_clusterwithin"("public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_clusterwithin"("public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_clusterwithin"("public"."geometry", double precision) TO "service_role";



GRANT ALL ON FUNCTION "public"."st_collect"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_collect"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_collect"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_collect"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_extent"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_extent"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_extent"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_extent"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_makeline"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_makeline"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_makeline"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_makeline"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_memcollect"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_memcollect"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_memcollect"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_memcollect"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_memunion"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_memunion"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_memunion"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_memunion"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_polygonize"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_polygonize"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_polygonize"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_polygonize"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_union"("public"."geometry") TO "postgres";
GRANT ALL ON FUNCTION "public"."st_union"("public"."geometry") TO "anon";
GRANT ALL ON FUNCTION "public"."st_union"("public"."geometry") TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_union"("public"."geometry") TO "service_role";



GRANT ALL ON FUNCTION "public"."st_union"("public"."geometry", double precision) TO "postgres";
GRANT ALL ON FUNCTION "public"."st_union"("public"."geometry", double precision) TO "anon";
GRANT ALL ON FUNCTION "public"."st_union"("public"."geometry", double precision) TO "authenticated";
GRANT ALL ON FUNCTION "public"."st_union"("public"."geometry", double precision) TO "service_role";















GRANT ALL ON TABLE "public"."admin_actions" TO "service_role";



GRANT ALL ON TABLE "public"."admin_suspensions" TO "service_role";



GRANT ALL ON TABLE "public"."app_admins" TO "service_role";



GRANT ALL ON TABLE "public"."app_settings" TO "service_role";



GRANT ALL ON TABLE "public"."blocks" TO "anon";
GRANT ALL ON TABLE "public"."blocks" TO "authenticated";
GRANT ALL ON TABLE "public"."blocks" TO "service_role";



GRANT ALL ON TABLE "public"."challenges" TO "anon";
GRANT ALL ON TABLE "public"."challenges" TO "authenticated";
GRANT ALL ON TABLE "public"."challenges" TO "service_role";



GRANT ALL ON TABLE "public"."doubles_admin_alerts" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_challenges" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_challenges" TO "authenticated";
GRANT ALL ON TABLE "public"."doubles_challenges" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_flex_challenges" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_flex_challenges" TO "authenticated";
GRANT ALL ON TABLE "public"."doubles_flex_challenges" TO "service_role";



GRANT ALL ON TABLE "public"."doubles_flex_prefs" TO "anon";
GRANT ALL ON TABLE "public"."doubles_flex_prefs" TO "authenticated";
GRANT ALL ON TABLE "public"."doubles_flex_prefs" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_flex_responses" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_flex_responses" TO "authenticated";
GRANT ALL ON TABLE "public"."doubles_flex_responses" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_ladders" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_ladders" TO "authenticated";
GRANT ALL ON TABLE "public"."doubles_ladders" TO "service_role";



GRANT ALL ON TABLE "public"."doubles_match_ratings" TO "anon";
GRANT ALL ON TABLE "public"."doubles_match_ratings" TO "authenticated";
GRANT ALL ON TABLE "public"."doubles_match_ratings" TO "service_role";



GRANT ALL ON TABLE "public"."doubles_match_rating_summary" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_match_sets" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_match_sets" TO "authenticated";
GRANT ALL ON TABLE "public"."doubles_match_sets" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_matches" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_matches" TO "authenticated";
GRANT ALL ON TABLE "public"."doubles_matches" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_notifications" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_notifications" TO "authenticated";
GRANT ALL ON TABLE "public"."doubles_notifications" TO "service_role";



GRANT ALL ON TABLE "public"."doubles_sandbag_flags" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_seasons" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_seasons" TO "authenticated";
GRANT ALL ON TABLE "public"."doubles_seasons" TO "service_role";



GRANT ALL ON TABLE "public"."profiles" TO "anon";
GRANT ALL ON TABLE "public"."profiles" TO "authenticated";
GRANT ALL ON TABLE "public"."profiles" TO "service_role";



GRANT ALL ON TABLE "public"."doubles_sandbag_summary" TO "service_role";



GRANT ALL ON TABLE "public"."doubles_season_reminders" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_teams" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."doubles_teams" TO "authenticated";
GRANT ALL ON TABLE "public"."doubles_teams" TO "service_role";



GRANT ALL ON TABLE "public"."doubles_standings" TO "authenticated";
GRANT ALL ON TABLE "public"."doubles_standings" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN,UPDATE ON TABLE "public"."doubles_team_members" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN,UPDATE ON TABLE "public"."doubles_team_members" TO "authenticated";
GRANT ALL ON TABLE "public"."doubles_team_members" TO "service_role";



GRANT ALL ON TABLE "public"."family_groups" TO "anon";
GRANT ALL ON TABLE "public"."family_groups" TO "authenticated";
GRANT ALL ON TABLE "public"."family_groups" TO "service_role";



GRANT ALL ON TABLE "public"."family_members" TO "anon";
GRANT ALL ON TABLE "public"."family_members" TO "authenticated";
GRANT ALL ON TABLE "public"."family_members" TO "service_role";



GRANT ALL ON TABLE "public"."family_transfers" TO "service_role";



GRANT ALL ON TABLE "public"."feedback" TO "anon";
GRANT ALL ON TABLE "public"."feedback" TO "authenticated";
GRANT ALL ON TABLE "public"."feedback" TO "service_role";



GRANT ALL ON TABLE "public"."friend_invites" TO "service_role";



GRANT ALL ON TABLE "public"."friendships" TO "anon";
GRANT ALL ON TABLE "public"."friendships" TO "authenticated";
GRANT ALL ON TABLE "public"."friendships" TO "service_role";



GRANT ALL ON TABLE "public"."invite_claims" TO "service_role";



GRANT ALL ON TABLE "public"."matches" TO "anon";
GRANT ALL ON TABLE "public"."matches" TO "authenticated";
GRANT ALL ON TABLE "public"."matches" TO "service_role";



GRANT ALL ON TABLE "public"."messages" TO "anon";
GRANT ALL ON TABLE "public"."messages" TO "authenticated";
GRANT ALL ON TABLE "public"."messages" TO "service_role";



GRANT ALL ON TABLE "public"."ml_forecasts" TO "service_role";



GRANT ALL ON TABLE "public"."ml_models" TO "service_role";



GRANT ALL ON TABLE "public"."ml_rating_history" TO "service_role";



GRANT ALL ON SEQUENCE "public"."ml_rating_history_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."ml_rating_history_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."ml_rating_history_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."ml_shadow_ratings" TO "service_role";



GRANT ALL ON TABLE "public"."open_challenges" TO "anon";
GRANT ALL ON TABLE "public"."open_challenges" TO "authenticated";
GRANT ALL ON TABLE "public"."open_challenges" TO "service_role";



GRANT ALL ON TABLE "public"."player_locations" TO "anon";
GRANT ALL ON TABLE "public"."player_locations" TO "authenticated";
GRANT ALL ON TABLE "public"."player_locations" TO "service_role";



GRANT ALL ON TABLE "public"."promo_code_submissions" TO "anon";
GRANT ALL ON TABLE "public"."promo_code_submissions" TO "authenticated";
GRANT ALL ON TABLE "public"."promo_code_submissions" TO "service_role";



GRANT ALL ON TABLE "public"."push_tokens" TO "anon";
GRANT ALL ON TABLE "public"."push_tokens" TO "authenticated";
GRANT ALL ON TABLE "public"."push_tokens" TO "service_role";



GRANT ALL ON TABLE "public"."reports" TO "anon";
GRANT ALL ON TABLE "public"."reports" TO "authenticated";
GRANT ALL ON TABLE "public"."reports" TO "service_role";



GRANT ALL ON TABLE "public"."season_history" TO "anon";
GRANT ALL ON TABLE "public"."season_history" TO "authenticated";
GRANT ALL ON TABLE "public"."season_history" TO "service_role";



GRANT ALL ON TABLE "public"."singles_seasons" TO "anon";
GRANT ALL ON TABLE "public"."singles_seasons" TO "authenticated";
GRANT ALL ON TABLE "public"."singles_seasons" TO "service_role";



GRANT ALL ON TABLE "public"."storekit_events" TO "anon";
GRANT ALL ON TABLE "public"."storekit_events" TO "authenticated";
GRANT ALL ON TABLE "public"."storekit_events" TO "service_role";



GRANT ALL ON SEQUENCE "public"."storekit_events_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."storekit_events_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."storekit_events_id_seq" TO "service_role";









ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "service_role";



































