-- public.player_locations
-- Live schema as of 2026-04-22 (pulled via Supabase MCP)
-- Stores one GPS point per user using PostGIS geography type.
-- Written via upsert_player_location(user_id, lat, lng) RPC.
-- nearby_players and nearest_player RPCs read from this table.

CREATE TABLE public.player_locations (
    user_id     uuid PRIMARY KEY REFERENCES public.profiles(id),
    location    geography,   -- PostGIS point (SRID 4326)
    updated_at  timestamptz DEFAULT now()
);
