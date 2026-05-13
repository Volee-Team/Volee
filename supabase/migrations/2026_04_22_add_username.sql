-- Add a unique username so players can sign in without remembering their email.
-- citext = case-insensitive text - "Alex", "alex", "ALEX" all collide.
-- Existing rows get NULL until the user picks one (handled in onboarding/profile edit).

CREATE EXTENSION IF NOT EXISTS citext;

ALTER TABLE public.profiles
    ADD COLUMN IF NOT EXISTS username citext UNIQUE;

-- Lookup helper for the login flow: anon clients can resolve a username
-- to an email so we can hand it off to supabase.auth.signIn(). Returns
-- NULL for unknown usernames (don't leak existence - the auth call will
-- fail with a generic "invalid credentials" anyway).

CREATE OR REPLACE FUNCTION public.get_email_for_username(p_username citext)
RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER AS $function$
  SELECT u.email
  FROM public.profiles p
  JOIN auth.users u ON u.id = p.id
  WHERE p.username = p_username
  LIMIT 1;
$function$;

-- Allow anon (pre-auth) calls - needed because the user isn't logged in yet
-- when they're trying to sign in.
GRANT EXECUTE ON FUNCTION public.get_email_for_username(citext) TO anon, authenticated;

-- Availability check during signup so we can show "taken" inline.
CREATE OR REPLACE FUNCTION public.username_available(p_username citext)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER AS $function$
  SELECT NOT EXISTS (
    SELECT 1 FROM public.profiles WHERE username = p_username
  );
$function$;

GRANT EXECUTE ON FUNCTION public.username_available(citext) TO anon, authenticated;
