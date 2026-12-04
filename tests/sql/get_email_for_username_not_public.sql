-- Regression probe for 2026_09_24_get_email_for_username_service_role_only.sql
--
-- EXPECT: zero rows once that migration is applied. Any row = the username
-- -> email lookup is callable by a client again, which leaks every user's
-- email to anyone who can guess a username.
--
-- Before the revoke (2026-09-24) this returns two rows (anon,
-- authenticated). Verified live that day: anon call with a nonexistent
-- username returned HTTP 200 null (callable), not a permission error.
--
-- The `sign-in` / `password-reset` edge functions call it as service_role,
-- so service_role must KEEP execute (checked in the second branch).

select 'VIOLATION: ' || r || ' can execute get_email_for_username' as issue
from unnest(array['anon', 'authenticated']) r
where has_function_privilege(r, 'public.get_email_for_username(citext)'::regprocedure, 'EXECUTE')

union all

select 'VIOLATION: service_role lost execute (username sign-in would break)'
where not has_function_privilege('service_role', 'public.get_email_for_username(citext)'::regprocedure, 'EXECUTE');
