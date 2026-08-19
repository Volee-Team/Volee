-- 2026_08_11_accept_terms_for_child.sql
--
-- Follow-on to 2026_08_11_profiles_terms_accepted.sql.
--
-- A parent creating a kid account accepts the disclosures on that child's
-- behalf — FamilyRepository already recorded it, but only in UserDefaults, so
-- it had exactly the reinstall problem being fixed. It couldn't call
-- accept_terms() either: that stamps auth.uid(), and the parent is the one
-- signed in, not the child.
--
-- The kid's profile is created by the `create_family_kid` EDGE FUNCTION, and
-- stamping it there would mean redeploying — which isn't wired up on this
-- project (send-push has never been deployed). A trigger on profiles insert
-- was the other option and is worse: it would stamp every new adult signup
-- too, quietly disabling the consent gate for the people it exists for.
--
-- So: an optional target on accept_terms, permitted only when the caller
-- genuinely manages that child in the same family group.

begin;

create or replace function public.accept_terms(p_for_user uuid default null)
returns timestamptz
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller uuid := auth.uid();
    v_target uuid;
    v_at     timestamptz;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;

    v_target := coalesce(p_for_user, v_caller);

    -- Accepting for someone else is only ever a parent doing it for a child
    -- in their own family. Anything else is refused rather than trusted.
    --
    -- family_members.role is 'owner' | 'kid' — not 'parent', which is what I
    -- assumed before checking the data.
    if v_target <> v_caller then
        if not exists (
            select 1
              from public.family_members parent
              join public.family_members child on child.family_id = parent.family_id
             where parent.user_id = v_caller
               and parent.role = 'owner'
               and child.user_id = v_target
               and child.role = 'kid'
        ) then
            raise exception 'You can only accept on behalf of a child in your own family.'
                using errcode = '42501';
        end if;
    end if;

    -- coalesce keeps the FIRST acceptance, so this is idempotent and never
    -- rewrites when someone actually agreed.
    update public.profiles
       set terms_accepted_at = coalesce(terms_accepted_at, now())
     where id = v_target
    returning terms_accepted_at into v_at;

    return v_at;
end;
$$;

comment on function public.accept_terms(uuid) is
    'Records acceptance of the "Before You Play" disclosures. Defaults to the caller; a parent may pass a child in their own family group, which is what the family signup flow does. Idempotent.';

-- The no-arg form is now ambiguous against the defaulted one.
drop function if exists public.accept_terms();

revoke all on function public.accept_terms(uuid) from public, anon;
grant execute on function public.accept_terms(uuid) to authenticated;

commit;
