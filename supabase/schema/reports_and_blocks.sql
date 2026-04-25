-- Live DDL for reports + blocks (applied 2026-04-24 via migration)

CREATE TABLE public.reports (
    id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    reporter_id     uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    reported_id     uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    reason          text NOT NULL,
    note            text,
    created_at      timestamptz NOT NULL DEFAULT now(),
    resolved        boolean NOT NULL DEFAULT false,
    resolution_note text,
    CHECK (reporter_id <> reported_id)
);

CREATE TABLE public.blocks (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    blocker_id  uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    blocked_id  uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    created_at  timestamptz NOT NULL DEFAULT now(),
    CHECK (blocker_id <> blocked_id),
    UNIQUE (blocker_id, blocked_id)
);
