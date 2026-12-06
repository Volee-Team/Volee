-- Update nearby_players RPC to also return tier + gender so the Swift
-- tier-adjacency safety filter actually works (was a no-op since the
-- function didn't return tier). Also adds DISTINCT ON (p.id) as a
-- defensive guard against the "person showing up twice" UI bug.
--
-- Postgres rejects CREATE OR REPLACE FUNCTION when the RETURNS TABLE
-- shape changes (6 cols → 8 cols here), so we DROP first. Verified
-- via pg_depend that no DB-side objects (views/triggers/funcs) call
-- this - only the Swift client does, and NearbyPlayer's tier+gender
-- fields are optional so the new return shape is backward-compatible
-- with already-built app binaries.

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
    gender         text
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
    p.gender
  FROM profiles p
  JOIN player_locations pl ON pl.user_id = p.id
  WHERE p.id != auth.uid()
  AND (ST_Distance(
    pl.location::geography,
    ST_SetSRID(ST_MakePoint(user_lng, user_lat), 4326)::geography
  ) / 1609.344) <= radius_miles
  ORDER BY p.id, distance_miles ASC;
$function$;
