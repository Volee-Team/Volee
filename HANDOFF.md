# Handoff (2026-12-04)

Context that isn't in the code or CLAUDE.md. Items marked *(guess)* are unverified.

## What and for whom
Volee is an iOS app ("Volee Tennis") for local tennis ladders, with singles, doubles, Flex play and family accounts for juniors. Since 2026-11-10 it is owned by **Volee LLC** (Apple team `FBJXDTHTN4`, bundle `com.John-Dsouza.volee`). John builds it; Tara decides product and policy.

## Decisions and why
- **Active branch is `37-doubles`; `main` is about 124 commits behind** (last updated 2026-06-16). Merging it into `main` is an open question.
- **Billing is off** (`Subscription.subscriptionsRequired = false`) because the paywall cost about 75% of signups. The StoreKit code is kept for later.
- Doubles decisions from 2026-09-30, don't re-ask: a kid becomes an adult at season end; a sandbagger flag is an admin alert only; players pick Men's or Women's; players can't leave a team after the edit window; 0-0 teams rank above winless teams.
- **Seasons and admin** run from the static admin site (`Volee-Team/volee-admin`, GitHub Pages), using `admin_*` RPCs gated by `app_is_admin()`.

## Work in progress
- **1.5.1 (8)** was submitted for App Store review on 2026-11-18 with manual release. As the first LLC build, it signs every user out once (Keychain access is per team). Release it when someone can watch for sign-in issues.
- The 2026-11-18 security audit is fully fixed and live: 17 commits of `2026_11_18_*` migrations plus edge-function deploys. The full report is on John's Mac only, under `~/security-audit-skill/Volee/run-1/`.

## Known bugs and open items
- `invite_code` is still a readable column on `profiles`. Claims are limited to new accounts; move the code to a private table.
- `app_settings.kid_age_alerts` is still **off**.
- The real doubles season isn't launched yet: testers are on an unmanaged "Fall 2026".
- The live privacy policy (a Notion page) needs the text from `docs/legal/privacy-policy.md`.
- Re-add TestFlight testers: they were removed in the LLC transfer.
- `supabase/schema/` is an April snapshot. Some live policies aren't in the repo, so the live database is the source of truth.
- The W-9 classification wasn't confirmed with Tara *(member count unverified)*.

## Parked and why
- Doubles rating override (REQ-X4): advised against, and John hasn't asked for it.
- Moving the admin site to a custom domain (`admin.voleeapp.com`): optional.
- Some Flex players have no time zone saved, so their alerts default to America/New_York *(fine until players outside the Eastern time zone join)*.

## From John's local notes (not elsewhere in the repo)
- Password and reset emails go through Google Workspace SMTP (`team@voleeapp.com`, 30 per hour). Reset codes are 6 digits.
- UI tests: use `-parallel-testing-enabled NO`, and erase the simulator first, because the Keychain session survives uninstall. Live auth rate-limits back-to-back sign-ins.
- Test accounts are `*@volee.test`, none of them admins (removed 2026-11-18). Their shared password was rotated 2026-12-04 and lives only in `tests/.test_password` (gitignored, on John's Mac). Cloud threads can't sign in as test users.
- `.codex/` and `.mcp.json` hold tokens and are gitignored.
