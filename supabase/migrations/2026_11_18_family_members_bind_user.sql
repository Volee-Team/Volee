-- Security audit 2026-11-18, finding 1 (critical):
-- supabase/family/family_members_insert-unbound-user_id
--
-- family_members_insert only checked that the caller owns the family, not
-- WHO was being added. Any user could create a family, insert a stranger's
-- user_id, and then family_switch (session takeover), family_transfer
-- (email rewrite) or delete_account (account deletion) would treat the
-- stranger as a real family member.
--
-- Clients only ever insert their own owner row (FamilyRepository
-- createFamily / ensureOwnerMember). Kids are created by the service-role
-- create_family_kid function, which bypasses RLS. Clients never UPDATE
-- family_members, so the UPDATE policy (which also let role parent->kid
-- slip past the INSERT-only age guard) is dropped.

begin;

drop policy if exists family_members_insert on public.family_members;
create policy family_members_insert on public.family_members
    for insert to authenticated
    with check (
        user_id = auth.uid()
        and role = 'owner'
        and exists (
            select 1 from public.family_groups fg
             where fg.id = family_id
               and fg.owner_id = auth.uid()
        )
    );

drop policy if exists family_members_update on public.family_members;

-- Belt and braces: the kid age guard also runs on role/user_id changes
-- (service-role or definer code paths).
drop trigger if exists family_members_kid_age_guard_trg on public.family_members;
create trigger family_members_kid_age_guard_trg
    before insert or update of role, user_id on public.family_members
    for each row execute function public.family_members_kid_age_guard();

commit;
