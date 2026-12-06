-- Security audit 2026-11-18 (low): matches_select_all-cross-bracket-read
--
-- matches_select_all was USING (true), so adults could read juniors' match
-- history and self-logged notes, breaking the 18+/U18 wall that
-- profiles_select_scoped enforces. Rows are now visible to participants and
-- to callers in the same bracket as every player on the row (or sharing a
-- family). Same-bracket match history on profile pages keeps working.

begin;

drop policy if exists matches_select_all on public.matches;
drop policy if exists matches_select_scoped on public.matches;
create policy matches_select_scoped on public.matches
    for select to authenticated
    using (
        auth.uid() in (p1, p2, reported_by)
        or (
            (p1 is null or public.same_bracket_as_me(p1) or public.shares_family_with_me(p1))
            and (p2 is null or public.same_bracket_as_me(p2) or public.shares_family_with_me(p2))
        )
    );

commit;
