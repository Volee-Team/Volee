-- Security audit 2026-11-18: profiles self-writable classification + rating.
--
-- Live "update own profile" policies let a user rewrite every column of their
-- own row. The 18+/U18 wall (profile_is_minor) and the ladder trust
-- date_of_birth / tier / ntrp / rating, so an adult could set a junior DOB to
-- read junior profiles, or set their own rating.
--
-- When the change comes straight from a client (current_user is
-- authenticated/anon), this trigger quietly keeps the stored value instead of
-- raising, because the app's profile save re-sends rating/DOB it loaded earlier
-- (possibly stale) and must keep working:
--   * date_of_birth: fixed once set. A first-time DOB on an already-onboarded
--     profile may not move it across the 18 line.
--   * rating, rating_deviation, rating_volatility, no_show_count: fixed once
--     the profile is onboarded (tier or ntrp set). Onboarding can still seed them.
--   * tier/ntrp/is_managing_parent: may change (the app updates tier after
--     matches), except a change that would flip a DOB-less profile's bracket.
-- SECURITY DEFINER paths (score RPCs, rate_myself, admin_*, cron) run as the
-- function owner and service_role is not restricted, so they are unaffected.

begin;

create or replace function public.profiles_protect_client_fields()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
    v_onboarded boolean := old.tier is not null or old.ntrp is not null;
begin
    if current_user not in ('authenticated', 'anon') then
        return new;
    end if;

    -- Birth date: immutable once set; first set may not cross the bracket line.
    if old.date_of_birth is not null then
        new.date_of_birth := old.date_of_birth;
    elsif new.date_of_birth is not null and v_onboarded
          and public.profile_is_minor(new.date_of_birth, new.tier, new.ntrp, new.is_managing_parent)
              is distinct from
              public.profile_is_minor(old.date_of_birth, old.tier, old.ntrp, old.is_managing_parent) then
        new.date_of_birth := old.date_of_birth;
    end if;

    -- DOB-less profiles: tier/ntrp/managing edits may not flip the bracket.
    if new.date_of_birth is null and v_onboarded
       and public.profile_is_minor(null, new.tier, new.ntrp, new.is_managing_parent)
           is distinct from
           public.profile_is_minor(null, old.tier, old.ntrp, old.is_managing_parent) then
        new.tier := old.tier;
        new.ntrp := old.ntrp;
        new.is_managing_parent := old.is_managing_parent;
    end if;

    -- Ratings and moderation counters are server-owned after onboarding.
    if v_onboarded then
        new.rating            := old.rating;
        new.rating_deviation  := old.rating_deviation;
        new.rating_volatility := old.rating_volatility;
        new.no_show_count     := old.no_show_count;
    end if;

    return new;
end;
$$;

drop trigger if exists profiles_protect_client_fields_trg on public.profiles;
create trigger profiles_protect_client_fields_trg
    before update on public.profiles
    for each row execute function public.profiles_protect_client_fields();

commit;
