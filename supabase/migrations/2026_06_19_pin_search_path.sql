-- 2026_06_19_pin_search_path.sql
--
-- SECURITY FIX (Low). These SECURITY DEFINER functions had a mutable
-- search_path — a privilege-escalation vector (a caller could prepend a
-- schema and shadow a referenced object). Pin it to 'public'. PostGIS and
-- citext both live in public (verified 2026-06-19), so the geography /
-- citext operators in the location and username functions still resolve.
--
-- st_estimatedextent(...) is intentionally excluded — it is owned by the
-- PostGIS extension, not us; altering extension-owned functions is wrong.

ALTER FUNCTION public.accept_counter_challenge(uuid)
  SET search_path TO 'public';
ALTER FUNCTION public.counter_challenge(uuid, timestamp with time zone, text, text, double precision, double precision)
  SET search_path TO 'public';
ALTER FUNCTION public.expire_old_open_challenges()
  SET search_path TO 'public';
ALTER FUNCTION public.upsert_my_location(double precision, double precision)
  SET search_path TO 'public';
ALTER FUNCTION public.upsert_player_location(double precision, double precision)
  SET search_path TO 'public';
ALTER FUNCTION public.username_available(citext)
  SET search_path TO 'public';
