-- Server-side stash for the family owner's email + password so any
-- family member can silently switch into the owner's account from the
-- family picker without re-typing the parent's password.
--
-- Why this exists: the picker's kid → parent path needs the parent's
-- credentials to call supabase.auth.signIn() on the device. We already
-- stash them in the iOS Keychain on every parent sign-in, but Keychain
-- is per-device - if the parent created the family on Device A and the
-- kid is now using Device A but the parent never re-signed-in after
-- the Keychain stashing code shipped, the Keychain entry is empty.
-- Worse, if the kid uses Device B (parent never signed in there),
-- there's no way for the kid to silent-switch back.
--
-- Storing the creds in family_groups (RLS-protected so only family
-- members can read) gives any device a fallback when its Keychain is
-- empty. The existing family_groups_select policy already permits
-- family members to SELECT - no new RLS work needed.
--
-- Security note: owner_secret is the parent's plaintext password.
-- Equivalent threat model to family_members.session_secret (which is
-- already plaintext for kids). For a TRUSTED FAMILY context this is
-- acceptable - every family member with the parent's credential can
-- already do everything the parent can. If the kid's account is
-- compromised, the parent's credential is also compromised; the
-- family is the unit of trust.
--
-- Apply via Supabase Dashboard → SQL Editor (MCP runs read-only).

ALTER TABLE public.family_groups
    ADD COLUMN IF NOT EXISTS owner_email  text,
    ADD COLUMN IF NOT EXISTS owner_secret text;

COMMENT ON COLUMN public.family_groups.owner_email IS
  'Family owner''s email (auth.users.email). Used by the iOS family picker for kid → owner silent switch when the device''s Keychain doesn''t have the credential cached. Populated by AuthViewModel.signIn/signUp on the owner''s next sign-in after the stash code shipped.';

COMMENT ON COLUMN public.family_groups.owner_secret IS
  'Family owner''s plaintext password. Same threat model as family_members.session_secret (kid passwords are already stored plaintext for the same picker mechanism). Read-gated to family members via the existing family_groups_select policy.';
