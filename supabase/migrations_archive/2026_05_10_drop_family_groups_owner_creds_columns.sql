-- Drop the family_groups owner-credential columns added in
-- 2026_05_04_family_groups_owner_creds.sql. Replaced by the
-- `family_switch` edge function which mints passwordless magic-link
-- OTPs server-side - no plaintext passwords stored anywhere.
--
-- Rationale: the owner_email + owner_secret stash was a workaround for
-- the kid → parent silent switch (we needed the parent's password to
-- call auth.signIn from the kid's session). The magic-link approach
-- sidesteps the password entirely: the edge function checks family
-- membership server-side and uses auth.admin.generateLink to mint a
-- one-time sign-in token. No password ever leaves the parent's auth
-- record, no plaintext stored in the DB, fewer columns to keep secret.
--
-- See:
--   - supabase/functions/family_switch/index.ts (the new switch path)
--   - Volee/Data/FamilyRepository.swift → switchToFamilyMember
--   - Volee/Views/FamilyPickerView.swift → performMagicLinkSwitch

ALTER TABLE public.family_groups
    DROP COLUMN IF EXISTS owner_email,
    DROP COLUMN IF EXISTS owner_secret;
