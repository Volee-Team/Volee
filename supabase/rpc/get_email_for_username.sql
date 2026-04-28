-- get_email_for_username(p_username)
-- Pre-auth lookup that turns a username into the email Supabase auth needs.
-- Called from AuthViewModel.signIn when the identifier doesn't contain '@'.
-- Returns NULL for unknown usernames; the auth.signIn call afterwards will
-- fail with a generic "invalid credentials" error so we don't leak existence.

CREATE OR REPLACE FUNCTION public.get_email_for_username(p_username citext)
RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER AS $function$
  SELECT u.email
  FROM public.profiles p
  JOIN auth.users u ON u.id = p.id
  WHERE p.username = p_username
  LIMIT 1;
$function$;

GRANT EXECUTE ON FUNCTION public.get_email_for_username(citext) TO anon, authenticated;
