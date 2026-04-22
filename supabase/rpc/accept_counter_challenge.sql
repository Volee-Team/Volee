-- accept_counter_challenge(p_challenge_id)
-- Caller accepts the pending counter-offer: moves counter_offer_date into scheduled_for,
-- resets status to 'accepted', clears counter offer fields.

CREATE OR REPLACE FUNCTION public.accept_counter_challenge(
    p_challenge_id uuid
)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER AS $function$
BEGIN
    UPDATE challenges
    SET status                 = 'accepted',
        scheduled_for          = counter_offer_date,
        counter_offer_date     = NULL,
        counter_offer_message  = NULL,
        counter_offer_location = NULL
    WHERE id = p_challenge_id
      AND status = 'counter_offered'
      AND (from_user = auth.uid() OR to_user = auth.uid());

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Challenge not found, not counter_offered, or you are not a participant';
    END IF;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.accept_counter_challenge(uuid) TO authenticated;
