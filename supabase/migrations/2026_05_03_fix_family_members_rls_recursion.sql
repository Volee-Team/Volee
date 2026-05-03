-- Bug (Tara 2026-05-03): "infinite recursion detected in policy for relation family_members"
-- when opening Manage Family.
--
-- Root cause: the original family_members SELECT policy was self-referential —
-- it called EXISTS on family_members itself, which triggered the same policy
-- on the subquery, which recursed forever.
--   USING (
--     user_id = auth.uid()
--     OR EXISTS (SELECT 1 FROM family_members WHERE family_id = ... AND user_id = auth.uid())
--   )
--
-- Fix: extract the membership check into a SECURITY DEFINER function. SECURITY
-- DEFINER runs as the function owner (postgres) and bypasses RLS on the inner
-- query, so the recursion is broken at the function boundary while the *caller*
-- still goes through RLS for everything else.

CREATE OR REPLACE FUNCTION public.is_family_member(fid uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
      FROM public.family_members
     WHERE family_id = fid
       AND user_id   = auth.uid()
  );
$$;

COMMENT ON FUNCTION public.is_family_member(uuid) IS
  'SECURITY DEFINER membership check — used by family_groups + family_members RLS policies to avoid infinite recursion when checking "am I in this family?".';

DROP POLICY IF EXISTS family_members_select ON public.family_members;
CREATE POLICY family_members_select ON public.family_members
  FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR public.is_family_member(family_id)
  );

DROP POLICY IF EXISTS family_groups_select ON public.family_groups;
CREATE POLICY family_groups_select ON public.family_groups
  FOR SELECT TO authenticated
  USING (
    owner_id = auth.uid()
    OR public.is_family_member(id)
  );
