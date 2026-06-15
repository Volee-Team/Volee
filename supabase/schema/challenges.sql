-- public.challenges
-- Live schema as of 2026-04-22 (pulled via Supabase MCP)
-- Open challenges use challenge_type = 'open' (legacy open_challenges table is unused)

CREATE TABLE public.challenges (
    id                     uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    from_user              uuid REFERENCES public.profiles(id),
    to_user                uuid REFERENCES public.profiles(id),  -- NULL for open challenges until accepted
    sport                  text CHECK (sport = ANY (ARRAY['pickleball', 'tennis'])),
    message                text,
    status                 text DEFAULT 'pending' CHECK (status = ANY (ARRAY[
                               'pending', 'accepted', 'declined', 'completed',
                               'counter_offered', 'cancelled', 'score_pending', 'no_show'
                           ])),
    scheduled_for          timestamptz,
    created_at             timestamptz DEFAULT now(),
    updated_at             timestamptz DEFAULT now(),
    location_name          text,
    location_lat           double precision,
    location_lng           double precision,
    counter_offer_date     timestamptz,
    counter_offer_message  text,
    match_format           text,          -- 'bestOf3' | 'proSet' | 'fast4' | 'unstructured'
    challenge_type         text DEFAULT 'direct',  -- 'direct' | 'open'
    range_miles            double precision,
    city                   text,
    is_ranked              boolean DEFAULT true,
    guest_fee              text,
    balls_provided         text,
    court_info             text,
    advice                 text,
    proposed_score         text,
    proposed_winner        uuid REFERENCES public.profiles(id),
    proposed_by            uuid REFERENCES public.profiles(id),
    counter_offer_location     text,
    counter_offer_location_lat double precision,
    counter_offer_location_lng double precision,
    cancelled_by               uuid,
    counter_offer_by           uuid,
    score_disputed_at          timestamptz, -- set on dispute, cleared on next proposeScore
    score_proposed_at          timestamptz  -- set on propose; drives 24h auto-accept cron (auto_accept_stale_scores)
);
