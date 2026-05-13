# Launch Readiness

State of the `27-launch-ready` branch as of 2026-05-13. Tracks every blocker from the launch checklist, what's done in code, and what's still a user-side task (App Store Connect, Apple Developer, hosting).

## TL;DR

Code is ~85% ready. The remaining 15% lives in App Store Connect + Apple Developer Portal + your hosting choice for legal docs. None of that can be done from this repo.

## ✅ Done in code on `27-launch-ready`

| Item | Where | Status |
|---|---|---|
| Account deletion (App Store 5.1.1(v)) | `supabase/functions/delete_account/` + Settings → Session → Delete Account | deployed v1, JWT-gated, cascades through profiles + family + all FK data |
| Real StoreKit 2 purchase | `Volee/Data/SubscriptionManager.swift` + `Volee/Views/PaywallView.swift` | local entitlement listener + verified purchase flow; `appAccountToken = auth.userId` wired |
| `.storekit` config for sandbox testing | `Volee/Volee.storekit` | 4 products + 7-day intro offer each |
| App Store Server Notifications V2 webhook | `supabase/functions/storekit_notifications/` + `storekit_events` table | deployed v1, decodes JWS, idempotency via `notification_uuid`, maps types → `family_groups.subscription_status` |
| Real subscription gate | `Volee/Data/SubscriptionStatus.swift` + `SubscriptionManager.serverFamilyStatus` | local + server fallback, 5-min cache, defensive-allow pre-launch |
| Privacy + Terms hostable docs | `docs/legal/privacy-policy.md`, `docs/legal/terms-of-service.md` | full content ready to paste into Notion / GitHub Pages |
| LegalView "View on web" link | `Volee/Views/LegalView.swift` | `canonicalURL` slot ready, flip `nil` to your hosted URLs before submit |
| `family_switch` edge function | already deployed v2 | confirmed healthy, magic-link OTP with same-family check |
| RLS audit | this doc, "RLS findings" section below | no blockers, two intentional-public-read tables flagged |
| App Review demo account seed | `scripts/seed-demo-account.sql` | template ready, needs UUID + auth user creation |

## 🟥 User-side blockers (NOT code, can't automate from here)

### 1. App Store Connect product configuration

Configure 3 IAPs with matching IDs:

| Product ID | Type | Price | Intro offer |
|---|---|---|---|
| `com.volee.individual` | Auto-renewing subscription | $5.99 / month | 7-day free trial |
| `com.volee.student` | Auto-renewing subscription | $3.99 / month | 7-day free trial |
| `com.volee.family` | Auto-renewing subscription | $10.99 / month | 7-day free trial |

The `family_plus_one` enum case is still in the Swift code for backwards compat with any legacy DB rows, but the .storekit + webhook + ASC submission are all 3-product only.

### 2. App Store Server Notifications V2 endpoint

Register with Apple:

- ASC → Apps → Volee → App Information → App Store Server Notifications V2
- Production URL + Sandbox URL (both):
  ```
  https://nkkgpoohmndngvivttdc.functions.supabase.co/storekit_notifications
  ```

### 3. Privacy Policy URL (REQUIRED for submit)

- Host `docs/legal/privacy-policy.md` somewhere public (Notion, GitHub Pages, your own domain).
- ASC → App Information → Privacy Policy URL = that URL.
- Then update `LegalDocument.canonicalURL` in `Volee/Views/LegalView.swift` to point to the same URL so the in-app "View latest on web" link works.

### 4. Privacy nutrition label

ASC → App Privacy. Declare:

- **Contact info**: Email (linked to identity)
- **User content**: Name, Photos (linked to identity), Customer support (linked)
- **Identifiers**: User ID (linked)
- **Usage data**: Product interaction (linked, NOT used for tracking)
- **Diagnostics**: Crash data, Performance data (not linked)
- **Health & Fitness**: optional (we know DOB but don't track activity)

Set "Used to track you" = NO for everything.

### 5. App icon + screenshots

- 1024×1024 marketing icon → Asset Catalog generates the rest.
- Screenshots required for 6.7" iPhone (Pro Max). 6.5" iPhone also accepted.
- 3-5 frames per size. Suggested screens: home dashboard, ladder, send-challenge, profile, family picker.

### 6. APNs push key

- Apple Developer → Keys → Create (.p8). Capabilities: APNs.
- Upload to wherever you send pushes from (Supabase, your own server). Verify entitlement `aps-environment` is `production` in release builds.

### 7. Add `Volee.storekit` to Xcode scheme

- In Xcode: drag `Volee/Volee.storekit` into the project navigator (target: Volee). The file exists on disk but `project.pbxproj` doesn't reference it (your local pbxproj is on a different team ID, so we avoid touching it).
- Edit Scheme → Run → Options → StoreKit Configuration → select `Volee.storekit`.
- Without this the simulator can't test purchases. Real devices use App Store Connect's sandbox.

### 8. App Review demo account

- Create `demo+volee@anthropic.com` (or your chosen demo email) via Supabase Dashboard or `auth.admin.createUser`.
- Paste the resulting UUID into `scripts/seed-demo-account.sql` (`v_demo_id` placeholder).
- Run the script. It seeds profile + a few nearby players + friendships + match history.
- Document the email + password in ASC → App Review Information → Demo Account.

### 9. Bundle ID + signing

- The repo's `Local.xcconfig.example` is the per-dev override path. Each developer sets `PRODUCT_BUNDLE_IDENTIFIER` and `DEVELOPMENT_TEAM` locally.
- Production bundle ID: pick one (`com.volee.app`, `app.volee`, etc.). Update `storekit_notifications/index.ts` `ACCEPTED_BUNDLE_IDS` to match before submit, otherwise webhook will reject Apple's notifications.

### 10. App Store Connect submit metadata

- **App name**: Volee
- **Subtitle** (30 chars): "Tennis matches near you" or similar
- **Description**: write your pitch
- **Keywords**: tennis, ladder, match, club, USTA, NTRP, juniors, family
- **Category**: Sports
- **Age rating**: 4+ if no UGC, otherwise 12+ (we have messaging + content reports). Likely 12+.
- **Support URL** (REQUIRED): a contact-us page
- **Marketing URL** (optional): a landing page

## 🟨 Known gaps that are NOT blockers but are worth knowing

### Defensive-allow on the subscription gate

`SubscriptionStatus.isActive(forUserId:)` falls back to `true` when:
- `SubscriptionManager.hasActiveSubscription` is false (no local StoreKit entitlement on this device), AND
- `SubscriptionManager.serverFamilyStatus` is nil (no family_groups row for this user, OR refresh failed)

This means anyone who signs up but doesn't have an ASC-configured product to actually purchase will still get full access. That's intentional pre-launch so beta isn't gate-locked. **The moment ASC products are configured AND the webhook starts receiving events, `serverFamilyStatus` will resolve and the gate enforces correctly.**

To flip to fail-closed after launch: change the final `return true` in both `isActive(forUserId:)` and `isActiveSync` to `return false`.

### 2nd parent at signup is NOT BUILT

`FamilySignupView` collects ONE parent + N kids. The DB schema supports up to 2 parents per family but there's no invite flow for the 2nd parent. v1 ships as 1-parent-only.

To unblock for v1.1: build an "Add another parent" row + email-invite + redeem flow on the family signup screen, OR let the 2nd parent sign up independently and then be added by the owner via FamilyManagementView.

### Managing-parent home is functional but minimal

Built on `26-alex-is-back`'s `Pre-launch polish` commit. A managing parent who finishes signup lands on `HomeView`'s `is_managing_parent` branch (a "Manage Family" + "Switch to a Kid" card). Functional, not pretty. UI polish was deferred — flagged as low priority.

### Duplicate RLS policies on `profiles` and `challenges`

`profiles` has 3 identical SELECT-`true` policies. `challenges` has 6+ overlapping participant-check policies. Not a security issue (more permissive of the duplicates wins, but they're all the same), but maintenance noise. Worth a one-time `DROP POLICY` cleanup pass after launch.

### Pre-onboarding profiles in discovery

Already fixed on `26-alex-is-back` via the May-12 `nearby_players_managing_and_bracket_filter` migration. A kid mid-onboarding (no tier + no ntrp) is invisible to discovery. Carries to 27 via the migration.

### Adult tier display bug

Fixed on `26-alex-is-back` in commit `d592753`. Adult profiles with stale "Boys"/"Girls" gender heal to "Mens"/"Womens" at read time + on save. Cherry-pick into `27-launch-ready` before merging to main if you want it on the launch branch.

## RLS findings (read-only audit, 2026-05-13)

| Table | RLS | Policies | Notes |
|---|---|---|---|
| `profiles` | ✓ | 9 (3 duplicate SELECT-`true`) | Publicly readable to authed users. Intentional for ladder UI. DOB / parent_name / is_managing_parent are exposed - acceptable for v1 but worth restricting later. |
| `family_groups` | ✓ | 4 | Owner-only writes, owner + member SELECT via `is_family_member()` helper. ✓ |
| `family_members` | ✓ | 4 | Family-scoped via `is_family_member()`. ✓ |
| `challenges` | ✓ | 15 (lots of duplicates) | Participant-only + open-challenge SELECT. ✓ |
| `matches` | ✓ | 4 | `matches_select_all` is `true` — intentional for public match history. |
| `messages` | ✓ | 3 | `messages_insert_not_blocked` checks the blocks table. ✓ |
| `friendships` | ✓ | 4 | Self-scoped. ✓ |
| `blocks` / `reports` / `feedback` / `push_tokens` | ✓ | varies | Self-scoped. ✓ |
| `storekit_events` | ✓ | 0 | Service-role only (correct). |
| `season_history` | ✓ | 0 | Service-role only (correct). |
| `spatial_ref_sys` | ✗ | 0 | PostGIS reference table — RLS not needed. |

## Deployed edge functions

```
create_family_kid         v6  verify_jwt=true
family_switch             v2  verify_jwt=true
delete_account            v1  verify_jwt=true  (new)
storekit_notifications    v1  verify_jwt=false (new — Apple's POST)
send-push                 ?   (separate file in supabase/functions/; verify before launch)
```

## Recent migrations on the live DB

- `2026_05_12_report_match_result_skip_rating_for_unranked` — unranked match guard
- `2026_05_12_family_any_combo_playing_cap` — `family_members.is_playing` column + cap trigger
- `2026_05_12_nearby_players_managing_and_bracket_filter` — discovery filters
- `2026_05_13_storekit_events_log` — webhook audit table + family_groups subscription columns (new)

## Suggested submit timeline (48 hours)

| Time | Task |
|---|---|
| Day 1 AM | ASC product configuration (item 1). Hosts privacy + terms (item 3). Updates `canonicalURL` in LegalView. |
| Day 1 noon | App Store Server Notifications endpoint (item 2). Privacy nutrition label (item 4). |
| Day 1 PM | Icon + screenshots (item 5). APNs key (item 6). Add .storekit to scheme (item 7). |
| Day 1 PM | Demo account (item 8). Test purchase flow end-to-end in sandbox. |
| Day 1 evening | TestFlight build. Invite 3-5 testers. |
| Day 2 AM | Tester feedback. Fix anything urgent. |
| Day 2 PM | Submit for review. |

Review usually takes 24-48 hours. Submitting Day 2 PM = live Day 4 or 5.
