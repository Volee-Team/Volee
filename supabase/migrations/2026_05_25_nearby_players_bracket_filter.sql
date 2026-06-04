-- Server-side hard wall: nearby_players must never return cross-bracket
-- results. The client already filters by `player.isAdult == myAdult`,
-- but a kid showing up in an adult's nearby tab (or vice versa) is a
-- safety-critical bug — bake the filter into the RPC so it backstops
-- the client. Determines the caller's bracket by looking up auth.uid()'s
-- profile.ntrp: NOT NULL = adult, NULL = junior.
--
-- Tara 2026-05-25: Mia appeared in John Doe's suggested-friends/nearby
-- tab during demo testing. DB data + client filter both looked right,
-- but defense-in-depth at the SQL layer prevents this class of bug
-- entirely going forward.
CREATE OR REPLACE FUNCTION public.nearby_players(
  user_lat double precision,
  user_lng double precision,
  radius_miles double precision DEFAULT 25
)
RETURNS TABLE(
  id uuid, display_name text, sport text, rating integer,
  avatar_url text, distance_miles double precision,
  tier integer, gender text, ntrp numeric
)
LANGUAGE sql STABLE AS $function$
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
    AND (p.tier IS NOT NULL OR p.ntrp IS NOT NULL)
    -- Hard bracket wall (Tara cross-bracket isolation rule).
    -- Caller adult → only adults (ntrp not null).
    -- Caller junior → only juniors (ntrp null).
    AND (p.ntrp IS NOT NULL) = me.is_adult
    AND (ST_Distance(
      pl.location::geography,
      ST_SetSRID(ST_MakePoint(user_lng, user_lat), 4326)::geography
    ) / 1609.344) <= radius_miles
  ORDER BY p.id, distance_miles ASC;
$function$;
