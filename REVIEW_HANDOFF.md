# Volee — App Store Review Handoff (for John)

_Branch: `30-final-week-for-real`. Written 2026-06-07 by Alex (with Claude). Read this top to bottom before touching the submission._

---

## ⚠️ FIRST: read the latest rejection
Build 10 was **rejected again** on the most recent submission. **I do not have the text of that latest rejection** — read it in **App Store Connect → Distribution → App Review →** the message thread (Resolution Center). The exact guideline drives what to do next. Everything below is the state going into that rejection.

## TL;DR
- The whole saga traces to **one root cause + its UI symptom**: the StoreKit webhook was dead (returning 401), so subscription status never updated server-side, **and** the client UI didn't refresh after a purchase.
- **All fixes are committed on `30-final-week-for-real`** (table below) and the **webhook is fixed live** on Supabase.
- **Demo accounts** for review are set up in Supabase (below).
- Build 10 already contains all the code fixes. Cut any new build from this branch.

## The review cycle so far
- **Build 8** — Rejected **2.1(a) Performance / App Completeness**: "still shows 'Subscription Expired' after a successful purchase." The UI didn't observe subscription state, so the expired banner/screen didn't refresh after buying.
- **Build 9** — Rejected **2.1 Information Needed**: Apple needed a demo account with an **expired** subscription to test the purchase flow. The account in ASC Sign-In was *active*, so they couldn't reach the expired→purchase flow.
- **Build 10** — Submitted with all fixes + an expired demo account. **Rejected again — reason unknown to me; read the Resolution Center.**

## Fixes committed (branch `30-final-week-for-real`)
| Commit | What |
|---|---|
| `e9b7d21` | HomeView expired banner now observes `SubscriptionManager` + checks local entitlement first (`Subscription.isActiveSync`) → clears immediately on purchase. |
| `bb578ec` | `FamilyManagementView` (Settings → Family Plan): status line + "Renew" card respect local entitlement, not just raw server status. The resubscribe path lands here, so it had the same bug. |
| `e28387a` | **Webhook root-cause fix**: `supabase/config.toml` pins `verify_jwt=false` + a CLAUDE.md warning. |
| `ebd8fd8` | Removed in-app gender change (`EditProfileView`) + fixed the profile-save corruption (below). |

## 🔌 The webhook — most important infra fact
`supabase/functions/storekit_notifications` was deployed with **`verify_jwt=true`**. Apple's App Store Server Notifications carry **no** Supabase JWT, so the gateway returned **401 on every Apple call** — `family_groups.subscription_status` never updated. This is the deep root cause behind the whole loop and the manual SQL state-patching.

- **Fixed:** redeployed with **`verify_jwt=false`** (now **version 4** on Supabase project `nkkgpoohmndngvivttdc`). Pinned in `supabase/config.toml`.
- **Verified working:** a synthetic `SUBSCRIBED` notification flips a family active end-to-end; real queued Apple renewals began processing the instant it was opened.
- **Probe after ANY redeploy:**
  `curl -i -X POST https://nkkgpoohmndngvivttdc.supabase.co/functions/v1/storekit_notifications -d '{}'`
  → must return **400** (function ran), **not 401** (gateway blocked).
- Self-auths via bundle check; `ACCEPTED_BUNDLE_IDS = {com.John-Dsouza.volee}` (matches the App Store bundle id).
- **DO NOT redeploy this function with the default `verify_jwt=true`** — it silently breaks all subscriptions again.

## 🐛 Gender / ladder corruption (fixed in `ebd8fd8`)
Symptom: changing a user's gender in Edit Profile flipped **adults into juniors** ("Boys Green", empty ladder, Boys/Girls selector). This silently re-broke the demo account several times.

Real cause (not gender): `ProfileRepository.upsertMyProfile` decides adult-vs-junior from its `ntrpSource` arg (`isAdult = ntrpSource != nil`). `EditProfileView.save()` passed `currentProfile.ntrp_source`, which is **nil on seeded/legacy adult rows** → `isAdult=false` → **ntrp nulled + a junior tier stamped** → adult demoted.

Fixes applied:
- Removed the gender picker from `EditProfileView` (gender is onboarding-only for v1).
- `save()` derives adult-ness from `currentProfile.isAdult` (`ntrp != nil`) and passes gender through unchanged.
- DB: stamped `ntrp_source='self_rated'` on every adult row that was missing it.
- If you re-add gender editing later: fix `upsertMyProfile` to preserve `ntrp` regardless of the `ntrpSource` arg, and add a test.

## 👤 Demo accounts (Supabase — for App Review). Password for all: in App Store Connect → App Review Information (never in the repo)
- **`reviewer_expired@volee.app`** — Family plan, **EXPIRED**, owner, adult Mens 3.5, Atlanta. **THE account for ASC → App Review → Sign-In Information** (the expired→purchase test). Profile complete. **Must stay EXPIRED.**
- **`reviewer@volee.app`** (username `demoreviewer`, display name "John Doe") — also expired now, adult Mens 3.5. Backup / the account used for renew testing.
- **`playtest@volee.app`** (username `testplayer`) — fully-populated **standalone QA tester** (3 friends, 3 incoming friend requests, 4 past results = 3-1, 3 challenges to accept, 2 sent, 1 open + others nearby). Adult Mens 3.5, Atlanta. **Not a review account** — use it for manual testing instead of the demo accounts.
- **`appreview765@icloud.com`** is **Apple's own** account (the reviewer made it). Don't touch.

Re-expire a demo account if it flips active (a test purchase now flips it via the live webhook):
```sql
update public.family_groups fg set subscription_status='expired'
from auth.users u where u.id=fg.owner_id and u.email='reviewer_expired@volee.app';
```

## 🧪 Testing the purchase flow — sim gotcha
**Real StoreKit sandbox does NOT work reliably on the iOS Simulator** (it hangs after the iCloud prompt). Two working paths:
1. **Sim:** Edit Scheme → Run → Options → **StoreKit Configuration → `Volee.storekit`**, sign OUT of any sandbox account, run from Xcode. Local purchase completes instantly and exercises the real entitlement path. (This is currently SET in the shared scheme — set to **None** for real sandbox.)
2. **Real proof (what Apple runs):** TestFlight on a **physical iPad** + a Sandbox Apple ID.
- DEBUG only: `SubscriptionManager.purchase()` has a mock fallback that writes `subscription_status='active'` directly when no product resolves. Never fires in Release.

## Reviewer message (paste into ASC App Review Notes + the Resolution Center reply)
> Thank you for your patience across the prior review cycles.
>
> The demo account below is a Family plan in an **expired** state so you can review the full purchase/renewal flow:
>
> Username: reviewer_expired@volee.app
> Password: <from App Store Connect → App Review Information>
>
> 1. Sign in. The Home screen shows a "subscription ended" banner (read-only mode).
> 2. Go to Settings → Family Plan → Renew Subscription.
> 3. Complete the purchase. Access unlocks immediately and the "expired" state clears on both the Home and Family Plan screens, with no relaunch.
>
> This build also fixes the earlier issue where subscription state did not refresh after purchase. Verified on iPad (iPadOS 26).

## Runbook: fix → new build → resubmit (run this each cycle)

### 0. Read the latest rejection first
ASC → Distribution → App Review → the message thread. Get the exact guideline before changing anything.

### 1. Make the fix on the branch
- Work on `30-final-week-for-real` (or branch off it).
- Reproduce the reported failure BEFORE fixing (SQL probe / screenshot / log).
- Apply SQL via the Supabase MCP, never by hand.

### 2. Verify (a clean build is NOT proof)
- Swift logic → add/run an XCTest: `xcodebuild -project Volee.xcodeproj -scheme Volee -destination 'platform=iOS Simulator,name=iPhone 17' test`
- UI flow → run on the sim and screenshot the actual screens.
- SQL/RPC → call it via the Supabase MCP with realistic + boundary args.
- Purchase flow → real iPad + TestFlight + Sandbox Apple ID, OR the local `Volee.storekit` config on the sim (real sandbox hangs on the sim).

### 3. Bump the build number
Xcode → Volee target → General → Identity → **Build** = next integer (10 → 11). Version stays 1.3. Apple rejects a build number ≤ the last upload.

### 4. Archive
- Set the run destination to **"Any iOS Device (arm64)."** (Archive is greyed out if a simulator is selected — #1 gotcha.)
- Optional hygiene: Edit Scheme → Run → Options → StoreKit Configuration → **None** (Archive ignores it, but this restores real IAP for any from-Xcode run).
- **Product → Archive.** The Organizer opens.

### 5. Upload
- Organizer → select the archive → **Distribute App → App Store Connect → Upload** → keep defaults (upload symbols, automatic signing) → **Upload.**
- Export compliance / encryption prompt → standard HTTPS only → **No / exempt.**
- Wait for "Upload Successful."

### 6. Wait for processing (~10–30 min)
ASC → TestFlight tab → the build shows **"Processing."** You can't attach it to the version until it finishes.

### 7. Configure the version in ASC
- ASC → Apps → Volee → the **1.3** version.
- **App Review → Sign-In Information:** check "Sign-in required," enter **`reviewer_expired@volee.app` / `VoleeDemo2026!`**.
- **App Review Notes:** paste the reviewer message (above).
- **Build** section → select the new build.
- Confirm `reviewer_expired` is still **EXPIRED** in Supabase (re-expire SQL above if a test purchase flipped it).
- **Save.**

### 8. Submit
**App Review → Drafts → open the draft → Submit for Review.** ("Add for Review" only *stages* it; "Submit for Review" is the real send → status goes to "Waiting for Review.")

### 9. Request expedite (optional, sparingly)
https://developer.apple.com/contact/app-store/?topic=expedite — Account Holder/Admin/App Manager only; the submission must already be in the queue. Use a genuine, specific reason (critical IAP fix, launch-blocking). Over-requesting gets denied.

### Gotchas seen this cycle
- "Add for Review" ≠ submitted. The real send is "Submit for Review."
- Removing a version from a submission shows "Removed" — not a rejection, just un-submitted; re-add + submit.
- App Review Information (Sign-In, Notes) is editable **during** review — you can fix the demo login without a new build, and the Resolution Center reply reaches the reviewer directly.
- A pure "2.1 Information Needed" (just need the demo account) needs **no new binary** — reply + update Sign-In Information. **Code** changes DO need a new build.

## Build / submission notes
- Build number bumped to **10** (`project.pbxproj`).
- Bundle id: `com.John-Dsouza.volee` (each dev overrides via `Local.xcconfig`, gitignored).
- The shared scheme (`xcshareddata`) now carries a StoreKit Configuration — see testing note.

## Supabase / testing protocol
- Project ref: `nkkgpoohmndngvivttdc`. Apply SQL via the Supabase MCP (`apply_migration` / `execute_sql`).
- Follow the testing protocol in `CLAUDE.md`: a clean build is not proof. SQL/RPC → MCP probe; Swift logic → XCTest; UI flow → sim screenshot; bug fix → reproduce before fixing. No "works" claim without an artifact.
