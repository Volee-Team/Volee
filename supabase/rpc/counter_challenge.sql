-- counter_challenge(p_challenge_id, p_new_date, p_message, p_location, p_location_lat, p_location_lng)
-- Sends a counter-offer on a challenge. Tracks who sent it via counter_offer_by = auth.uid().
-- Lat/lng are stored alongside the text name so the map pin survives the
-- counter-offer round-trip and lands on the main challenge when accepted.
-- SECURITY DEFINER to bypass RLS on counter_offered rows.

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
