-- nearby_players(user_lat, user_lng, radius_miles)
-- Returns players within radius using PostGIS ST_Distance on player_locations.
--
-- 2026-05-12: added two safety filters Tara asked for after seeing kids
-- in her 4.0-adult friends list:
--
--   1. Managing parents (is_managing_parent = true) are stripped. They
--      have no tennis identity and must never appear in ladder /
--      discovery / social surfaces. Defense-in-depth - the iOS layer
--      also won't render them, but pushing the filter into the RPC means
--      a stale client build can't accidentally leak.
--
--   2. Profiles that haven't completed onboarding (both tier AND ntrp
--      null) are stripped. A kid mid-onboarding has tier=null AND
--      ntrp=null, which previously mis-categorised them as "adult" by
--      the old `theirAdult = tier == nil` client filter. With this
--      filter they're invisible until they pick a placement.
--
-- ntrp is now in the SELECT so the client can use `ntrp != nil` as the
-- adult/junior signal (more reliable than tier == nil).
--
-- Regression probe: tests/sql/nearby_players_managing_filter.sql.

CREATE OR REPLACE FUNCTION public.nearby_players(
    user_lat     double precision,
    user_lng     double precision,
    radius_miles double precision DEFAULT 25
)
RETURNS TABLE(
    id             uuid,
    display_name   text,
    sport          text,
    rating         integer,
    avatar_url     text,
    distance_miles double precision,
    tier           integer,
    gender         text,
    ntrp           numeric
)
LANGUAGE sql STABLE AS $function$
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
  WHERE p.id != auth.uid()
    AND COALESCE(p.is_managing_parent, false) = false
    AND (p.tier IS NOT NULL OR p.ntrp IS NOT NULL)
    AND (ST_Distance(
      pl.location::geography,
      ST_SetSRID(ST_MakePoint(user_lng, user_lat), 4326)::geography
    ) / 1609.344) <= radius_miles
  ORDER BY p.id, distance_miles ASC;
$function$;
