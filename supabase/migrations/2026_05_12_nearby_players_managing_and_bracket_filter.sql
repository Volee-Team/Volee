-- 2026-05-12 - Discovery safety filters for nearby_players.
-- See supabase/rpc/nearby_players.sql for the full canonical body
-- (this file is the migration audit record).

DROP FUNCTION IF EXISTS public.nearby_players(double precision, double precision, double precision);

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
