-- 2026_09_24_get_email_for_username_service_role_only.sql
--
-- ⚠️ NOT YET APPLIED. Apply only after the app build that signs in by
-- username through the `sign-in` edge function (branch
-- username-signin-server) is live and adopted. Until then, older app
-- versions still call this RPC before login; after the revoke they show
-- "Couldn't look up that username. Try signing in with your email." and
-- email sign-in keeps working.
--
-- WHY: get_email_for_username is SECURITY DEFINER and was executable by
-- anon (the 06-19 lockdown left it open on purpose because the client
-- needed it pre-login). Anyone could fetch any user's email by guessing a
-- username (68 accounts exposed as of 2026-09-24). The lookup now happens
-- inside the `sign-in` and `password-reset` edge functions with the service
-- role, so only service_role needs it.
--
-- Probe: tests/sql/get_email_for_username_not_public.sql (expect zero rows).

revoke all on function public.get_email_for_username(citext) from public, anon, authenticated;
grant execute on function public.get_email_for_username(citext) to service_role;
