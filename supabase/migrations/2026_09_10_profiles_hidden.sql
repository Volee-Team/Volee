-- 2026_09_10_profiles_hidden.sql
--
-- John 2026-09-10: "the admin account shouldn't be viewable by any other
-- accounts."
--
-- profiles.is_hidden. A hidden profile is invisible to everyone but itself
-- and admins, at every surface that lists other players:
--
--   * RLS on profiles: the SELECT policy goes through same_bracket_as_me(),
--     which now answers false for a hidden target. That covers every direct
--     table read -- the ladder, name search, friend lookups, profile pages.
--   * nearby_players (SECURITY DEFINER, so RLS doesn't reach it): filter added.
--   * Flex fan-out and the season drip: doubles_bracket_of() answers NULL for
--     a hidden profile, and both use that as their first wall -- so the
--     admin gets no broadcast notifications and can't be found by the flex
--     feed's bracket match either.
--   * doubles_flex_challenge_player: "could not be found" for a hidden
--     target, the same as a nonexistent one.
--
-- Deliberately NOT done: nothing stops the admin account itself from acting
-- (challenging, messaging). It has no reason to, and a rule that hides it
-- is enough; a rule that neuters it is a different feature.

begin;

alter table public.profiles add column if not exists is_hidden boolean not null default false;
comment on column public.profiles.is_hidden is
    'Invisible to other players at every listing surface (admin/service accounts). 2026-09-10.';

create or replace function public.same_bracket_as_me(target uuid)
returns boolean
language sql
stable
security definer
set search_path to ''
as $$
  with m as (
    select case
      when date_of_birth is not null
        then (date_of_birth > (current_date - interval '18 years'))
      else (tier is not null and ntrp is null
            and coalesce(is_managing_parent, false) = false)
    end as is_minor
    from public.profiles where id = auth.uid()
  ),
  t as (
    select case
      when date_of_birth is not null
        then (date_of_birth > (current_date - interval '18 years'))
      else (tier is not null and ntrp is null
            and coalesce(is_managing_parent, false) = false)
    end as is_minor,
    coalesce(is_hidden, false) as hidden
    from public.profiles where id = target
  )
  -- true iff both minors or both adults; NULL (→ blocked) if target missing;
  -- false if the target is hidden and the caller isn't an admin.
  select (select is_minor from m) = (select is_minor from t)
     and (not (select hidden from t) or public.app_is_admin());
$$;

create or replace function public.nearby_players(user_lat double precision, user_lng double precision, radius_miles double precision default 25)
returns table(id uuid, display_name text, sport text, rating integer, avatar_url text, distance_miles double precision, tier integer, gender text, ntrp numeric)
language sql
stable
security definer
set search_path to 'public'
as $$
  WITH me AS (
    SELECT ntrp IS NOT NULL AS is_adult
      FROM profiles WHERE id = auth.uid()
  )
  SELECT DISTINCT ON (p.id)
    p.id,
    p.display_name,
    p.sport,
    p.rating,
    p.avatar_url,
    (ST_Distance(
      pl.location::geography,
      ST_SetSRID(ST_MakePoint(user_lng, user_lat), 4326)::geography
    ) / 1609.344) AS distance_miles,
    p.tier,
    p.gender,
    p.ntrp
  FROM profiles p
  JOIN player_locations pl ON pl.user_id = p.id
  CROSS JOIN me
  WHERE p.id != auth.uid()
    AND COALESCE(p.is_managing_parent, false) = false
    AND NOT COALESCE(p.is_hidden, false)
    AND (p.tier IS NOT NULL OR p.ntrp IS NOT NULL)
    -- Hard bracket wall (Tara cross-bracket isolation rule).
    AND (p.ntrp IS NOT NULL) = me.is_adult
    AND (ST_Distance(
      pl.location::geography,
      ST_SetSRID(ST_MakePoint(user_lng, user_lat), 4326)::geography
    ) / 1609.344) <= radius_miles
  ORDER BY p.id, distance_miles ASC;
$$;

-- doubles_bracket_of: NULL for hidden, so every bracket wall excludes them.
do $$
declare src text;
begin
    select pg_get_functiondef('public.doubles_bracket_of(uuid)'::regprocedure) into src;
    if position('is_hidden' in src) > 0 then
        raise notice 'doubles_bracket_of already hidden-aware';
        return;
    end if;
    -- Wrap: rename the original and put a guard in front of it.
    execute replace(src, 'FUNCTION public.doubles_bracket_of(', 'FUNCTION public.doubles_bracket_of_unhidden(');
    execute $f$
        create or replace function public.doubles_bracket_of(target uuid)
        returns text
        language sql
        stable
        security definer
        set search_path = public, pg_temp
        as $b$
            select case
                when exists (select 1 from public.profiles where id = target and coalesce(is_hidden,false))
                    then null
                else public.doubles_bracket_of_unhidden(target)
            end;
        $b$;
    $f$;
    revoke all on function public.doubles_bracket_of_unhidden(uuid) from public, anon, authenticated;
end $$;

-- doubles_flex_challenge_player: a hidden target "could not be found".
do $$
declare src text;
begin
    select pg_get_functiondef(p.oid) into src
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = 'doubles_flex_challenge_player';
    if position('is_hidden' in src) > 0 then return; end if;
    if position('select 1 from public.profiles where id = p_to_player)' in src) = 0 then
        raise exception 'doubles_flex_challenge_player changed shape — patch by hand';
    end if;
    execute replace(src,
        'select 1 from public.profiles where id = p_to_player)',
        'select 1 from public.profiles where id = p_to_player and not coalesce(is_hidden, false))');
end $$;

update public.profiles set is_hidden = true
 where id in (select id from auth.users where email = 'admin@volee.test');

commit;
