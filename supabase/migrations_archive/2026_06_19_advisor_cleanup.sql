-- 2026_06_19_advisor_cleanup.sql
--
-- SECURITY hygiene (Low) — clears the remaining actionable Supabase
-- security-advisor warnings without changing app behavior.
--
--  * Trigger functions were REST-callable by anon/authenticated. A trigger
--    function fires from its trigger regardless of EXECUTE grants, so
--    revoking direct EXECUTE breaks nothing but removes the
--    "/rest/v1/rpc/<trigger fn>" attack surface.
--  * rls_auto_enable() is an admin utility with no client caller — lock it
--    to the owner/service_role.
--  * expire_old_open_challenges() IS client-called (ChallengeRepository),
--    so authenticated keeps EXECUTE; only anon/PUBLIC are revoked.
--  * Pin search_path on the last two mutable functions (get_conversations,
--    family_members_enforce_caps). nearby_players/nearest_player were
--    pinned in 2026_06_19_nearby_rpc_definer_fix.sql.

-- trigger functions: no direct execute needed
REVOKE EXECUTE ON FUNCTION public.enforce_challenge_friend_gate()           FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.enforce_challenge_friend_gate_on_update() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.enforce_friendship_bracket_gate()         FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.family_members_enforce_caps()             FROM PUBLIC, anon, authenticated;

-- admin utility: not client-callable
REVOKE EXECUTE ON FUNCTION public.rls_auto_enable() FROM PUBLIC, anon, authenticated;

-- maintenance fn: client triggers it, so keep authenticated; drop anon/PUBLIC
REVOKE EXECUTE ON FUNCTION public.expire_old_open_challenges() FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.expire_old_open_challenges() TO authenticated, service_role;

-- pin remaining mutable search_paths
ALTER FUNCTION public.get_conversations(uuid)        SET search_path TO 'public';
ALTER FUNCTION public.family_members_enforce_caps()  SET search_path TO 'public';

-- location upserts: key on auth.uid() (no user_id param) — anon has no use for them
REVOKE EXECUTE ON FUNCTION public.upsert_my_location(double precision, double precision) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.upsert_player_location(double precision, double precision) FROM PUBLIC, anon;
