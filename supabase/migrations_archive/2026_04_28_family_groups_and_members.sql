-- Family plan - Phase 1.
-- One Apple subscription covers up to 6 Volee accounts. We track the
-- roster ourselves (Apple Family doesn't expose membership). Each member
-- is a real auth.users row with their own profile, ladder rank, etc.
--
-- A profile is junior or adult independently of family membership; family
-- is purely about who shares the picker on this device + who shares the
-- billing.
--
-- subscription_status lives on family_groups (one billing entity per
-- family). During beta everything is 'active' - Apple IAP receipt
-- validation is wired in Phase 3.

CREATE TABLE IF NOT EXISTS public.family_groups (
    id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_id             uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    name                 text,
    apple_family_id      text,
    subscription_status  text NOT NULL DEFAULT 'active'
        CHECK (subscription_status IN ('active','expired','unknown')),
    created_at           timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS family_groups_owner_idx ON public.family_groups (owner_id);

CREATE TABLE IF NOT EXISTS public.family_members (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    family_id   uuid NOT NULL REFERENCES public.family_groups(id) ON DELETE CASCADE,
    user_id     uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    role        text NOT NULL CHECK (role IN ('owner','parent','kid')),
    pin_hash    text,
    joined_at   timestamptz NOT NULL DEFAULT now(),
    UNIQUE (family_id, user_id)
);

CREATE INDEX IF NOT EXISTS family_members_family_idx ON public.family_members (family_id);
CREATE INDEX IF NOT EXISTS family_members_user_idx   ON public.family_members (user_id);

ALTER TABLE public.family_groups  ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.family_members ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS family_groups_select ON public.family_groups;
CREATE POLICY family_groups_select ON public.family_groups
    FOR SELECT TO authenticated
    USING (
        owner_id = auth.uid()
        OR EXISTS (
            SELECT 1 FROM public.family_members fm
             WHERE fm.family_id = public.family_groups.id
               AND fm.user_id   = auth.uid()
        )
    );

DROP POLICY IF EXISTS family_groups_insert ON public.family_groups;
CREATE POLICY family_groups_insert ON public.family_groups
    FOR INSERT TO authenticated
    WITH CHECK (owner_id = auth.uid());

DROP POLICY IF EXISTS family_groups_update ON public.family_groups;
CREATE POLICY family_groups_update ON public.family_groups
    FOR UPDATE TO authenticated
    USING (owner_id = auth.uid())
    WITH CHECK (owner_id = auth.uid());

DROP POLICY IF EXISTS family_groups_delete ON public.family_groups;
CREATE POLICY family_groups_delete ON public.family_groups
    FOR DELETE TO authenticated
    USING (owner_id = auth.uid());

DROP POLICY IF EXISTS family_members_select ON public.family_members;
CREATE POLICY family_members_select ON public.family_members
    FOR SELECT TO authenticated
    USING (
        user_id = auth.uid()
        OR EXISTS (
            SELECT 1 FROM public.family_members other
             WHERE other.family_id = public.family_members.family_id
               AND other.user_id   = auth.uid()
        )
    );

DROP POLICY IF EXISTS family_members_insert ON public.family_members;
CREATE POLICY family_members_insert ON public.family_members
    FOR INSERT TO authenticated
    WITH CHECK (
        EXISTS (
            SELECT 1 FROM public.family_groups fg
             WHERE fg.id = family_id
               AND fg.owner_id = auth.uid()
        )
    );

DROP POLICY IF EXISTS family_members_update ON public.family_members;
CREATE POLICY family_members_update ON public.family_members
    FOR UPDATE TO authenticated
    USING (
        EXISTS (
            SELECT 1 FROM public.family_groups fg
             WHERE fg.id = family_id
               AND fg.owner_id = auth.uid()
        )
    );

DROP POLICY IF EXISTS family_members_delete ON public.family_members;
CREATE POLICY family_members_delete ON public.family_members
    FOR DELETE TO authenticated
    USING (
        EXISTS (
            SELECT 1 FROM public.family_groups fg
             WHERE fg.id = family_id
               AND fg.owner_id = auth.uid()
        )
    );

COMMENT ON TABLE public.family_groups  IS 'One row per Volee family plan. Apple handles billing; we handle roster.';
COMMENT ON TABLE public.family_members IS 'Membership join: which auth.users belong to which family_group.';
COMMENT ON COLUMN public.family_groups.subscription_status IS 'Mocked active during beta. Phase 3 wires real Apple IAP receipt validation.';
