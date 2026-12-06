-- Server-side enforcement of the Apr 2026 challenge eligibility rule.
-- Policy:
--   * Both adults (ntrp IS NOT NULL on both sides) → open, no friend gate.
--   * Anyone under 18 involved on either side → require an accepted
--     friendship in either direction.
-- Open challenges (to_user IS NULL) are posted freely; the gate runs again
-- when to_user gets set on accept (covered by the UPDATE trigger below).
--
-- The client already enforces this in LadderView and PlayerProfileView;
-- this trigger is defense-in-depth so a hand-rolled API call can't bypass.
--
-- Apply via Supabase Dashboard → SQL Editor (MCP runs read-only).

CREATE OR REPLACE FUNCTION public.enforce_challenge_friend_gate()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
    sender_is_adult boolean;
    target_is_adult boolean;
    is_friends boolean;
BEGIN
    -- Open challenges post without a target; gate runs on accept instead.
    IF NEW.to_user IS NULL THEN
        RETURN NEW;
    END IF;

    -- Self-challenges aren't meaningful but aren't a friendship issue;
    -- let other layers reject them.
    IF NEW.from_user = NEW.to_user THEN
        RETURN NEW;
    END IF;

    SELECT (ntrp IS NOT NULL) INTO sender_is_adult
    FROM profiles WHERE id = NEW.from_user;

    SELECT (ntrp IS NOT NULL) INTO target_is_adult
    FROM profiles WHERE id = NEW.to_user;

    IF COALESCE(sender_is_adult, false) AND COALESCE(target_is_adult, false) THEN
        RETURN NEW;
    END IF;

    SELECT EXISTS (
        SELECT 1 FROM friendships f
        WHERE f.status = 'accepted'
          AND ((f.user_id = NEW.from_user AND f.friend_id = NEW.to_user)
               OR (f.user_id = NEW.to_user AND f.friend_id = NEW.from_user))
    ) INTO is_friends;

    IF is_friends THEN
        RETURN NEW;
    END IF;

    RAISE EXCEPTION USING
        ERRCODE = 'check_violation',
        MESSAGE = 'Challenges involving a junior require an accepted friendship.',
        HINT    = 'Send a friend request first; once accepted you can challenge.';
END;
$function$;

-- Same gate when an open challenge transitions from "no target" to a
-- specific target via accept_open_challenge. Doesn't fire for ordinary
-- updates (counter-offer, score, status flips) because to_user doesn't
-- change in those.
CREATE OR REPLACE FUNCTION public.enforce_challenge_friend_gate_on_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
    sender_is_adult boolean;
    target_is_adult boolean;
    is_friends boolean;
BEGIN
    -- Only run on the NULL → real-uuid transition (open-challenge accept).
    IF NOT (OLD.to_user IS NULL AND NEW.to_user IS NOT NULL) THEN
        RETURN NEW;
    END IF;

    IF NEW.from_user = NEW.to_user THEN
        RETURN NEW;
    END IF;

    SELECT (ntrp IS NOT NULL) INTO sender_is_adult
    FROM profiles WHERE id = NEW.from_user;

    SELECT (ntrp IS NOT NULL) INTO target_is_adult
    FROM profiles WHERE id = NEW.to_user;

    IF COALESCE(sender_is_adult, false) AND COALESCE(target_is_adult, false) THEN
        RETURN NEW;
    END IF;

    SELECT EXISTS (
        SELECT 1 FROM friendships f
        WHERE f.status = 'accepted'
          AND ((f.user_id = NEW.from_user AND f.friend_id = NEW.to_user)
               OR (f.user_id = NEW.to_user AND f.friend_id = NEW.from_user))
    ) INTO is_friends;

    IF is_friends THEN
        RETURN NEW;
    END IF;

    RAISE EXCEPTION USING
        ERRCODE = 'check_violation',
        MESSAGE = 'Challenges involving a junior require an accepted friendship.',
        HINT    = 'Send a friend request first; once accepted you can accept this match.';
END;
$function$;

DROP TRIGGER IF EXISTS enforce_challenge_friend_gate_trg        ON public.challenges;
DROP TRIGGER IF EXISTS enforce_challenge_friend_gate_update_trg ON public.challenges;

CREATE TRIGGER enforce_challenge_friend_gate_trg
BEFORE INSERT ON public.challenges
FOR EACH ROW
EXECUTE FUNCTION public.enforce_challenge_friend_gate();

CREATE TRIGGER enforce_challenge_friend_gate_update_trg
BEFORE UPDATE OF to_user ON public.challenges
FOR EACH ROW
EXECUTE FUNCTION public.enforce_challenge_friend_gate_on_update();

GRANT EXECUTE ON FUNCTION public.enforce_challenge_friend_gate()           TO authenticated;
GRANT EXECUTE ON FUNCTION public.enforce_challenge_friend_gate_on_update() TO authenticated;
