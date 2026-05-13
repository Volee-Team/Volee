-- Tara hard rule (2026-05-04, see CLAUDE.md): 18+ and U18 NEVER see or
-- interact with each other. The earlier friend-bridge migration
-- (2026_04_29_friend_gate_challenges.sql) let cross-bracket pairs
-- challenge each other if they were friends - that compromise is gone.
-- This migration:
--
--   1. Replaces enforce_challenge_friend_gate() so cross-bracket is a
--      hard reject regardless of friendship status.
--   2. Replaces enforce_challenge_friend_gate_on_update() with the same.
--   3. Adds enforce_friendship_bracket_gate() + a BEFORE INSERT trigger
--      on friendships so cross-bracket friend requests can't even be
--      created.
--
-- Apply via Supabase Dashboard → SQL Editor (MCP runs read-only).

-- 1. Direct-challenge INSERT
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
    -- Open challenges (no target yet) post freely.
    IF NEW.to_user IS NULL THEN
        RETURN NEW;
    END IF;

    -- Self-challenges aren't a friendship issue.
    IF NEW.from_user = NEW.to_user THEN
        RETURN NEW;
    END IF;

    SELECT (ntrp IS NOT NULL) INTO sender_is_adult
    FROM profiles WHERE id = NEW.from_user;

    SELECT (ntrp IS NOT NULL) INTO target_is_adult
    FROM profiles WHERE id = NEW.to_user;

    -- 🚨 Hard wall - cross-bracket reject, no friend escape.
    IF COALESCE(sender_is_adult, false) <> COALESCE(target_is_adult, false) THEN
        RAISE EXCEPTION USING
            ERRCODE = 'check_violation',
            MESSAGE = 'Adult and youth ladders are completely separate.',
            HINT    = 'Use the casual-match log if you played someone outside your age group off the platform.';
    END IF;

    -- Both adults - no friend gate.
    IF COALESCE(sender_is_adult, false) AND COALESCE(target_is_adult, false) THEN
        RETURN NEW;
    END IF;

    -- Both juniors - friendship required.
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
        MESSAGE = 'Junior players must be accepted friends to challenge each other.',
        HINT    = 'Send a friend request first; once accepted you can challenge.';
END;
$function$;

-- 2. Open-challenge accept (UPDATE setting to_user from NULL → uuid)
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

    -- 🚨 Hard wall - cross-bracket reject, no friend escape.
    IF COALESCE(sender_is_adult, false) <> COALESCE(target_is_adult, false) THEN
        RAISE EXCEPTION USING
            ERRCODE = 'check_violation',
            MESSAGE = 'Adult and youth ladders are completely separate.',
            HINT    = 'Use the casual-match log if you played someone outside your age group off the platform.';
    END IF;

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
        MESSAGE = 'Junior players must be accepted friends to accept each other''s open challenges.',
        HINT    = 'Send a friend request first; once accepted you can accept this match.';
END;
$function$;

-- 3. Friendship INSERT - block cross-bracket friend requests at the source
CREATE OR REPLACE FUNCTION public.enforce_friendship_bracket_gate()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
    sender_is_adult boolean;
    target_is_adult boolean;
BEGIN
    IF NEW.user_id = NEW.friend_id THEN
        RETURN NEW;  -- self-friendship is nonsense, let other layers reject
    END IF;

    SELECT (ntrp IS NOT NULL) INTO sender_is_adult
    FROM profiles WHERE id = NEW.user_id;

    SELECT (ntrp IS NOT NULL) INTO target_is_adult
    FROM profiles WHERE id = NEW.friend_id;

    IF COALESCE(sender_is_adult, false) <> COALESCE(target_is_adult, false) THEN
        RAISE EXCEPTION USING
            ERRCODE = 'check_violation',
            MESSAGE = 'Adult and youth ladders are completely separate.',
            HINT    = 'You can''t send a friend request to a player in a different age group.';
    END IF;

    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS enforce_friendship_bracket_gate_trg ON public.friendships;

CREATE TRIGGER enforce_friendship_bracket_gate_trg
BEFORE INSERT ON public.friendships
FOR EACH ROW
EXECUTE FUNCTION public.enforce_friendship_bracket_gate();

GRANT EXECUTE ON FUNCTION public.enforce_friendship_bracket_gate() TO authenticated;
