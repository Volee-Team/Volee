-- accept_counter_challenge(p_challenge_id)
-- Caller accepts the pending counter-offer:
--   • moves counter_offer_date into scheduled_for
--   • moves counter_offer_location + lat/lng into the main location fields
--     (COALESCE so a time-only counter doesn't wipe an existing location)
--   • resets status to 'accepted'
--   • clears all counter_offer_* fields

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
