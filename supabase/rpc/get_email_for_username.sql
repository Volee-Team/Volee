-- get_email_for_username  (canonical copy — synced from
-- supabase/migrations/2026_06_19_privileged_rpc_lockdown.sql)

CREATE OR REPLACE FUNCTION public.get_email_for_username(p_username citext)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT u.email
  FROM public.profiles p
  JOIN auth.users u ON u.id = p.id
  WHERE p.username = p_username
  LIMIT 1;
$function$;

-- 2026-09-24: server-side only. The sign-in and password-reset edge
-- functions call this with the service role; clients never may (it hands
-- out an email for a guessed username). Applied with the 1.5.0 release.
revoke all on function public.get_email_for_username(citext) from public, anon, authenticated;
grant execute on function public.get_email_for_username(citext) to service_role;
