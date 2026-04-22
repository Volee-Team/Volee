-- nearby_players(user_lat, user_lng, radius_miles)
-- Returns players within radius using PostGIS ST_Distance on player_locations.
-- NOTE: does NOT return tier or gender — filter those client-side from profiles.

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
    distance_miles double precision
)
LANGUAGE sql STABLE AS $function$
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
  WHERE p.id != auth.uid()
  AND (ST_Distance(
    pl.location::geography,
    ST_SetSRID(ST_MakePoint(user_lng, user_lat), 4326)::geography
  ) / 1609.344) <= radius_miles
  ORDER BY distance_miles ASC;
$function$;
