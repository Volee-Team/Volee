-- The 6-arg counter_challenge (with lat/lng) was added via CREATE OR REPLACE
-- in 2026_04_24_counter_offer_location_lat_lng.sql. CREATE OR REPLACE only
-- replaces a function of the EXACT same signature, so the original 4-arg
-- version stayed live alongside the new one. PostgREST then sees two
-- overloads and refuses to choose, returning PGRST203.
--
-- Fix: drop the legacy 4-arg signature.

DROP FUNCTION IF EXISTS public.counter_challenge(uuid, timestamptz, text, text);
