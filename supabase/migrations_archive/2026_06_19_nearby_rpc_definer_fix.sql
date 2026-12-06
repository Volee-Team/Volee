-- 2026_06_19_nearby_rpc_definer_fix.sql
--
-- REGRESSION FIX for 2026_06_19_lock_down_profiles_locations_rls.sql.
--
-- That migration locked player_locations SELECT to self-only, on the
-- assumption (stated in its header) that peer-location reads went through
-- SECURITY DEFINER RPCs. They did NOT: nearby_players and nearest_player
-- were SECURITY INVOKER and relied on the old permissive player_locations
-- SELECT to read other users' rows. After the lockdown they ran as the
-- caller and could see only the caller's own location → nearby discovery
-- returned ZERO rows (verified live: nearby_players for an adult with an
-- adult neighbor 8km away returned 0).
--
-- Fix: make both SECURITY DEFINER (so they bypass RLS, as the lockdown
-- assumed) with a pinned search_path, and keep peer data safe via the
-- in-function bracket wall. nearby_players already had that wall;
-- nearest_player had NONE, so making it DEFINER without one would leak a
-- cross-bracket player (e.g. a junior sharing coords with an adult). The
-- wall is therefore ADDED to nearest_player here. Both are restricted to
-- authenticated (anon yields no rows anyway: auth.uid() NULL → is_adult
-- NULL → bracket predicate NULL → no matches).

-- ── nearby_players: same body, now SECURITY DEFINER + pinned path ─────────
CREATE OR REPLACE FUNCTION public.nearby_players(
    user_lat double precision,
    user_lng double precision,
    radius_miles double precision DEFAULT 25
)
RETURNS TABLE(id uuid, display_name text, sport text, rating integer,
              avatar_url text, distance_miles double precision,
              tier integer, gender text, ntrp numeric)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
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
    AND (p.ntrp IS NOT NULL) = me.is_adult
    AND (ST_Distance(
      pl.location::geography,
      ST_SetSRID(ST_MakePoint(user_lng, user_lat), 4326)::geography
    ) / 1609.344) <= radius_miles
  ORDER BY p.id, distance_miles ASC;
$function$;

REVOKE EXECUTE ON FUNCTION public.nearby_players(double precision,double precision,double precision) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.nearby_players(double precision,double precision,double precision) TO authenticated, service_role;

-- ── nearest_player: SECURITY DEFINER + pinned path + ADDED bracket wall ───
CREATE OR REPLACE FUNCTION public.nearest_player(
    user_lat double precision,
    user_lng double precision
)
RETURNS TABLE(id uuid, display_name text, sport text, rating integer,
              avatar_url text, distance_miles double precision)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  WITH me AS (
    SELECT ntrp IS NOT NULL AS is_adult
      FROM profiles WHERE id = auth.uid()
  )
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
  CROSS JOIN me
  WHERE p.id != auth.uid()
    AND COALESCE(p.is_managing_parent, false) = false
    AND (p.tier IS NOT NULL OR p.ntrp IS NOT NULL)
    -- Hard bracket wall — was MISSING; without it a DEFINER nearest_player
    -- would surface a cross-bracket player (e.g. a junior nearest an adult).
    AND (p.ntrp IS NOT NULL) = me.is_adult
  ORDER BY distance_miles ASC
  LIMIT 1;
$function$;

REVOKE EXECUTE ON FUNCTION public.nearest_player(double precision,double precision) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.nearest_player(double precision,double precision) TO authenticated, service_role;
