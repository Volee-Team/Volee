-- Add lat/lng columns for counter offer location so the map pin survives
-- the counter-offer round-trip. Without these, countering with a new venue
-- kept only the name string; lat/lng were dropped, and on accept the main
-- location fields weren't updated at all — location appeared to "revert".

ALTER TABLE challenges
  ADD COLUMN IF NOT EXISTS counter_offer_location_lat double precision,
  ADD COLUMN IF NOT EXISTS counter_offer_location_lng double precision;

-- Rewrite counter_challenge to accept + store location lat/lng.
CREATE OR REPLACE FUNCTION public.counter_challenge(
    p_challenge_id uuid,
    p_new_date     timestamptz,
    p_message      text DEFAULT NULL,
    p_location     text DEFAULT NULL,
    p_location_lat double precision DEFAULT NULL,
    p_location_lng double precision DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER AS $function$
BEGIN
    UPDATE challenges
    SET status                     = 'counter_offered',
        counter_offer_date         = p_new_date,
        counter_offer_message      = p_message,
        counter_offer_location     = p_location,
        counter_offer_location_lat = p_location_lat,
        counter_offer_location_lng = p_location_lng,
        counter_offer_by           = auth.uid()
    WHERE id = p_challenge_id
      AND (from_user = auth.uid() OR to_user = auth.uid());

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Challenge not found or you are not a participant';
    END IF;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.counter_challenge(uuid, timestamptz, text, text, double precision, double precision) TO authenticated;

-- Rewrite accept_counter_challenge to actually apply the counter location.
-- COALESCE so a time-only counter (no new location) doesn't wipe the
-- existing location.
CREATE OR REPLACE FUNCTION public.accept_counter_challenge(
    p_challenge_id uuid
)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER AS $function$
BEGIN
    UPDATE challenges
    SET status                     = 'accepted',
        scheduled_for              = counter_offer_date,
        location_name              = COALESCE(counter_offer_location, location_name),
        location_lat               = COALESCE(counter_offer_location_lat, location_lat),
        location_lng               = COALESCE(counter_offer_location_lng, location_lng),
        counter_offer_date         = NULL,
        counter_offer_message      = NULL,
        counter_offer_location     = NULL,
        counter_offer_location_lat = NULL,
        counter_offer_location_lng = NULL
    WHERE id = p_challenge_id
      AND status = 'counter_offered'
      AND (from_user = auth.uid() OR to_user = auth.uid());

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Challenge not found, not counter_offered, or you are not a participant';
    END IF;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.accept_counter_challenge(uuid) TO authenticated;
