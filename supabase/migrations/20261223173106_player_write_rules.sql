-- Server-side rules for what a player's own session may write.
--
-- The app only ever sends a small set of changes to these tables. This makes
-- the server accept that set and nothing else, so the rules in CLAUDE.md
-- (age groups never mix, both players confirm a score, ratings are
-- server-owned) don't depend on the app behaving. Functions that run as
-- their owner (the RPCs, cron, edge functions) are unaffected: the guards
-- look at current_user, as profiles_protect_client_fields already did.
--
-- Safe to run more than once. No row is changed.
-- Probe: tests/sql/player_write_rules.sql.

begin;
set local lock_timeout = '10s';

-- ---------------------------------------------------------------------------
-- 1. Age group. profile_is_minor() answered "adult" for a profile with no
--    birth date, tier or NTRP. Unknown is now NULL, and every caller below
--    treats NULL as "don't show, don't allow".
-- ---------------------------------------------------------------------------
create or replace function public.profile_is_minor(p_dob date, p_tier integer, p_ntrp numeric, p_managing boolean)
returns boolean language sql stable set search_path to '' as $$
  select case
    when p_dob is not null and p_tier is not null and p_ntrp is null
      then p_dob > (public.singles_season_start(current_date) - interval '18 years')::date
    when p_dob is not null
      then p_dob > (current_date - interval '18 years')::date
    when p_tier is null and p_ntrp is null and not coalesce(p_managing, false)
      then null
    else (p_tier is not null and p_ntrp is null and not coalesce(p_managing, false))
  end;
$$;

create or replace function public.doubles_bracket_of(target uuid)
returns text language sql stable security definer set search_path to '' as $$
  select case
    when p.id is null then null
    when auth.uid() is not null
         and p.id <> auth.uid()
         and not coalesce(public.same_bracket_as_me(p.id), false) then null
    else case public.profile_is_minor(p.date_of_birth, p.tier, p.ntrp, p.is_managing_parent)
           when true then 'junior' when false then 'adult' end
  end
  from public.profiles p
  where p.id = target;
$$;

create or replace function public.doubles_bracket_of_unhidden(target uuid)
returns text language sql stable security definer set search_path to '' as $$
  select case
    when p.id is null then null
    when p.date_of_birth is null and p.tier is null and p.ntrp is null
         and not coalesce(p.is_managing_parent, false) then null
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

-- nearby_players: a caller whose own age group is unknown sees nobody.
create or replace function public.nearby_players(user_lat double precision, user_lng double precision, radius_miles double precision default 25)
returns table(id uuid, display_name text, sport text, rating integer, avatar_url text, distance_miles double precision, tier integer, gender text, ntrp numeric)
language sql stable security definer set search_path to 'public' as $$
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
    and me.is_adult is not null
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

-- The app uses nearby_players; nothing calls nearest_player.
revoke execute on function public.nearest_player(double precision, double precision) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. Friendships. A request starts pending; only the person asked can answer
--    it, once. invite_claim() still makes two people friends directly.
-- ---------------------------------------------------------------------------
revoke insert, update on public.friendships from anon, authenticated;
grant insert (user_id, friend_id) on public.friendships to authenticated;
grant update (status) on public.friendships to authenticated;

drop policy if exists "Users can respond to friend requests" on public.friendships;
create policy "Users can respond to friend requests" on public.friendships
  for update to authenticated
  using (friend_id = auth.uid() and status = 'pending')
  with check (friend_id = auth.uid() and status in ('accepted', 'declined'));

create or replace function public.enforce_friendship_bracket_gate()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare
    a record;
    b record;
begin
    if new.user_id = new.friend_id or new.status = 'declined' then
        return new;
    end if;

    -- One request per pair, even if both people tap at the same moment.
    perform pg_advisory_xact_lock(hashtextextended(
        least(new.user_id, new.friend_id)::text || greatest(new.user_id, new.friend_id)::text, 0));

    select * into a from profiles where id = new.user_id;
    select * into b from profiles where id = new.friend_id;

    if profile_is_minor(a.date_of_birth, a.tier, a.ntrp, a.is_managing_parent)
       is distinct from
       profile_is_minor(b.date_of_birth, b.tier, b.ntrp, b.is_managing_parent)
       or profile_is_minor(a.date_of_birth, a.tier, a.ntrp, a.is_managing_parent) is null then
        raise exception using
            errcode = 'check_violation',
            message = 'Adult and youth ladders are completely separate.',
            hint    = 'You can''t send a friend request to a player in a different age group.';
    end if;

    if exists (select 1 from blocks
                where (blocker_id = new.user_id and blocked_id = new.friend_id)
                   or (blocker_id = new.friend_id and blocked_id = new.user_id)) then
        raise exception 'You can''t be friends with this player.' using errcode = 'check_violation';
    end if;

    if tg_op = 'INSERT' and exists (
        select 1 from friendships
         where user_id = new.friend_id and friend_id = new.user_id
           and status in ('pending', 'accepted')) then
        raise exception 'You already have a friend request with this player.' using errcode = 'unique_violation';
    end if;

    return new;
end;
$$;

drop trigger if exists enforce_friendship_bracket_gate_trg on public.friendships;
create trigger enforce_friendship_bracket_gate_trg
  before insert or update of status on public.friendships
  for each row execute function public.enforce_friendship_bracket_gate();

-- ---------------------------------------------------------------------------
-- 3. Challenges.
-- ---------------------------------------------------------------------------

-- Both gates (sending, and accepting) now share one body: the update one
-- still used "has an NTRP" to mean adult.
create or replace function public.enforce_challenge_friend_gate()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare
    s record;
    t record;
    s_minor boolean;
    t_minor boolean;
begin
    if new.to_user is null or new.from_user = new.to_user then
        return new;
    end if;
    -- On update: when someone takes an open post, and again when a challenge
    -- is accepted, because a block or an unfriending may have come in between.
    if tg_op = 'UPDATE' and old.to_user is not null
       and not (new.status = 'accepted' and old.status in ('pending', 'counter_offered')) then
        return new;
    end if;

    select * into s from profiles where id = new.from_user;
    select * into t from profiles where id = new.to_user;

    if profile_adult_transition_due(s.date_of_birth, s.tier, s.ntrp, s.is_managing_parent)
       or profile_adult_transition_due(t.date_of_birth, t.tier, t.ntrp, t.is_managing_parent) then
        raise exception using
            errcode = 'check_violation',
            message = 'This player is moving up to the adult ladder and can''t play until they finish.',
            hint    = 'They''ll be back once they pick their NTRP level.';
    end if;

    -- An unknown age group counts as a junior.
    s_minor := coalesce(profile_is_minor(s.date_of_birth, s.tier, s.ntrp, s.is_managing_parent), true);
    t_minor := coalesce(profile_is_minor(t.date_of_birth, t.tier, t.ntrp, t.is_managing_parent), true);

    if s_minor <> t_minor then
        raise exception using
            errcode = 'check_violation',
            message = 'Adult and youth ladders are completely separate.',
            hint    = 'Use the casual-match log if you played someone outside your age group off the platform.';
    end if;

    if exists (select 1 from blocks
                where (blocker_id = new.from_user and blocked_id = new.to_user)
                   or (blocker_id = new.to_user and blocked_id = new.from_user)) then
        raise exception 'You can''t play this player.' using errcode = 'check_violation';
    end if;

    if s_minor and not exists (
        select 1 from friendships f
         where f.status = 'accepted'
           and ((f.user_id = new.from_user and f.friend_id = new.to_user)
                or (f.user_id = new.to_user and f.friend_id = new.from_user))) then
        if tg_op = 'UPDATE' then
            raise exception using
                errcode = 'check_violation',
                message = 'Junior players must be accepted friends to accept each other''s open challenges.',
                hint    = 'Send a friend request first; once accepted you can accept this match.';
        end if;
        raise exception using
            errcode = 'check_violation',
            message = 'Junior players must be accepted friends to challenge each other.',
            hint    = 'Send a friend request first; once accepted you can challenge.';
    end if;

    return new;
end;
$$;

drop trigger if exists enforce_challenge_friend_gate_update_trg on public.challenges;
create trigger enforce_challenge_friend_gate_update_trg
  before update of to_user, status on public.challenges
  for each row execute function public.enforce_challenge_friend_gate();

-- What the app may create: a pending challenge, with nothing decided yet.
create or replace function public.challenges_guard_client_insert()
returns trigger language plpgsql set search_path to '' as $$
begin
    if current_user not in ('authenticated', 'anon') then
        return new;
    end if;
    if new.to_user is null and new.challenge_type is distinct from 'open' then
        raise exception 'Pick a player to challenge.' using errcode = 'check_violation';
    end if;
    if new.to_user = new.from_user then
        raise exception 'You can''t challenge yourself.' using errcode = 'check_violation';
    end if;

    if coalesce(new.scheduled_for_end, new.scheduled_for) < now() - interval '15 minutes' then
        raise exception 'Pick a time in the future.' using errcode = 'check_violation';
    end if;

    new.challenge_type := case when new.to_user is null then 'open' else 'direct' end;
    new.status := 'pending';
    new.created_at := now();
    new.updated_at := now();
    new.proposed_score := null;
    new.proposed_winner := null;
    new.proposed_by := null;
    new.score_proposed_at := null;
    new.score_disputed_at := null;
    new.counter_offer_date := null;
    new.counter_offer_message := null;
    new.counter_offer_location := null;
    new.counter_offer_location_lat := null;
    new.counter_offer_location_lng := null;
    new.counter_offer_by := null;
    new.cancelled_by := null;
    new.no_show_counted := false;
    return new;
end;
$$;
revoke all on function public.challenges_guard_client_insert() from public, anon, authenticated;

drop trigger if exists challenges_guard_client_insert_trg on public.challenges;
create trigger challenges_guard_client_insert_trg
  before insert on public.challenges
  for each row execute function public.challenges_guard_client_insert();

-- What the app may change. Start from the stored row and copy over only what
-- the step allows, so a column nobody listed can't be written.
create or replace function public.challenges_guard_client_update()
returns trigger language plpgsql set search_path to '' as $$
declare
    r public.challenges := old;
    v_uid uuid := auth.uid();
    v_step text := old.status || '>' || new.status;
    -- Five minutes of slack for a phone clock that runs fast.
    v_blocked boolean;
    v_started boolean := old.scheduled_for is null or old.scheduled_for <= now() + interval '5 minutes';
begin
    if current_user not in ('authenticated', 'anon') then
        return new;
    end if;
    v_blocked := exists (select 1 from public.blocks b
                          where (b.blocker_id = old.from_user and b.blocked_id = old.to_user)
                             or (b.blocker_id = old.to_user and b.blocked_id = old.from_user));

    if v_step = 'pending>pending' then
        -- The sender adjusts a challenge nobody has answered yet.
        if v_blocked then
            raise exception 'You can''t play this player.' using errcode = 'check_violation';
        end if;
        if v_uid = old.from_user then
            if new.scheduled_for is distinct from old.scheduled_for
               and coalesce(new.scheduled_for < now() - interval '15 minutes', true) then
                raise exception 'Pick a time in the future.' using errcode = 'check_violation';
            end if;
            r.scheduled_for := new.scheduled_for;
            r.location_name := new.location_name;
            r.location_lat  := new.location_lat;
            r.location_lng  := new.location_lng;
        elsif new.scheduled_for is distinct from old.scheduled_for then
            raise exception 'Suggest a new time instead.' using errcode = 'check_violation';
        end if;

    elsif new.status = 'score_pending' and old.status in ('accepted', 'score_pending') then
        if old.status = 'score_pending'
           and new.proposed_winner is not distinct from old.proposed_winner
           and new.proposed_score  is not distinct from old.proposed_score then
            return r;  -- the same score again: nothing changes hands
        end if;
        if not v_started then
            raise exception 'You can report the score once the match has started.' using errcode = 'check_violation';
        end if;
        if old.to_user is null or new.proposed_winner is null
           or new.proposed_winner not in (old.from_user, old.to_user) then
            raise exception 'The winner has to be one of the two players.' using errcode = 'check_violation';
        end if;
        -- Casual matches carry a free-text note here. After a block, only a score.
        if v_blocked and new.proposed_score !~ '^[0-9 ,()\[\]-]{0,60}$' then
            raise exception 'Report just the score.' using errcode = 'check_violation';
        end if;
        r.status            := 'score_pending';
        r.proposed_winner   := new.proposed_winner;
        r.proposed_score    := new.proposed_score;
        r.proposed_by       := v_uid;
        r.score_proposed_at := now();
        r.score_disputed_at := null;

    elsif v_step = 'score_pending>accepted' then  -- dispute
        r.status            := 'accepted';
        -- The disputed score stays on the row: an admin can still settle it.
        r.score_proposed_at := null;
        r.score_disputed_at := now();

    elsif new.status = old.status then
        if new.scheduled_for is distinct from old.scheduled_for then
            raise exception 'Suggest a new time instead.' using errcode = 'check_violation';
        end if;

    elsif v_step in ('pending>accepted', 'pending>declined') and v_uid = old.to_user then
        r.status := new.status;

    elsif v_step = 'counter_offered>declined' then
        r.status := 'declined';

    elsif new.status = 'cancelled' and old.status in ('pending', 'accepted', 'counter_offered') then
        r.status := 'cancelled';
        r.cancelled_by := v_uid;

    elsif v_step = 'cancelled>declined' then  -- the app dismisses a cancellation this way
        r.status := 'declined';

    elsif v_step = 'accepted>no_show' and old.scheduled_for <= now() then
        r.status := 'no_show';
        r.cancelled_by := v_uid;  -- who reported it; increment_no_show reads this

    else
        raise exception 'This challenge can''t be changed that way any more. Pull to refresh.'
            using errcode = 'check_violation';
    end if;

    return r;
end;
$$;

-- One policy per action. The five overlapping ones all came to this.
drop policy if exists "Users can insert challenges" on public.challenges;
drop policy if exists "Users can send challenges" on public.challenges;
drop policy if exists "challenges create from self" on public.challenges;
drop policy if exists "Users can respond to challenges" on public.challenges;
drop policy if exists "Users can update challenges they received" on public.challenges;
drop policy if exists "Users can update their challenges" on public.challenges;
drop policy if exists "challenges recipient update" on public.challenges;
drop policy if exists "Users can cancel their own challenges" on public.challenges;
drop policy if exists "Users can delete their challenges" on public.challenges;
drop policy if exists challenges_delete_sender on public.challenges;
create policy challenges_delete_sender on public.challenges
  for delete to authenticated
  using (from_user = auth.uid() and status in ('pending', 'declined', 'cancelled'));

create or replace function public.counter_challenge(p_challenge_id uuid, p_new_date timestamp with time zone, p_message text default null, p_location text default null, p_location_lat double precision default null, p_location_lng double precision default null)
returns void language plpgsql security definer set search_path to 'public' as $$
begin
    if p_new_date is null or p_new_date < now() - interval '15 minutes' then
        raise exception 'Pick a time in the future.' using errcode = 'check_violation';
    end if;
    if exists (select 1 from challenges c
                 join profiles a on a.id = c.from_user
                 join profiles b on b.id = c.to_user
                where c.id = p_challenge_id
                  and (profile_is_minor(a.date_of_birth, a.tier, a.ntrp, a.is_managing_parent)
                       = profile_is_minor(b.date_of_birth, b.tier, b.ntrp, b.is_managing_parent)) is not true) then
        raise exception 'Adult and youth ladders are completely separate.' using errcode = 'check_violation';
    end if;
    if exists (select 1 from challenges c
                 join blocks b on (b.blocker_id = c.from_user and b.blocked_id = c.to_user)
                               or (b.blocker_id = c.to_user and b.blocked_id = c.from_user)
                where c.id = p_challenge_id) then
        raise exception 'You can''t play this player.' using errcode = 'check_violation';
    end if;

    update challenges
    set status                     = 'counter_offered',
        counter_offer_date         = p_new_date,
        counter_offer_message      = p_message,
        counter_offer_location     = p_location,
        counter_offer_location_lat = p_location_lat,
        counter_offer_location_lng = p_location_lng,
        counter_offer_by           = auth.uid()
    where id = p_challenge_id
      and to_user is not null
      and status in ('pending', 'accepted', 'counter_offered')
      and (from_user = auth.uid() or to_user = auth.uid());
    if not found then
        raise exception 'This challenge can''t be changed any more. Pull to refresh.';
    end if;
end;
$$;

create or replace function public.accept_counter_challenge(p_challenge_id uuid)
returns void language plpgsql security definer set search_path to 'public' as $$
begin
    update challenges
    set status                     = 'accepted',
        scheduled_for              = counter_offer_date,
        scheduled_for_end          = null,
        location_name              = coalesce(counter_offer_location, location_name),
        location_lat               = coalesce(counter_offer_location_lat, location_lat),
        location_lng               = coalesce(counter_offer_location_lng, location_lng),
        counter_offer_date         = null,
        counter_offer_message      = null,
        counter_offer_location     = null,
        counter_offer_location_lat = null,
        counter_offer_location_lng = null
    where id = p_challenge_id
      and status = 'counter_offered'
      and counter_offer_by is distinct from auth.uid()
      and (from_user = auth.uid() or to_user = auth.uid());
    if not found then
        raise exception 'That offer is waiting on the other player, or it''s gone.';
    end if;
end;
$$;

-- An agreed time is the poster's time, or one inside the poster's window, and
-- never in the past (the score opens up as soon as the match has started).
create or replace function public.accept_open_challenge(p_challenge_id uuid, p_user_id uuid, p_chosen_time timestamp with time zone default null, p_chosen_end_time timestamp with time zone default null)
returns void language plpgsql security definer set search_path to 'public' as $$
declare
    c     record;
    v_uid uuid := auth.uid();
begin
    if v_uid is null then
        raise exception 'accept_open_challenge: authentication required';
    end if;
    if p_user_id is not null and p_user_id <> v_uid then
        raise exception 'accept_open_challenge: cannot accept on behalf of another user';
    end if;

    select * into c from challenges
     where id = p_challenge_id and challenge_type = 'open' and status = 'pending' and from_user <> v_uid
       for update;
    if not found then
        raise exception 'Open challenge not found, already accepted, or you are the poster';
    end if;

    if coalesce(c.scheduled_for_end, c.scheduled_for) < now() - interval '15 minutes' then
        raise exception 'This open match has expired.';
    end if;
    if p_chosen_time is not null then
        if p_chosen_time < now() - interval '15 minutes' then
            raise exception 'Pick a time in the future.';
        end if;
        if c.scheduled_for_end is not null
           and (p_chosen_time < c.scheduled_for - interval '1 minute'
                or p_chosen_time > c.scheduled_for_end + interval '1 minute') then
            raise exception 'Chosen time is outside the poster''s available window';
        end if;
        -- The end may spill past the poster's window (Tara 2026-05-14); it
        -- only has to come after the start.
        if p_chosen_end_time is not null and p_chosen_end_time <= p_chosen_time then
            raise exception 'Chosen end time must be after the chosen start time';
        end if;
    end if;

    update challenges
       set status            = 'accepted',
           to_user           = v_uid,
           scheduled_for     = case
               -- One fixed time on the post: that is the time.
               when c.scheduled_for is not null and c.scheduled_for_end is null then c.scheduled_for
               else coalesce(p_chosen_time, c.scheduled_for)
           end,
           scheduled_for_end = case
               when c.scheduled_for is not null and c.scheduled_for_end is null then null
               when p_chosen_end_time is not null then p_chosen_end_time
               when p_chosen_time is not null     then null
               else c.scheduled_for_end
           end
     where id = p_challenge_id;
end;
$$;

-- Counts once, only for a match marked no-show, only by whoever marked it.
create or replace function public.increment_no_show(p_challenge_id uuid)
returns void language plpgsql security definer set search_path to 'public' as $$
declare
    v_uid uuid := auth.uid();
    v_opp uuid;
begin
    if v_uid is null then
        raise exception 'increment_no_show: authentication required';
    end if;

    update challenges
       set no_show_counted = true
     where id = p_challenge_id
       and status = 'no_show'
       and cancelled_by = v_uid
       and not no_show_counted
       and v_uid in (from_user, to_user)
    returning case when from_user = v_uid then to_user else from_user end into v_opp;

    if v_opp is not null then
        update profiles set no_show_count = coalesce(no_show_count, 0) + 1 where id = v_opp;
    end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. Results. One recorded match per challenge, and players can only write
--    their own private log.
-- ---------------------------------------------------------------------------
drop index if exists public.matches_challenge_id_idx;
create unique index if not exists matches_challenge_id_key
  on public.matches (challenge_id) where challenge_id is not null;

drop policy if exists matches_insert_reporter on public.matches;
drop policy if exists matches_insert_self_logged on public.matches;
create policy matches_insert_self_logged on public.matches
  for insert to authenticated
  with check (reported_by = auth.uid() and p1 = auth.uid() and p2 is null and challenge_id is null
              and is_self_logged and not coalesce(is_ranked, true));

drop policy if exists matches_update_participants on public.matches;
drop policy if exists matches_update_self_logged on public.matches;
create policy matches_update_self_logged on public.matches
  for update to authenticated
  using (is_self_logged and p1 = auth.uid() and p2 is null)
  with check (reported_by = auth.uid() and p1 = auth.uid() and p2 is null and challenge_id is null
              and is_self_logged and not coalesce(is_ranked, true));

drop policy if exists matches_delete_self_logged on public.matches;
create policy matches_delete_self_logged on public.matches
  for delete to authenticated
  using (is_self_logged and reported_by = auth.uid() and p2 is null);

create or replace function public.admin_accept_proposed_score(p_id uuid)
returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare c record;
begin
    perform admin_guard();
    select * into c from challenges where id = p_id for update;
    if not coalesce(c.status = 'score_pending'
                    or (c.status = 'accepted' and c.score_disputed_at is not null), false)
       or c.proposed_winner is null or c.proposed_score is null then
        raise exception 'No score is waiting on that challenge.';
    end if;
    perform report_match_result_impl(c.id, c.proposed_winner, c.proposed_score);
    update challenges set score_disputed_at = null where id = p_id;
    perform admin_log('challenge.accept_score', p_id::text, jsonb_build_object('score', c.proposed_score));
end; $$;

create or replace function public.auto_accept_stale_scores()
returns integer language plpgsql security definer
set search_path to 'public' set row_security to 'off' as $$
declare
    r record;
    n int := 0;
begin
    -- Locked, so a dispute or a confirmation landing now is seen, not raced.
    for r in
        select id, proposed_winner, proposed_score
          from challenges
         where status = 'score_pending'
           and score_proposed_at is not null
           and score_proposed_at < now() - interval '24 hours'
           and proposed_winner is not null
           for update skip locked
    loop
        begin
            perform public.report_match_result_impl(r.id, r.proposed_winner, r.proposed_score);
            n := n + 1;
        exception when others then
            raise warning 'auto_accept_stale_scores failed for challenge %: %', r.id, sqlerrm;
        end;
    end loop;
    return n;
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. Messages: the reader may only mark them read.
-- ---------------------------------------------------------------------------
revoke update on public.messages from anon, authenticated;
grant update (read_at) on public.messages to authenticated;

-- ---------------------------------------------------------------------------
-- 6. Family plans: the billing columns belong to the App Store webhook.
-- ---------------------------------------------------------------------------
revoke insert, update on public.family_groups from anon, authenticated;
grant insert (owner_id, name, plan_tier) on public.family_groups to authenticated;
grant update (name) on public.family_groups to authenticated;
-- The app never deletes a plan; delete_account does, as the service role.
revoke delete on public.family_groups from anon, authenticated;
drop policy if exists family_groups_delete on public.family_groups;

-- ---------------------------------------------------------------------------
-- 7. Profiles.
-- ---------------------------------------------------------------------------
-- For someone whose level is still to be rated ("not sure yet" at sign-up
-- stores NTRP 3.0 with this marker). Adults only.
create or replace function public.rate_myself(p_ntrp numeric)
returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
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
     where id = v_uid and ntrp_source = 'pending' and ntrp is not null and tier is null
       and profile_is_minor(date_of_birth, tier, ntrp, is_managing_parent) is false;
    if not found then
        raise exception 'You already have a rating. Change it in Settings.' using errcode = 'check_violation';
    end if;
end;
$$;

create or replace function public.profiles_protect_client_fields()
returns trigger language plpgsql set search_path to '' as $$
declare
    v_onboarded boolean;
    v_kid boolean;
begin
    if current_user not in ('authenticated', 'anon') then
        return new;
    end if;

    if new.tier not between 1 and 6 then
        raise exception 'That level doesn''t exist.' using errcode = 'check_violation';
    end if;

    if tg_op = 'INSERT' then
        new.rating := case  -- a starting rating belongs to the level picked
            when new.ntrp is not null then greatest(round(new.ntrp * 100)::int, least(round(new.ntrp * 100)::int + 49, new.rating))
            when new.tier is not null then greatest(new.tier * 100, least(new.tier * 100 + 99, new.rating))
            else greatest(100, least(700, new.rating)) end;
        new.rating := least(700, new.rating);
        new.ntrp_source := case when new.ntrp is not null then new.ntrp_source end;
        new.rating_deviation := 100;
        new.rating_volatility := 0.06;
        new.no_show_count := 0;
        new.is_hidden := false;
        new.last_ranked_match_at := null;
        new.terms_accepted_at := null;
        new.created_at := now();
        return new;
    end if;

    new.created_at           := old.created_at;
    new.is_hidden            := old.is_hidden;
    new.no_show_count        := old.no_show_count;
    new.last_ranked_match_at := old.last_ranked_match_at;
    new.terms_accepted_at    := old.terms_accepted_at;  -- accept_terms() writes it
    new.gender               := coalesce(new.gender, old.gender);
    v_kid := exists (select 1 from public.family_members fm
                      where fm.user_id = old.id and fm.role = 'kid');

    -- "I'm just managing" at sign-up: the app saves a blank tier-1 profile,
    -- then this flag. Allowed early on only, before any contact with another
    -- player, and never for a family's child.
    if new.is_managing_parent and not old.is_managing_parent
       and old.date_of_birth is null and old.ntrp is null
       and coalesce(old.tier, 1) = 1 and old.gender is null
       and old.created_at > now() - interval '30 days' and not v_kid
       and not exists (select 1 from public.friendships f where old.id in (f.user_id, f.friend_id))
       and not exists (select 1 from public.challenges c where old.id in (c.from_user, c.to_user)) then
        new.date_of_birth     := null;
        new.tier              := null;
        new.ntrp              := null;
        new.ntrp_source       := null;
        new.rating            := old.rating;
        new.rating_deviation  := old.rating_deviation;
        new.rating_volatility := old.rating_volatility;
        return new;
    end if;

    v_onboarded := old.tier is not null or old.ntrp is not null or old.is_managing_parent;
    -- Older family sign-ups gave a child a placeholder tier. With no ladder
    -- (gender) and no match yet, that child still has a level to pick.
    if old.gender is null and old.tier is not null and old.ntrp is null and new.ntrp is null
       and new.tier is not null and old.last_ranked_match_at is null and not old.is_managing_parent then
        new.rating := greatest(new.tier * 100, least(new.tier * 100 + 99, new.rating));
        old.tier := new.tier;
        old.rating := new.rating;
    end if;

    if not v_onboarded then
        new.is_managing_parent := old.is_managing_parent;
        if v_kid then
            new.ntrp := null;
        end if;
        new.ntrp_source := case when new.ntrp is not null then new.ntrp_source end;
        new.rating := case
            when new.ntrp is not null then greatest(round(new.ntrp * 100)::int, least(round(new.ntrp * 100)::int + 49, new.rating))
            when new.tier is not null then greatest(new.tier * 100, least(new.tier * 100 + 99, new.rating))
            else greatest(100, least(700, new.rating)) end;
        new.rating := least(700, new.rating);
        new.rating_deviation  := old.rating_deviation;
        new.rating_volatility := old.rating_volatility;
        if old.date_of_birth is not null then
            new.date_of_birth := old.date_of_birth;
        end if;
        return new;
    end if;

    -- From here on ratings and levels are server-owned: matches move them,
    -- and rate_myself() / complete_adult_transition() / pending_ntrp change
    -- a level. A managing parent who starts playing picks one once.
    new.rating            := old.rating;
    new.rating_deviation  := old.rating_deviation;
    new.rating_volatility := old.rating_volatility;
    if old.tier is not null or old.ntrp is not null or new.is_managing_parent then
        new.tier        := old.tier;
        new.ntrp        := old.ntrp;
        new.ntrp_source := old.ntrp_source;
    end if;

    -- Birth date: immutable once set; first set may not cross the bracket line.
    if old.date_of_birth is not null then
        new.date_of_birth := old.date_of_birth;
    elsif new.date_of_birth is not null
          and public.profile_is_minor(new.date_of_birth, new.tier, new.ntrp, new.is_managing_parent)
              is distinct from
              public.profile_is_minor(old.date_of_birth, old.tier, old.ntrp, old.is_managing_parent) then
        new.date_of_birth := old.date_of_birth;
    end if;

    -- "Managing" is for adults who don't have a level.
    if new.is_managing_parent and not old.is_managing_parent
       and coalesce(old.ntrp is not null or public.profile_is_minor(new.date_of_birth, new.tier, new.ntrp, false), true) then
        new.is_managing_parent := false;
    end if;

    -- No other edit may change the age group either.
    if public.profile_is_minor(new.date_of_birth, new.tier, new.ntrp, new.is_managing_parent)
       is distinct from
       public.profile_is_minor(old.date_of_birth, old.tier, old.ntrp, old.is_managing_parent) then
        new.tier := old.tier;
        new.ntrp := old.ntrp;
        new.ntrp_source := old.ntrp_source;
        new.is_managing_parent := old.is_managing_parent;
    end if;

    return new;
end;
$$;

drop trigger if exists profiles_protect_client_fields_trg on public.profiles;
create trigger profiles_protect_client_fields_trg
  before insert or update on public.profiles
  for each row execute function public.profiles_protect_client_fields();

drop policy if exists "Users can insert own profile" on public.profiles;
drop policy if exists "profiles insert own" on public.profiles;
drop policy if exists "Users can update own profile" on public.profiles;
drop policy if exists profiles_update_self on public.profiles;

commit;
