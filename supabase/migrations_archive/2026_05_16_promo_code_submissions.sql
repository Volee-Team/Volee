-- Capture promo codes entered at the paywall (Tara 2026-05-16).
-- We're not applying discounts in v1 - this is purely "what codes
-- are people typing, and which ones became purchases" telemetry.
-- The team reads via service-role / SQL editor; no in-app surface.

CREATE TABLE IF NOT EXISTS public.promo_code_submissions (
    id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id      UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    code         TEXT NOT NULL CHECK (length(btrim(code)) > 0),
    plan_tier    TEXT,
    member_count INT,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- For "what codes did THIS user try" lookups + sort-by-recent on the
-- admin side. user_id + created_at covers both shapes.
CREATE INDEX IF NOT EXISTS promo_code_submissions_user_id_idx
    ON public.promo_code_submissions (user_id, created_at DESC);

-- Case-insensitive frequency rollup ("how many people typed VOLEE20")
-- - the admin queries we'll write are LOWER(code), so seed the index.
CREATE INDEX IF NOT EXISTS promo_code_submissions_code_lower_idx
    ON public.promo_code_submissions (LOWER(code));

ALTER TABLE public.promo_code_submissions ENABLE ROW LEVEL SECURITY;

-- Only authenticated users can insert, and only as themselves.
-- No SELECT / UPDATE / DELETE policy = nothing readable / mutable
-- from client. Service role bypasses RLS for admin reads.
CREATE POLICY "users insert own promo codes"
    ON public.promo_code_submissions
    FOR INSERT
    TO authenticated
    WITH CHECK (auth.uid() = user_id);

COMMENT ON TABLE public.promo_code_submissions IS
    'Promo codes typed into the paywall. RLS: users INSERT own rows; '
    'admins read via service role. No discount logic - telemetry only.';
