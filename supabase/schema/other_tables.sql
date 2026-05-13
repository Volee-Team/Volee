-- Supporting tables
-- Live schema as of 2026-04-22 (pulled via Supabase MCP)

-- Completed matches (written by report_match_result RPC)
CREATE TABLE public.matches (
    id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    sport           text CHECK (sport = ANY (ARRAY['pickleball', 'tennis'])),
    p1              uuid REFERENCES public.profiles(id),
    p2              uuid REFERENCES public.profiles(id),
    winner          uuid REFERENCES public.profiles(id),
    reported_by     uuid REFERENCES public.profiles(id),
    status          text DEFAULT 'pending_confirm' CHECK (status = ANY (ARRAY[
                        'pending_confirm', 'confirmed', 'disputed', 'void'
                    ])),
    score           text,
    played_at       timestamptz DEFAULT now(),
    challenge_id    uuid REFERENCES public.challenges(id),
    created_at      timestamptz DEFAULT now(),
    p1_rank_before  integer,
    p1_rank_after   integer,
    p2_rank_before  integer,
    p2_rank_after   integer,
    is_ranked       boolean DEFAULT true
);

-- Friend requests and accepted friendships
CREATE TABLE public.friendships (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id    uuid REFERENCES public.profiles(id),
    friend_id  uuid REFERENCES public.profiles(id),
    status     text DEFAULT 'pending' CHECK (status = ANY (ARRAY['pending', 'accepted', 'declined'])),
    created_at timestamptz DEFAULT now()
);

-- Direct messages (gated: requires active match OR accepted friendship)
CREATE TABLE public.messages (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    from_user  uuid REFERENCES public.profiles(id),
    to_user    uuid REFERENCES public.profiles(id),
    body       text CHECK (char_length(body) > 0),
    read_at    timestamptz,
    created_at timestamptz DEFAULT now()
);

-- Season-end rating archives
CREATE TABLE public.season_history (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    season       integer,
    player_id    uuid REFERENCES public.profiles(id),
    final_rating integer,
    final_tier   integer,
    archived_at  timestamptz DEFAULT now()
);

-- In-app feedback submissions
CREATE TABLE public.feedback (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id     uuid REFERENCES auth.users(id),
    message     text,
    app_version text,
    os_version  text,
    created_at  timestamptz DEFAULT now()
);

-- APNs push tokens for in-app notifications
CREATE TABLE public.push_tokens (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id    uuid REFERENCES auth.users(id),
    token      text,
    platform   text DEFAULT 'ios',
    updated_at timestamptz DEFAULT now()
);

-- LEGACY: open_challenges table - 0 rows, unused. App uses challenges WHERE challenge_type='open'.
-- Do not write to this table.
