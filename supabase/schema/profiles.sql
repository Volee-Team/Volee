-- public.profiles
-- Live schema as of 2026-04-28 (pulled via Supabase MCP)
-- NOTE: No lat/lng here — coordinates live in player_locations.location (PostGIS geography)
-- NOTE: `username` is citext UNIQUE — case-insensitive collision protection so
--       "Alex" and "alex" can't coexist. Used by AuthView for username login.
-- NOTE: `date_of_birth` is DATE (not timestamptz). PostgREST emits it as a
--       plain "yyyy-MM-dd" string, not ISO8601 with a time component, so the
--       iOS Profile model wraps it in `PostgresDate` for decoding.
-- NOTE: A profile is EITHER junior (tier non-null, ntrp null) OR adult
--       (tier null, ntrp non-null). The continuous `rating` column is the
--       internal score for both — bucketed to either tier or ntrp depending
--       on which side the user is on. `gender` for adults is 'Mens'/'Womens';
--       for juniors it's 'Boys'/'Girls'.

CREATE TABLE public.profiles (
    id                uuid PRIMARY KEY REFERENCES auth.users(id),
    display_name      text,
    username          citext UNIQUE,
    sport             text CHECK (sport = ANY (ARRAY['pickleball', 'tennis'])),
    rating            integer DEFAULT 1000,
    bio               text,
    created_at        timestamptz DEFAULT now(),
    updated_at        timestamptz DEFAULT now(),
    rating_system     text,
    imported_rating   double precision,
    age               integer,
    shot_count        integer,
    has_strong_serve  boolean,
    uses_spin         boolean,
    knows_kick_serve  boolean,
    organized_play    text,
    play_style        text,
    player_track      text,
    ball_type         text,
    rally_length      text,
    serve_quality     text,
    topspin_skill     text,
    match_experience  text,
    division          text,
    current_rating    double precision,
    avatar_url        text,
    tier              integer DEFAULT 1,            -- nullable; null = adult (NTRP) ladder
    utr               double precision,
    age_range         text,
    city              text,
    parent_name       text,
    favorite_shot     text,                         -- legacy, no longer surfaced
    known_for         text,                         -- legacy, no longer surfaced
    biggest_moment    text,                         -- legacy, no longer surfaced
    outside_tennis    text,
    favorite_player   text,
    other_sports      text,
    gender            text,                         -- 'Boys'/'Girls' (juniors) | 'Mens'/'Womens' (adults)
    no_show_count     integer DEFAULT 0,
    date_of_birth     date,                         -- plain DATE; iOS uses PostgresDate
    age_group         text CHECK (age_group IS NULL OR age_group IN ('12U','14U','16U','18U')),
    ntrp              numeric(2,1)
        CHECK (ntrp IS NULL OR (ntrp >= 1.5 AND ntrp <= 7.0 AND (ntrp * 2)::int = (ntrp * 2)::numeric)),
    ntrp_source       text
        CHECK (ntrp_source IS NULL OR ntrp_source IN ('usta_official','self_rated','pending'))
);
