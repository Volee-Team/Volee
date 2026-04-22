-- username_available(p_username)
-- Returns true if the username is not yet taken. Used by AuthView during
-- sign-up so we can warn inline instead of letting the unique-constraint
-- error blow up after auth account creation.

CREATE OR REPLACE FUNCTION public.username_available(p_username citext)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER AS $function$
  SELECT NOT EXISTS (
    SELECT 1 FROM public.profiles WHERE username = p_username
  );
$function$;

GRANT EXECUTE ON FUNCTION public.username_available(citext) TO anon, authenticated;
