-- nearest_player(user_lat, user_lng)
-- Returns the single closest player using PostGIS on player_locations.

CREATE OR REPLACE FUNCTION public.nearest_player(
    user_lat double precision,
    user_lng double precision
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
  ORDER BY distance_miles ASC
  LIMIT 1;
$function$;
