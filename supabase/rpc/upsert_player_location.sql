-- upsert_player_location(user_lat, user_lng)
-- Inserts or updates the calling user's GPS location in player_locations.
-- Called by the app whenever CoreLocation delivers a new position.

CREATE OR REPLACE FUNCTION public.upsert_player_location(
    user_lat double precision,
    user_lng double precision
)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER AS $function$
BEGIN
  INSERT INTO player_locations (user_id, location, updated_at)
  VALUES (
    auth.uid(),
    ST_SetSRID(ST_MakePoint(user_lng, user_lat), 4326)::geography,
    now()
  )
  ON CONFLICT (user_id) DO UPDATE
    SET location = excluded.location, updated_at = now();
END;
$function$;
