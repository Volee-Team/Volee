-- ============================================================================
-- Juniors who turn 18 move to the adult ladders when the season ends
-- ============================================================================
-- John 2026-09-25: a junior who turns 18 keeps playing the junior season they
-- are in. When that season ends their account becomes an adult account: they
-- pick an NTRP level (the only onboarding that changes; name, city, username,
-- friends and history all stay) and Boys/Girls becomes Mens/Womens. From then
-- on under-18 friends can no longer challenge them.
--
-- Before this, the wall keyed on DOB *today*, so a junior vanished from the
-- junior bracket on their birthday, mid-season, while still holding a junior
-- tier and no NTRP (the adult ladder couldn't use them either).
--
-- The rule, in one function (profile_is_minor):
--   * Junior identity (tier set, no NTRP) with a DOB: a minor until the first
--     season that STARTS on or after their 18th birthday.
--   * Everyone else with a DOB: a minor until their 18th birthday (unchanged).
--   * No DOB: the old tier proxy (unchanged; those juniors never convert).
--
-- Season dates match the app (HomeView.seasonStartDate): four-month seasons
-- from 2026-03-01, so they start Mar 1, Jul 1 and Nov 1.

begin;

create or replace function public.singles_season_start(d date default current_date)
returns date
language sql
immutable
set search_path = ''
as $$
  select ('2026-03-01'::date + make_interval(months =>
            (floor(((extract(year from age(d, '2026-03-01'::date)) * 12
                   + extract(month from age(d, '2026-03-01'::date))) / 4.0)) * 4)::int))::date;
$$;

create or replace function public.profile_is_minor(
    p_dob date, p_tier integer, p_ntrp numeric, p_managing boolean)
returns boolean
language sql
stable
set search_path = ''
as $$
  select case
    when p_dob is not null and p_tier is not null and p_ntrp is null
      then p_dob > (public.singles_season_start(current_date) - interval '18 years')::date
    when p_dob is not null
      then p_dob > (current_date - interval '18 years')::date
    else (p_tier is not null and p_ntrp is null and not coalesce(p_managing, false))
  end;
$$;

-- A junior account whose season has ended since they turned 18: they must
-- finish the adult onboarding before they can play again.
create or replace function public.profile_adult_transition_due(
    p_dob date, p_tier integer, p_ntrp numeric, p_managing boolean)
returns boolean
language sql
stable
set search_path = ''
as $$
  select p_dob is not null and p_tier is not null and p_ntrp is null
     and not coalesce(p_managing, false)
     and not public.profile_is_minor(p_dob, p_tier, p_ntrp, p_managing);
$$;

revoke all on function public.singles_season_start(date) from public, anon;
revoke all on function public.profile_is_minor(date, integer, numeric, boolean) from public, anon;
revoke all on function public.profile_adult_transition_due(date, integer, numeric, boolean) from public, anon;
grant execute on function public.singles_season_start(date) to authenticated;
grant execute on function public.profile_is_minor(date, integer, numeric, boolean) to authenticated;
grant execute on function public.profile_adult_transition_due(date, integer, numeric, boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- The wall: RLS visibility and the doubles bracket use the one rule
-- ---------------------------------------------------------------------------
create or replace function public.same_bracket_as_me(target uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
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

create or replace function public.doubles_bracket_of(target uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when p.id is null then null
    when public.profile_is_minor(p.date_of_birth, p.tier, p.ntrp, p.is_managing_parent) then 'junior'
    else 'adult'
  end
  from public.profiles p
  where p.id = target;
$$;

-- ---------------------------------------------------------------------------
-- Challenges: adult vs minor by the same rule, so an under-18 friend can't
-- challenge someone who has moved up. A player mid-transition can't send or
-- receive challenges until they finish picking their level.
-- ---------------------------------------------------------------------------
create or replace function public.enforce_challenge_friend_gate()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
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
$function$;

-- Nearby: juniors see minors; adults see adults who have an NTRP. Someone
-- mid-transition shows up to nobody until they finish.
create or replace function public.nearby_players(user_lat double precision, user_lng double precision, radius_miles double precision default 25)
returns table(id uuid, display_name text, sport text, rating integer, avatar_url text, distance_miles double precision, tier integer, gender text, ntrp numeric)
language sql
stable security definer
set search_path to 'public'
as $function$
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
      pl.location::geography,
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
      pl.location::geography,
      ST_SetSRID(ST_MakePoint(user_lng, user_lat), 4326)::geography
    ) / 1609.344) <= radius_miles
  order by p.id, distance_miles asc;
$function$;

-- ---------------------------------------------------------------------------
-- The app asks on launch; the player finishes with their level
-- ---------------------------------------------------------------------------
create or replace function public.adult_transition_status()
returns jsonb
language sql
stable security definer
set search_path to 'public', 'pg_temp'
as $$
  select jsonb_build_object(
           'due', profile_adult_transition_due(date_of_birth, tier, ntrp, is_managing_parent),
           'gender', gender)
    from profiles where id = auth.uid();
$$;

create or replace function public.complete_adult_transition(p_ntrp numeric, p_official boolean default false)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $$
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

revoke all on function public.adult_transition_status() from public, anon;
revoke all on function public.complete_adult_transition(numeric, boolean) from public, anon;
grant execute on function public.adult_transition_status() to authenticated;
grant execute on function public.complete_adult_transition(numeric, boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- Family transfer: hand over the account now, move up at season end
-- ---------------------------------------------------------------------------
create or replace function public.family_transfer_pending()
returns jsonb
language sql
stable security definer
set search_path to 'public', 'pg_temp'
as $function$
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
$function$;

create or replace function public.family_transfer_accept(p_ntrp numeric default null::numeric)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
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
$function$;

commit;
