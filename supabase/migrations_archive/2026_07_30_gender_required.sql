-- 2026_07_30_gender_required.sql
--
-- Makes profiles.gender REQUIRED FOR PLAYERS, and constrains it to the four
-- legal tokens.
--
-- WHY
-- ---
-- gender decides which ladder a player lands on, and with doubles it also
-- decides competitive team eligibility (REQ-T5: no mixed teams on either
-- ladder) and drives the Flex mixed-doubles auto-label (REQ-NF4). A missing
-- gender doesn't degrade gracefully -- it blocks registration outright, and
-- doubles_partner_eligible() fails closed on it by design.
--
-- Two defects are being closed:
--
--   1. OPTIONAL FOR PLAYERS. Legacy/seeded player rows can carry no gender.
--   2. UNCONSTRAINED. There has never been a CHECK on this column -- the legal
--      vocabulary lived only in a comment in supabase/schema/profiles.sql.
--      Nothing at the DB level stopped a typo ('mens', 'Male', '') being
--      written, and the ladder-gender comparison is an exact string match.
--
-- The matching app-side change (OnboardingView) removes the silent default:
-- genderLadder/adultGender now start nil and Continue stays disabled until the
-- player explicitly picks. They previously defaulted to "Boys"/"Mens", so
-- tapping straight through wrote a *guessed* gender -- worse than NULL,
-- because it looks like real data.
--
--
-- ⚠️  WHY THIS IS **NOT** A PLAIN `SET NOT NULL`
-- ------------------------------------------------------------------------
-- Managing parents legitimately have NO gender. They are account managers,
-- not players: ContentView.finalizeFamily() creates their profile row without
-- a gender, and setManagingParent() then explicitly NULLs out tier and ntrp
-- ("null out tennis identity"). They never see OnboardingView or
-- ProfileSetupView, so there is no screen on which they could supply one.
--
-- `ALTER COLUMN gender SET NOT NULL` would therefore break EVERY family
-- signup that includes a non-playing parent -- a core, live flow.
--
-- So the rule is conditional: a row must have a valid gender UNLESS it is a
-- managing parent. That is exactly the same carve-out the existing bracket
-- helpers already make (see same_bracket_as_me, nearby_players, the messaging
-- gate -- all of which special-case COALESCE(is_managing_parent,false)).
--
--
-- ⚠️  THIS MIGRATION IS SELF-GUARDING. READ BEFORE APPLYING.
-- ------------------------------------------------------------------------
-- It was written without live DB access, so the number of existing player
-- rows with a missing/invalid gender is UNKNOWN. Rather than assume zero,
-- step 1 counts them and ABORTS the whole transaction with exact figures if
-- any exist. Applying this blind is safe: it either succeeds cleanly, or it
-- fails loudly and changes nothing.
--
-- If it aborts, DO NOT force it through by backfilling a guess. Gender cannot
-- be inferred, and writing the wrong one puts a player -- possibly a minor --
-- on the wrong ladder. Those users need a way to set it themselves, which
-- does not exist today: in-app gender editing was removed in ebd8fd8 because
-- saving a profile was corrupting adults into juniors. Ship a targeted "pick
-- your ladder" repair prompt (gender-only write; must NOT touch
-- ntrp/tier/ntrp_source, which is what caused that bug), let it drain, then
-- re-run this.

begin;

-- ---------------------------------------------------------------------------
-- 1. Pre-flight. Abort with counts if any PLAYER row would violate the rule.
-- ---------------------------------------------------------------------------
do $$
declare
    null_count    bigint;
    invalid_count bigint;
    invalid_vals  text;
begin
    select count(*) into null_count
      from public.profiles
     where coalesce(is_managing_parent, false) = false
       and gender is null;

    select count(*), coalesce(string_agg(distinct quote_literal(gender), ', '), '')
      into invalid_count, invalid_vals
      from public.profiles
     where coalesce(is_managing_parent, false) = false
       and gender is not null
       and gender not in ('Mens', 'Womens', 'Boys', 'Girls');

    if null_count > 0 or invalid_count > 0 then
        raise exception
            E'Cannot require profiles.gender yet.\n'
            '  % player profile(s) have NO gender.\n'
            '  % player profile(s) have an INVALID gender (values: %).\n'
            '(Managing parents are excluded from both counts — they have no '
            'tennis identity by design.)\n'
            'Nothing was changed. Gender cannot be safely guessed — give these '
            'users a way to set it themselves first. See this migration''s header.',
            null_count, invalid_count,
            coalesce(nullif(invalid_vals, ''), 'none');
    end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- 2. The constraint.
-- ---------------------------------------------------------------------------
-- Managing parents may have a NULL gender. Everyone else must have one of the
-- four legal tokens.
--
-- This deliberately does NOT enforce which pair goes with which bracket
-- ('Mens'/'Womens' for adults, 'Boys'/'Girls' for juniors): profiles change
-- bracket over time as a junior turns 18, and coupling the two here would turn
-- that birthday into a constraint violation. Bracket/gender consistency is
-- enforced where it actually matters -- on doubles_ladders (see
-- 2026_07_30_doubles_foundation.sql) and inside doubles_partner_eligible().

alter table public.profiles
    drop constraint if exists profiles_gender_required_for_players;

alter table public.profiles
    add constraint profiles_gender_required_for_players
    check (
        coalesce(is_managing_parent, false) = true
        or gender in ('Mens', 'Womens', 'Boys', 'Girls')
    );

comment on column public.profiles.gender is
    'REQUIRED for players, NULL only for managing parents (no tennis identity). ''Mens''/''Womens'' (adults) | ''Boys''/''Girls'' (juniors). Selects the ladder and gates competitive doubles eligibility (REQ-T5). Set explicitly at onboarding — never defaulted.';

commit;
