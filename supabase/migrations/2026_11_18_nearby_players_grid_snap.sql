-- Security audit 2026-11-18 (medium): nearby_players-caller-origin-exact-distance-location-disclosure
--
-- nearby_players returned full-precision distance from a caller-chosen
-- origin, so same-bracket players' exact stored locations (often home) could
-- be recovered by querying from a few points. The app always saves the
-- caller's location first and asks for a 99,999-mile radius, so origin and
-- radius stay as they are. Instead, every OTHER player's point is snapped to
-- a ~1 mile grid (0.015 degrees) before measuring, so no query pattern can
-- recover it more precisely than its grid cell. Distances shift by at most
-- about a mile, which does not change the 25-mile "nearby" split.

begin;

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
$function$;

commit;
