-- 2026_08_11_profiles_terms_accepted.sql
--
-- "Before You Play" was shown again after deleting and reinstalling the app,
-- even for an account that had already accepted. Reported by John, 2026-08-11.
--
-- ============================================================================
-- WHY
-- ============================================================================
-- Acceptance lived ONLY in UserDefaults, keyed per user:
--
--     UserDefaults.standard.set(true, forKey: "hasAgreedToTerms_<uuid>")
--
-- iOS deletes an app's UserDefaults with the app. The account still exists and
-- the session is restored from the keychain, so the user signs straight back
-- in — but the app has no memory of the acceptance and asks again.
--
-- It's the same story on a second device: accept on the iPhone, get asked
-- again on the iPad. Consent belongs to the ACCOUNT, so it has to live where
-- the account lives.
--
-- ============================================================================
-- THE BACKFILL IS THE IMPORTANT PART
-- ============================================================================
-- Adding the column NULL for everyone would re-prompt every existing user on
-- their next launch — turning a reinstall-only bug into one that hits all ~120
-- accounts at once. That's strictly worse than the bug being fixed.
--
-- Every existing profile got past the consent gate to exist at all, so its
-- owner HAS accepted; we simply never recorded when. Backfilling from
-- `created_at` records the closest honest approximation: the disclosures are
-- shown at account creation, so acceptance happened within moments of it.
--
-- A timestamp rather than a boolean, because this is a legal disclosure and
-- "did they accept" is a less useful question than "when, and against which
-- version of the text".

begin;

alter table public.profiles
    add column if not exists terms_accepted_at timestamptz;

comment on column public.profiles.terms_accepted_at is
    'When this account accepted the "Before You Play" disclosures. NULL means never. Lives on the profile, not UserDefaults, so it survives app deletion and follows the account across devices.';

-- See the note above: existing profiles could not exist without having
-- accepted, so this records that rather than asserting something new.
update public.profiles
   set terms_accepted_at = created_at
 where terms_accepted_at is null;

-- ---------------------------------------------------------------------------
-- Accepting
-- ---------------------------------------------------------------------------
-- An RPC rather than a client-side UPDATE for two reasons: the client can't
-- clear or backdate it, and `coalesce` makes it idempotent — the FIRST
-- acceptance is the one recorded, so re-running never rewrites history.

create or replace function public.accept_terms()
returns timestamptz
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller uuid := auth.uid();
    v_at     timestamptz;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;

    update public.profiles
       set terms_accepted_at = coalesce(terms_accepted_at, now())
     where id = v_caller
    returning terms_accepted_at into v_at;

    return v_at;
end;
$$;

comment on function public.accept_terms() is
    'Records acceptance of the "Before You Play" disclosures for the caller. Idempotent — the first acceptance is the one kept.';

revoke all on function public.accept_terms() from public, anon;
grant execute on function public.accept_terms() to authenticated;

commit;
