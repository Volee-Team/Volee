# Volee - Project Context

iOS native app (Swift / SwiftUI). Backend is Supabase (Postgres + Auth + Storage + Realtime + RPC). Image loading via Kingfisher.

## Start here (every thread)

**Read `HANDOFF.md` first.** Active branch: `main` (the only working branch).

### Commands
| Task | Command | Touches production? |
|---|---|---|
| Build (dev) | `xcodebuild -project Volee.xcodeproj -scheme Volee -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build` | No |
| Unit tests | same with `test -only-testing:VoleeTests -parallel-testing-enabled NO` | No |
| UI tests (`VoleeUITests`) | `TEST_RUNNER_VOLEE_TEST_PASSWORD="$(cat tests/.test_password)"` + the same command with `test`; erase the simulator first (Mac only) | **Yes**: sign in to the live project with test accounts |
| UI tests in CI | `.github/workflows/ui-tests.yml` on PRs touching the app, tests or DB: Supabase CLI native runtime (no Docker) on a macOS runner, seeded from `supabase/seed.sql`; app pointed at it via `VOLEE_SUPABASE_URL/KEY` (DEBUG only, `XCUIApplication.volee()`); production blocked in `/etc/hosts` | No |
| Lint / typecheck | No Swift linter. Typecheck = a Swift build; edge functions: `deno check` and `deno lint` (see `.github/workflows/checks.yml`) | No |
| CI | GitHub Actions `checks` on every PR and push to `main`. Linux job `static`: secret scan, migration rules (`scripts/ci/`), edge function check/lint. macOS job `ios` (`VoleeTests`, unsigned Release build) runs only when `Volee*/` or the Xcode project changed, because macOS minutes cost about 10x | No |
| Local merge gate | `.claude/hooks/gate.py` (PreToolUse on Bash) refuses pushes to `main`, force pushes, and PR merges while any check is not green. Tests: `bash .claude/hooks/test_gate.sh` | No |
| SQL regression probes | `supabase db query --linked -f tests/sql/<probe>.sql` (read-only by convention) | Reads production |
| Production smoke test | `bash scripts/smoke/prod-smoke.sh` (nightly in `.github/workflows/prod-smoke.yml`; known exceptions in `scripts/smoke/allow.txt`; regenerate `targets.txt` with `scripts/smoke/gen-targets.py` from a schema dump). GET only, so it tests reads, not anon writes | Reads production, signed out |
| Flow scripts | `python3 tests/flows/*.py` | **Yes**: writes live data as test accounts |
| Migrations | add `supabase/migrations/YYYYMMDDHHMMSS_name.sql` (UTC time, lowercase name; CI refuses the old `YYYY_MM_DD_` form and any edit to a committed migration), then, once the PR has merged, `supabase db query --linked -f <file>` (the gate refuses a file `origin/main` doesn't have) | **Yes** |
| Seeds | `supabase/seed/*.sql`, `scripts/seed-*.sql` | **Yes**: if run with `--linked` |
| Edge function deploy | `supabase functions deploy <name>` from merged code (respects `supabase/config.toml`; the gate refuses a folder that differs from `origin/main`) | **Yes** |
| App release | Xcode archive, then export/upload to App Store Connect (team `FBJXDTHTN4`) | **Yes** |

There is no separate staging project: the linked Supabase project is production.

### Secrets: never open, print or commit
`.mcp.json`, `.codex/`, `Local.xcconfig`, `tests/.test_password`, and the Supabase function secrets (Dashboard → Edge Functions → Secrets: Apple keys, `PUSH_SHARED_SECRET`). The publishable/anon key in `Volee/SupabaseClient.swift` is public by design. The Supabase CLI token lives in the macOS Keychain.

### How changes ship (John 2026-12-05)
- Every change goes through a PR. Never push straight to `main`. Never force-push.
- Never ask John to review or merge PRs. Before merging any substantial PR, run an independent code review with a fresh agent that didn't write the code, then fix what it finds.
- Every fix comes with a test that would have caught the bug.
- Merge yourself once the `checks` workflow is green and the review is clean, then confirm the production deploy succeeded. Merging to `main` deploys nothing by itself in this repo, so confirm the `checks` run on `main` passed; app releases and Supabase deploys are separate steps (below).
- Routine steps don't need John's OK: reseeding demo data, rerunning checks, rebasing.
- Only ask John about product decisions, real user data, irreversible changes, security risks, or money.

### Ask John first
- Any write to production: migrations, `supabase db query --linked` that changes data, seeds, `tests/flows/*`, function deploys, secrets, auth settings. (Production is real user data; there is no staging.)
- App Store Connect / TestFlight uploads and releases.
- Product or policy decisions (Tara decides those): pricing, age rules, copy shown to users, what minors can see.

### Working rules (2026-12-09; see `docs/decisions/0001-agent-working-rules.md`)
Several Claude threads work on this repo at once and none can read another's chat. The repo and the open PRs are the only shared state.
- **Session start** (`.claude/hooks/session-start.sh`) prints the branch, uncommitted files and every open PR with its files. If you edit a file in another open PR, keep the edit small, don't renumber or reorder shared lists, and say so in your reply.
- **Sequence numbers** (migration timestamps, decision numbers) are taken right before committing, from the next free value on `origin/main`, never when you start.
- **Production runs only what `main` has.** Apply a migration or deploy a function only after its PR merged. `.claude/hooks/gate.py` refuses `supabase db query --linked -f supabase/migrations/X.sql` and `supabase functions deploy` while the file or folder differs from `origin/main`. Emergency override: prefix `VOLEE_ALLOW_UNMERGED=1`, then merge that PR the same day. Never `supabase db push` (production's migration history lacks the baseline); the gate refuses it.
- **Review agents.** Before merging anything touching money, privileges, auth, production data or the age-bracket rule, run `.claude/agents/deep-reviewer.md`. Every migration also gets `.claude/agents/sql-auditor.md` before it is applied. Give them the code, not your conclusion. Reviewers get no database.
- **A claim comes with its proof** in the same message: the command and its output ("Executed 23 tests, with 0 failures"), not "tests pass". A summary after context compaction is a claim too: re-check it against `git log` and the repo.
- **Tests come from the rule, not the code.** Work out expected values by hand from CLAUDE.md or the spec. Then prove the test can fail: put the bug back, watch the predicted rows go red, restore. Break one thing at a time.
- **Assert the outcome, not the error.** A write blocked by RLS can affect zero rows and raise nothing. Where a privilege boundary exists, write a test that tries to cross it.
- **SQL defaults are open.** New tables and views in `public` still give `authenticated` SELECT, INSERT, UPDATE and DELETE by default, plus ALL on sequences and EXECUTE on functions (only `anon`, PUBLIC execute and truncate/references/trigger were closed, in `20261206214500_close_signed_out_grants.sql`). Revoke from `anon, authenticated` first, then grant only what is needed. A privilege column (`role`, `is_admin`, owner ids, `subscription_status`) is never writable by the role it empowers.
- **State changes are conditional**: `update ... where status = '<expected>' returning ...`; zero rows means someone got there first. Archive with a status column instead of deleting. Store the source fact (birthday, not age).
- **CI actions are pinned to a commit SHA** (`scripts/ci/check-pinned-actions.sh` enforces it). New packages: releases at least two weeks old.
- **Decisions** go in `docs/decisions/NNNN-slug.md`: what was chosen, why, what was rejected, how we'd know we were wrong. A decision that lives only in chat gets made again, differently.
- **When something goes wrong, build the mechanism** that would have caught it (a test, a hook, a CI check) in the same session, and update this file when a rule is earned.

---

## ⚠️ Testing & Verification Protocol - READ FIRST

**A clean build is not proof a feature works.** Compiling Swift just means the syntax is right; it tells you nothing about user-visible behavior. Before claiming any task is done, produce one of the artifacts below for it. No artifact = the work isn't finished.

### Required artifacts by change type

* **SQL / RPC changes** - call the function via `mcp__supabase__execute_sql` with realistic args **and the boundary cases the user would hit** (start of window, end of window, empty input, the exact data from the bug report). Show the result. Apply migrations only after John says yes (see "Ask John first"). Drop a permanent regression probe in `tests/sql/` so the same check runs in future audits.
* **Pure Swift logic** - add an XCTest in `VoleeTests/`. Run with `xcodebuild -project Volee.xcodeproj -scheme Volee -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test`. Test target uses synchronized groups; new files in `VoleeTests/` auto-compile. Tests are fast (sub-second) - there's no excuse not to write one when you change a model, helper, or extension.
* **UI flow changes** - build → install on the booted simulator (`iPhone 17 Pro` is what's currently booted; `iPhone 17` is also installed) → launch → `xcrun simctl io <UDID> screenshot /tmp/volee-shots/<name>.png` → read the PNG back and visually verify. For multi-step flows, screenshot each step.
* **Data model changes** - `SELECT` from the live DB after the change to confirm the column shape and existing rows still decode. Add a Profile-decoding test in `VoleeTests/SmokeTests.swift` for any new column.
* **Permission / cross-user changes** - test from BOTH sides via two simulator instances or two auth tokens. Don't assume symmetry.
* **Bug-report fixes** - reproduce the exact failure mode the tester reported BEFORE writing the fix. After fixing, exercise that same path again. If you can't reproduce it, ask the user for clarification - don't guess.

### Test infrastructure

* **`VoleeTests/`** - Xcode unit-test target. Currently covers Profile decoding (catches the date_of_birth regression that broke the home screen), `Profile.ladderSorted()` ordering, `Challenge.cardTint` color mapping, and age helpers. Run via `xcodebuild test`.
* **`tests/sql/`** - SQL regression probes. One `.sql` per bug or RPC behavior. Run via `mcp__supabase__execute_sql`. See `tests/sql/README.md` for the convention.
* **`/tmp/volee-shots/`** - scratch dir for screenshots taken during verification. Not committed.

### Edge cases to always probe

When validating a feature, deliberately try the things a tester will do that you didn't think of:

* Boundary values - start of window, end of window, exact equality, empty string, zero, max.
* Time zones - both client and server local time, DST transitions if relevant.
* Sub-second / float precision - JSON round-trips can drift; never use strict `<` / `>` on user-pickable timestamps without slack.
* Already-acted-on state - accepting a declined challenge, declining an accepted one, scoring twice, etc.
* Cross-account state - what does the OTHER user see right after you act?
* The "I tapped it again" case - idempotency.

### Hard rules

1. **Never give false confidence.** If you haven't tested the user-visible behavior, say so explicitly. The phrase "build clean" alone is not a green light. Phrases like "this should work" or "I think this fixes it" are red flags - replace with "I verified by..." or "I haven't verified yet - want me to test before declaring done?"
2. **Reproduce before fixing.** When a tester reports a bug, the first move is to reproduce it (SQL probe, screenshot, log). Only then write the fix.
3. **Apply migrations yourself, once their PR has merged** (see "Working rules"). Use `mcp__supabase__apply_migration`. The canonical copy is the merged `supabase/migrations/YYYYMMDDHHMMSS_<name>.sql`; update `supabase/schema/` if the change is structural.
4. **Ask clarifying questions before building anything non-trivial.** If a feature request has open questions - UX choice, edge case behavior, what to call something, whether to gate by gender/age/tier, paid vs free - STOP and ask before writing code. A 60-second clarification beats half a day of rework.
5. **Trust the tester's exact words.** If a tester says "I picked 1:00 and it failed," the bug is in the 1:00 path, not in their understanding. Investigate the data, not the user.
6. **Don't ship without a screenshot or SQL probe in the response.** Show the artifact in the message that declares the work done. Anything less is asking the user to take it on faith.
7. **NEVER revert existing functionality without explicit permission.** If you're editing a file, leave everything you weren't asked to change exactly as it was. Don't "clean up," don't "simplify," don't delete a column / migration / helper / branch of logic because it looks unused - it might be load-bearing for someone else's in-flight feature. If you genuinely think something should be removed, STOP and ask first. The default state of any code, migration, RPC, edge function, or schema column you didn't write is "keep it." A merge that silently drops a teammate's feature is worse than no merge at all.

### When in doubt

Ask the user. Half the bugs in this repo came from guessing at intent. Two minutes of clarification before code = hours saved later.

### Stuck-bug methodology (when 2+ "fixes" haven't worked)

Earned the hard way over 5 rounds chasing the open-challenge accept bug. When a fix lands and the bug persists, **stop guessing root cause and start instrumenting the chain.** Steps in order:

1. **Verify the server side cleanly.** Call the RPC directly via `mcp__supabase__execute_sql` with the exact arguments the user's flow would produce. If the server accepts them in isolation, the bug is on the client.
2. **Add a `print` at every boundary in the call chain.** For an async UI flow that's: the View's action handler → the closure passed to it → the parent's intermediate function → the repository → the formatted payload. Print the value at every step. The user will paste back which step is the criminal.
3. **Trust nothing about SwiftUI's value-passing across closures + `await`.** Re-render races can clobber captured values silently - Date became Date 0 in this codebase. If a value flips between two prints in your debug log, the architecture is the bug, not the value.
4. **Eliminate the architecture, don't fix it.** When a closure-based handoff is silently clobbering values across SwiftUI render boundaries, don't try to fix the closure - remove it. Have the leaf view call the repository directly and report success/failure to the parent. Keep value-typed payloads in one stack frame end-to-end.
5. **Pin the diagnosis with a comment + unit test** so the next person doesn't re-architect it back. See `PickAcceptTimeSheet.accept()` and `UTCISO8601Tests` for the live example.

The principle: when "this should work" stops being predictive, **add eyes** (prints, screenshots, SQL probes) until you can SEE which value is wrong at which moment. Then collapse the architecture so the wrongness can't happen again.

This file is committed to the repo, so every Claude session reading the codebase - yours, John's, anyone else's - operates under these rules. Update them here when the team agrees, not in a private memory.

---

## Database

Always check `supabase/schema/` and `supabase/rpc/` before writing SQL or Swift fetch code. Never assume a table exists.

* **`public.profiles`** - user profiles. No `lat`/`lng` here - coordinates are in `player_locations`.
* **`public.player_locations`** - one row per user: `user_id`, `location` (PostGIS `geography`), `updated_at`. Written via `upsert_player_location` RPC. There is **NO** `user_locations` table.
* **`public.challenges`** - all match data. Open matches use `challenge_type = 'open'`. The legacy `open_challenges` table exists with 0 rows and is unused.
* **`challenges.status`** values: `pending`, `accepted`, `declined`, `completed`, `counter_offered`, `cancelled`, `score_pending`, `no_show`.
* **`profiles.no_show_count`** - integer default 0, incremented via `increment_no_show` RPC.
* **SQL is applied to production only after John says yes** (see "Ask John first"). Save the canonical copy in `supabase/migrations/` before applying.

---

## Terminology

* Always say **ladder**, never "league" or "V-rating".
* Always say **Boys ladder** / **Girls ladder**, never "boys league".
* Tiers are shown as display names only - **never show the raw 100–700 rating number in UI**.
* Tier display names: T1=Orange Recreational, T2=Orange Competitive, T3=Green Recreational, T4=Green Competitive, T5=Yellow Recreational, T6=Yellow Competitive.

---

## Tier & Ladder System

* 6 tiers (T1–T6), each spanning 100 rating points backend-side. The 100–700 number is never shown.
* **Each tier's ladder is completely separate.** T5 and T6 are independent ladders - ranked 1 through N players each. Never mix them.
* **Yellow ball (T5 + T6) is further split by USTA age group** (Tara 2026-05-14): each `(city, gender, tier, age_group)` is its own ladder. Buckets: `12U / 14U / 16U / 18U`. **Age group is DERIVED FROM `date_of_birth` on every read** via `public.yellow_age_group(date)` (SQL) and `Profile.yellowAgeGroup` (Swift) - the stored `profiles.age_group` column is deprecated. Cross-age challenges remain allowed when both players are friends (existing junior friends-gate); wins land in each player's own age-group ladder. Bucket rule is current-age (not USTA-EOY): age <12→12U, 12-13→14U, 14-15→16U, 16-17→18U, ≥18→adult (no bucket). Boundaries pinned by `tests/sql/yellow_age_group_buckets.sql` + `VoleeTests.YellowAgeGroupTests`.
  * **Display string TODO (v1.1):** backend storage stays `12U / 14U / 16U / 18U`. UI rendering should read `U12 / U14 / U16 / U18` (Tara's preference). Not yet flipped — when you do, change only the formatter, not the DB enum.
* **Boys and girls ladders are completely separate.** There can be a #1 boy and a #1 girl. No combined gender ladder exists.
* Position labels within a tier: **Low / Mid / High** (not beginner/intermediate/advanced).
* **Orange Ball players (T1/T2):** Do not show Low/Mid/High picker - place them based on years of experience and playing background during onboarding.
* **T6 players:** Skip the "how much match experience do you have" onboarding question - it's obvious.
* Rank on home screen and profile = local ladder position (e.g. "#3 in Atlanta Boys T5").

---

## Safety Rules

* **🚨 Hard rule (Tara 2026-05-04): 18+ and U18 users NEVER see each other or interact.** Any UI that surfaces players to other players (ladder browse, suggested friends, search, nearby, profile previews from a username search, open challenges feed, challenge eligibility, message reachability, family-plan tile picker for unrelated families) MUST filter strictly by age bracket. There is no "junior↔adult unranked" path, no "find an opponent across brackets," no "discover friends across brackets." Even within the same family, kids and adults each see only their own bracket on the ladder/discovery surfaces. The only crossing point is the family roster (a parent managing a kid's account from the picker - that's account management, not gameplay/social).
* **Challenge eligibility (Apr 2026 policy, refined 2026-05-17 — supersedes the old tier-adjacency rule):**
  * **Both adults (18+):** open. Any 18+ user can challenge any other 18+ user. No NTRP-adjacency check.
  * **Both juniors (under 18) ON THE SAME LADDER:** open. Tara 2026-05-17: friending only matters for cross-ladder junior challenges. If two juniors share `(normalized city, gender, tier, age_group_if_yellow)` — i.e. they'd appear in each other's LadderView — they can challenge directly with no friend request. Definition lives in `LadderView.sameLadder(_:_:)` and is reused by `PlayerProfileView.handleChallengeTap` so both call sites stay in sync.
  * **Both juniors on DIFFERENT ladders:** must be accepted friends in either direction. Example: a T1 girl in Atlanta tapping a T3 girl in Charlotte → friend gate fires. A T1 friend CAN still challenge a T6 friend across tiers.
  * **Cross-bracket (18+ ↔ U18): blocked entirely.** No challenges, no messages, no discovery. See the hard rule above.
  * When the gate fails, the UI shows an **"Add as Friend?"** alert with a **Send Request** button (`LadderView.handleChallengeTap`, `PlayerProfileView.handleChallengeTap`). Don't silently no-op.
  * When a friend request is already pending, surface an info alert ("Friend request already sent." / "They sent you a request - accept it from Friends.") instead of the actionable prompt.
  * Friendship state is loaded once into a `[UUID: Friendship]` cache keyed by the OTHER user's id, so the tap handler can check in O(1) without a network round-trip.
* "Suggested friends in your area" - discovery list still scoped to a sensible radius/age range; the friend gate applies once a junior tries to actually challenge.
* **Messaging is gated:** users can DM only when they have an active scheduled match OR an accepted friend request. Do not loosen this - it's a safety rule for junior players.

---

## Gender Ladders

* Default: user lands on their own gender's ladder.
* They can browse the opposite gender's ladder but it won't affect their ranking.
* When browsing the opposite gender, show banner: `"Challenges on the boys/girls ladder won't affect your ranking."` (use `genderFilter` to pick boys/girls).
* When browsing another city, show a similar banner.
* Gender selector lives in the browse/filter UI, not as a clickable element on the ladder itself.
* Users can change their gender in their profile later.
* No boy/girl icons or logos anywhere in the app (removed - was considered sexist).

---

## Challenges - Direct

* **Time AND location are required** to send a direct challenge. Block the send button until both are filled.
* Pending tab shows **both sent and received** pending challenges. Badge counts both.
* After accepting a challenge, both players should get the option to message each other.
* A match reminder can be set after accepting. Reminder presets in `MatchReminderSheet`: **2 days before**, **1 day before**, **Night before** (inline time picker, default 8 PM), **Morning of** (inline time picker, default 9 AM), and **Custom** (full date+time picker, clamped to ≤ matchDate). Multi-select, single rounded card. Picker only renders for selected rows.
* **Cannot report the result until after the scheduled date/time.**
* Suggesting a new time = counter offer. The counter offer sheet is called **"Edit Time/Location"** (not "Suggest New Time", not "Change Time/Location"). It lets the proposer enter a new time AND a new location (with map UI). Uses `ChallengeRepository.rescheduleChallenge(id:newDate:locationName:locationLat:locationLng:)`.
* When a time/location change is proposed, it goes to **pending** for the OTHER player to accept - it should NOT stay in upcoming for the sender.
* The counter offer should only be sent to the OTHER person, not also to yourself.
* Either player can cancel a challenge, including after it's been accepted.
* When a match is cancelled, the other player gets a notification and an action center item to dismiss.
* Don't allow sending more than one friend request to the same person.

---

## Challenges - Open

* Time and location are **optional**. Do not gate the Post button on either. Only block while a send is in flight.
* On the open challenges browse page: button says **"Details"** (not "I'm in").
* From the open challenge details page: user can click on the poster's profile.
* Location shows on a map in the details view.

---

## Score Reporting & Results

* In the score proposal UI: if user selects "I won", don't allow them to enter a losing score, and vice versa.
* If the opponent does NOT review/confirm the score within 24 hours, it is automatically accepted.
* Completing a match should update wins/losses and ladder position in the profile immediately.
* Wins/losses in profile = **career totals** (not seasonal).
* Past matches show: final score, ranked or unranked label, and how it affected ladder position (e.g. "5th → 3rd").
* **Ladder rating: Glicko-2** (Tara 2026-05-13). The old "+1 above / +3 below, loser unchanged" rule was replaced before launch. Math lives in `glicko2_update_after_period()` (`supabase/rpc/glicko2_math.sql`), called per-match from `report_match_result`. Both players' ratings update; the loser drops. Validated against Glickman's 2013 worked example (`tests/sql/glicko2_glickman_worked_example.sql`). Profile columns: `rating` (Volee 100-700, unchanged), `rating_deviation` (Glicko RD, default 100 for existing, 350 for new accounts), `rating_volatility` (default 0.06), `last_ranked_match_at` (drives activity decay).
* **Activity decay**: weekly pg_cron at Sunday 23:00 UTC runs `apply_activity_decay()`. After 4-week grace, drift rating 3%/week toward the absolute floor (100), widen RD per Glicko-2 between-period growth, re-bucket tier/NTRP. Managing parents excluded. Profile.inactiveWeeks (Swift) + the `InactivePill` component surface the pill at the same 4-week threshold.
* 5 minutes after a match's scheduled start time: move it to "past" with a button to enter the score. Show a clear action center notification to score the match.
* Score confirmation notification must fire when the other player confirms.
* If someone proposes a score, the other player gets a notification.

---

## Home Screen Layout (in order)

1. Top info board (tier, record, city)
2. Upcoming matches (max 3)
3. Open matches nearby (max 3)
4. Recent results (max 3)

* No streak anywhere in the app.
* No win rate on the profile.
* Record label = **"Season 1 Ladder Record"**.
* Action center shows anything requiring the user's action (pending challenges, score proposals, time change requests, cancellations to dismiss, etc.).

---

## Onboarding

* Ask for **first name** then **last name** separately (required, red asterisk).
* Home city is required (red asterisk). City picker shows only real cities (Atlanta, Charlotte, etc.) - not neighborhoods like "Downtown ATL" or "Atlantic Station Atlanta".
* Ball selection screen: show age ranges (e.g. "recommended up to age 10"), NOT beginner/intermediate/advanced labels.
* "Which ladder will you be playing in? Boys / Girls" - not "gender".
* Playing motivation options: "I play for fun, exercise, and enjoy meeting new players" vs "I compete to improve my level and prepare for tournament play".
* Low/Mid/High position picker (not beginner/int/adv). Orange ball (T1/T2) players skip this - placed by experience.
* T6 players skip the match experience question.
* Tutorial: no V-ratings, no raw rating numbers. Show tiers. Say "anyone in your tier can pick up an open challenge."
* **Tutorial final page must match the user's bracket (Tara 2026-05-13).** Both brackets see a 7-page tutorial; only the LAST page swaps:
  * **Juniors → `TutorialRatingPage`** — the orange/green/yellow tier explainer (six tier rows, "you" highlight on T3 by default).
  * **Adults → `TutorialNTRPPage`** — the USTA 2.0-5.0+ bucket explainer (seven NTRP rows, "you" highlight on 3.5 by default).
  * The flag that drives the swap is `MainView` → `myIsAdult` → `TutorialView.isAdult`. Managing parents never see the tutorial at all (gated in `MainView.onAppear`).
  * If you ever delete one of these pages, you MUST also delete the other and update this rule. Hidden gotcha: a managing parent has `ntrp == nil`, so they'd otherwise be treated as junior — the managing skip is what protects them.
* User can re-watch the tutorial later from settings.
* User can view the privacy policy later from settings.
* Tier placement screen shows all 6 tiers with descriptions to help the player self-place.

---

## City Normalization

"Atlanta GA", "atlanta US", "Atlanta EEUU", "Downtown ATL", "EAV Atl", "Atlantic Station Atlanta" must all resolve to **"Atlanta"**. See `LadderView.normalizeCity(_:)` for the implementation. City browser shows only canonical city names.

---

## Notifications

* Push notifications for: new challenge received, challenge accepted, challenge cancelled, counter offer received, counter offer accepted, score proposed, score confirmed, friend request received, friend request accepted, time/location change proposed.
* **No push notifications when the user is IN the app** - use in-app banners/action center only.
* When out of the app: send push notification to notification center.
* Badge on app icon updates for pending items.
* Badges on tabs disappear immediately after the user reads/acts on them.
* No phantom notifications for cancelled matches.

---

## Writing & Copy

* **Minimal everywhere.** Cool, concise, easy to skim. Short sentences, no walls of text.
* No em-dash explainers stitching three thoughts together. One thought per line.
* Button labels: 1–2 words. Section headers: 1–3 words.
* Replace "Your opponent will need to confirm the score before ratings are updated." with "Auto-accepts in 24h if they don't respond." style copy.
* If a sentence has more than one comma or one em-dash, rewrite it.

---

## UI Rules

* **`AvatarView` (KFImage):** Never use `.cancelOnDisappear(true)` in scroll lists - avatars won't reload when rows scroll back into view.
* **Pull-to-refresh:** Filter out `CancellationError` / `NSURLErrorCancelled` before setting `loadError`. See `isCancellationError(_:)` in `ChallengesView.swift`.
* **Pending tab badge:** Counts `pendingChallenges.count` (sent + received).
* **AppStorage / per-user keys:** Use suffix `_<uuid>`. On sign-out clear generic keys, keep per-user ones.
* Keyboard should dismiss easily everywhere. Pay attention to `.dismissesKeyboard` / `onTapGesture` patterns.
* Location search field label: **"Search for a court, club, or city"**. Use the same location UI component everywhere (city/area toggle + specific court search with map preview).
* When time/location is updated on an accepted challenge, show a small popup: **"Match details updated"**.
* Best of 3 icon: tennis court (not soccer field).
* Distance filter options: **5, 15, 50 miles**.
* No boy/girl gender icons on the ladder browse tab.
* Tier pill on home screen: fits on one line.
* On ladder view, tier shown as just "T5" - tappable to see full description.
* "View/Edit Details" button on challenge cards: text vertically centered, visually smooth/rounded as part of the card.
* **Paywall IS in the app** as of 2026-05-13 launch readiness. `PaywallView` and `SubscriptionManager` exist and gate subscription-required actions. See the Family Plan & Subscriptions section below for the full price table.
* **DM input bar layout rule (`ConversationView`, 2026-05-15/16/17 — earned over 7 commits):** the input bar is rendered via `.overlay(alignment: .bottom)` on the scroll content, with `.padding(.bottom, 80)` to clear the `VoleeTabBar`. **Do NOT** put the input bar inside a nested `.safeAreaInset` on iOS 26 — a `.safeAreaInset` inside another `.safeAreaInset` silently renders nothing (the bar disappears, the page looks blank). This was the root cause of the recurring "DM page is blank" tester reports. If you ever touch the conversation layout, keep the `.overlay(.bottom)` shape.
* **DM scroll behaviour (`ConversationView`, John 2026-05-16):** the message list ends with an invisible 144pt `Color.clear` spacer tagged `"dm_bottom_anchor"`. Auto-scroll on new messages and on appear targets that anchor (not the last message id), so the last real message lands ABOVE the overlay input bar instead of behind it. 144pt = 64pt input bar + 80pt tab-bar offset; if either constant changes, mirror the spacer. Also: `.scrollDismissesKeyboard(.interactively)` (swipe-down keyboard dismiss) + `.scrollIndicators(.visible)` (cue that there's history above) are intentional. **Do NOT add a `.toolbar(placement: .keyboard)` Done button** — on iOS 26 it renders a persistent strip below the tab bar even when the keyboard is hidden.

---

## Known Bugs (likely stale - verify before fixing)

* ~~Ladder position not updating correctly after a win~~ - fixed 2026-05-13 by Glicko-2 swap (see Score Reporting section). Loser now drops too; +1/+3 ratchet is gone.
* Set match reminder button on upcoming challenges does nothing.
* Navigating to someone's profile from challenge detail still buggy (sometimes requires pressing Back first).
* Counter offer being sent to both parties (should only go to the other person).
* Suggested time change: stays in Upcoming for sender.
* Score confirmation notifications not firing.
* Badges not disappearing immediately after reading a message.
* Feedback form SQL error: "couldn't send feedback, please try again."
* "Dismiss" button for cancelled match notifications does nothing.
* Can't get out of keyboard when proposing a score.
* Browse filter in ladder needs a "Confirm" / "Apply" button.
* Profile still only showing 1 recent match even when multiple have been played.

---

## Match Formats

* `bestOf3`, `proSet`, `fast4` → **ranked**.
* `unstructured` → **unranked** (activity points only, ladder position unchanged).
* Never mention "V-rating" in any format description or anywhere in the UI.

### Tennis scoring rules (Tara + Thomas 2026-05-21 FINAL — locked in `997e1ab`)

Source of truth lives in `Volee/Views/ReportMatchView.swift`. Info-box copy in `Volee/Models/Challenge.swift` (`detail` / `shortSummary`) mirrors. Touch one, touch both.

| | **Best of 3** | **Pro Set** | **Fast 4** |
|---|---|---|---|
| Sets | Best of 3 (toggle) | 1 set | Best of 3 |
| Top toggle | "Full 3 sets" vs "2 sets + match TB" | — | — |
| Per-set first to | 6, win by 2 | 8, win by 2 | 4, no win-by-2 |
| Game input cap | 0–7 | 0–9 | 0–4 |
| Set TB trigger | 6-6 | 8-8 | 3-3 |
| Set TB first to | 7 pts | 7 pts | 7 pts |
| Set TB win-by-2? | Yes | Yes | **No** (sudden death) |
| Set TB cap | Unlimited | Unlimited | **Max 7** |
| Set recorded | `7-6 (X-Y)` | `9-8 (X-Y)` | `4-3 (X-Y)` |
| Match-level resolver on 1-1 split | Toggle = match-TB → 10-pt match TB. Toggle = full → play set 3 | n/a | Play set 3 (no match TB) |
| Match TB first to | 10, win by 2 | — | — |
| Match TB cap | Unlimited | — | — |
| Match TB recorded | `[10-X]` | — | — |

**Trust-the-user rule:** orange "Score doesn't match a win/loss" warning shows on mismatch but **never blocks submission**. Validation only blocks when truly unsubmittable (missing TB at 6-6, unresolved match TB on split, etc.). Tara: "make it more flexible rather than restrictive."

**`tiebreakRow(...)` accepts an optional `maxValue: Int?`** — pass `7` for Fast 4 set TBs, leave nil for everything else (unlimited).

---

## Subscriptions (Tara 2026-05-20 launch policy)

Source of truth: `family_groups.subscription_status` (server-side, written by `storekit_notifications` edge function on Apple webhook events). Client gate: `Subscription.isActive(forUserId:)` in `Volee/Data/SubscriptionManager.swift`.

### What users CAN do (v1)
- Start a subscription (Individual or Family 2/3/4/5) at signup
- Cancel via iOS Settings → Apple ID → Subscriptions
- Resubscribe via Paywall (gated banner deep-links here)

### What users CANNOT do (v1 — deferred to v1.1)
- Add a kid after signup (`AddKidSheet` is dead code in `FamilyManagementView.swift`)
- Remove a kid after signup (Tara 2026-05-20 — pricing locked, can't reduce seats)
- Switch plans (Individual ↔ Family) — would require mid-cycle billing adjustment
- Change family tier (e.g. Family-3 → Family-4) — requires Apple SUBSCRIPTION_UPGRADE webhook handling

Settings → Family Plan for an Individual user shows ONE "Switch to Family (coming soon)" placeholder card, not "Manage Family" or "Switch User."

### Gate points (already wired)
- `SendChallengeView.send()` — direct challenge
- `PostOpenChallengeView.post()` — open challenge
- `RespondToChallengeSheet.submit(.accept)` + `.acceptCounter` paths
- `HomeView.accept` / `acceptCounter` / `acceptOpen`
- `ChallengesView.accept` / `acceptCounter` / `acceptOpen`
- Score reporting and DM compose stay open (read-only access continues)

Every gate calls `Subscription.isActive(forUserId:)` and surfaces `Subscription.expiredBody` on fail. Resubscribe CTA opens `PaywallView` directly.

### Paywall hard gate (2026-06-19 — security fix)
The signup paywall (`PaywallView`, rendered inline by `ContentView.newUserFlow` while `!hasPurchased`) may advance into registration ONLY through `PaywallGate.shouldAdvance(didAttemptPaidAction:isEntitled:)`, which requires BOTH:
1. `didAttemptPaidAction` — a real paid action taken on this screen this session (verified Subscribe purchase, successful offer-code redemption, or a Restore that brought back an entitlement), AND
2. a verified active entitlement (`SubscriptionManager.hasActiveSubscription`).
This closed two holes: (a) tap Redeem → X out → walk into registration free, and (b) a device carrying a stale / background entitlement auto-advancing via the old blanket `.onChange`. The rule is pinned by `VoleeTests/PaywallGateTests`. A successful redemption auto-advances (entitlement lands async via `Transaction.updates`, caught by the guarded `.onChange`). The `#if DEBUG` sim mock now also sets a local entitlement so DEBUG testing stays consistent; RELEASE never runs the mock, so the live flow still demands a real Apple transaction. **Do not reintroduce an unguarded `.onChange(hasActiveSubscription) { onPurchased() }` — that is the bypass.**

**Known remaining hole (v1.1, Phase 3):** `Subscription.isActive` defaults to ALLOW when a user has no `family_groups` row, so an Individual buyer who cancels in Apple Settings keeps access. Fix belongs at the webhook layer (write `subscription_status='expired'` keyed by `user_id`). See `SubscriptionStatus.swift` header.

### Cache + refresh rules (Tara 2026-05-20 bug fix)
- `AuthViewModel.signIn()` refreshes `SubscriptionManager.serverFamilyStatus` so sign-out+sign-in pulls fresh server status (cache TTL is 5 min otherwise).
- `AuthViewModel.loadSession()` also refreshes on launch.
- `SubscriptionManager.refreshServerFamilyStatus(for:)` is the canonical refresh entry point.

### DEBUG-only sim convenience (NEVER fires in RELEASE)
`SubscriptionManager.purchase()` mock fallback writes `family_groups.subscription_status = 'active'` directly when the local product can't be resolved (sim without .storekit wired). Lets sim devs test the full expire → renew → gate-clear loop end-to-end without a real Apple webhook. **Production invariant preserved:** RELEASE builds skip this block — webhook is still the only writer.

### Webhook
- ASC → App Information → "App Store Server Notifications" → Version 2 → URL = `https://nkkgpoohmndngvivttdc.supabase.co/functions/v1/storekit_notifications`
- Edge function maps `EXPIRED` / `REFUND` → `expired`, `DID_RENEW` → `active`. See `supabase/functions/storekit_notifications/index.ts`.
- **🚨 MUST be deployed with `verify_jwt = false`** (pinned in `supabase/config.toml`). Apple sends no Supabase JWT, so with the default `verify_jwt = true` the gateway 401s **every** Apple call and `family_groups.subscription_status` silently never updates. This was the root cause of the June 2026 App Review rejection loop ("Subscription Expired" after purchase; demo accounts un-transitionable). Verify after any redeploy: `curl -i -X POST <url> -d '{}'` should return **400** (function ran), not **401** (gateway blocked). The function self-auths via `ACCEPTED_BUNDLE_IDS` (`com.John-Dsouza.volee`) + secret URL.

---

## Forgot Password (Tara 2026-05-19/20 — locked)

Flow: user taps "Forgot password?" on Sign In → enters email → Supabase sends a recovery email → user clicks link → Netlify-hosted reset page → set new password → returns to app and signs in normally.

- **Reset page**: `web/reset-password/index.html`. Hosted on Netlify at `https://stalwart-klepon-719450.netlify.app` (claimed under Alex's Netlify account, no password gate, no expiration).
- **Supabase Site URL** (Dashboard → Auth → URL Configuration): `https://stalwart-klepon-719450.netlify.app/`
- **Email template** (Dashboard → Auth → Emails → "Reset Password"): uses `{{ .SiteURL }}?token_hash={{ .TokenHash }}&type=recovery` — NOT `{{ .ConfirmationURL }}`. The token_hash form survives email prefetchers (which were burning the one-time-use token before the user even tapped).
- **iOS side**: `AuthViewModel.requestPasswordReset(emailOrUsername:)` calls `supabase.auth.resetPasswordForEmail` for email input; username input goes through the `password-reset` edge function (`request`, then `complete` with the 6-digit code), so the email never reaches the client. No in-app code entry — link goes directly to web page.

---

---

## Build & Run

* Xcode project: `Volee.xcodeproj`, scheme `Volee`.
* Build target: **iPhone 17** simulator (`-destination 'platform=iOS Simulator,name=iPhone 17'`). iPhone 15 is not installed.
* iOS deployment target: iOS 26.0. Use `@Observable`, `NavigationStack`, `.refreshable` freely.

### First-time setup on a new machine

1. Copy `Local.xcconfig.example` → `Local.xcconfig` (the latter is gitignored).
2. Open `Local.xcconfig` and fill in your `DEVELOPMENT_TEAM` (Xcode → Settings → Accounts → your Apple ID → Team ID column) and `PRODUCT_BUNDLE_IDENTIFIER` (e.g. `com.your-name.volee`).
3. Open the project in Xcode. Signing should pick up your team automatically; the values in `project.pbxproj` are overridden by your `Local.xcconfig`.

This is why pulling someone else's commits no longer hijacks your bundle ID / team - every developer keeps their own xcconfig locally.

### Test with two players from one Mac

Run `./scripts/run-two-sims.sh` - boots two simulators, builds Volee, installs on both, launches both, tiles them left/right. Sign in as a different account on each to play challenges against yourself.

Override the device pair: `./scripts/run-two-sims.sh "iPhone 17" "iPhone 16e"`.

---

## Auth

* Sign-in field accepts **email or username**. Email → `supabase.auth.signIn` directly. Username → the `sign-in` edge function (2026-09-24), which resolves the email with the service role and returns only session tokens; the client calls `auth.setSession`. **Never call `get_email_for_username` from the client** — it returns emails and is meant to be service_role only (revoke migration `2026_09_24_get_email_for_username_service_role_only.sql`, probe `tests/sql/get_email_for_username_not_public.sql`). Both `sign-in` and `password-reset` MUST deploy with `verify_jwt = false` (callers are signed out); verify with `curl -X POST <url> -d '{}'` → 400, not 401.
* Sign-up requires email, **username (min 3 chars, unique)**, and password. Username gets written to `profiles.username` (citext, unique) immediately after the auth account is created.
* `bootstrapped` flag on `AuthViewModel` is what `ContentView` waits on before showing AuthView - kills the launch flash.
* Splash shown during bootstrap: `LaunchAnimationView` (mauve background, ball bounces 3× into the V wordmark, ~1.55s). ContentView waits for BOTH bootstrap-complete AND animation-complete before showing the next view.

---

## Family Plan & Subscriptions

This is the architectural spine for everything billing-, roster-, and account-switching-related. Read this section before editing anything in `Volee/Models/Family.swift`, `Volee/Data/FamilyRepository.swift`, `Volee/Views/Family*.swift`, or any subscription-related code.

### Decisions locked (Tara, May 2026)

| Plan | Price | Caps |
|---|---|---|
| Individual | $6.99 / mo | 1 person |
| Family | scales by playing-member count | up to 5 playing members + up to 2 parents (any combo) |
| Family +1 | same scale as Family | hidden enum case kept for legacy DB rows; never surfaced in the picker |
| ~~Student~~ | _removed 2026-05-14_ | _removed: no student discount_ |
| ~~Trial~~ | _removed 2026-05-14_ | _no free trial — subscription is immediate_ |
| After subscription expires | Read-only mode (browse OK, send/accept blocked) | Subscription gate flips on |

**Family price schedule** — `FamilyPlanTier.familyPrice(memberCount:)`:
* 2 playing = $10.99 / mo
* 3 playing = $14.99 / mo
* 4 playing = $18.99 / mo
* 5 playing = $22.99 / mo

**v1 ships with exactly one parent.** The multi-parent stepper (1–4 adults) is deferred to v1.1. `FamilySignupView` collects one parent's name + a "playing vs managing" toggle + kid stepper. Don't surface a parent stepper in v1 without explicit Tara sign-off.

Managing parents (`family_members.is_playing = false`) are **free seats** and do NOT count toward the playing-member tier. The price label in `FamilySignupView.headerCard` and the `PaywallView` updates live as the user taps the kid stepper or flips the managing-parent toggle.

`testFamilyPriceScalesByPlayingMemberCount` in `VoleeTests/SmokeTests.swift` pins this scale so a future revert fails CI.

### Payment

* **StoreKit 2 IAP, NOT Apple Family Sharing IAP.** A normal non-shareable subscription. The owner's Apple ID pays once via the Apple Pay sheet. **iCloud Family is NOT required and NOT used.** Other family members in our roster are unlocked because `family_groups.subscription_status='active'` in our DB - they don't pay, don't have their own Apple subscriptions, don't need their own Apple IDs.
* This was the source of confusion in early discussions: "Apple Family-Shareable IAP" requires every member to have their own Apple ID + iCloud Family Sharing setup. We deliberately rejected that model. The picker is on **the owner's device**; account switching uses our auth, not Apple's.
* StoreKit product IDs (Tara 2026-05-18, configure in App Store Connect inside a single "Volee" subscription group): `com.volee.individual` ($6.99), `com.volee.family2` ($10.99), `com.volee.family3` ($14.99), `com.volee.family4` ($18.99), `com.volee.family5` ($22.99). **No dot between `family` and the digit** — the dotted form (`com.volee.family.2`) was locked when an earlier ASC product was deleted (Apple reserves product IDs for ~6 months post-removal). All 5 mirrored in `Volee/Volee.storekit` for simulator testing. Resolution lives in `FamilyPlanTier.storeKitProductID(memberCount:)` and enumeration in `FamilyPlanTier.allStoreKitProductIDs`. **`com.volee.student` and `com.volee.family.plus1` are GONE — do not reintroduce either.** Each ASC product MUST have Family Sharing toggle OFF (we manage family membership in our DB, not via iCloud Family).
* During beta, `family_groups.subscription_status` defaults to `'active'` - the gate logic exists but nothing flips it to `'expired'` until Phase 3 wires App Store Server Notifications V2.
* **Promo code field (John 2026-05-16):** PaywallView has an optional "PROMO CODE (OPTIONAL)" text field. **v1 applies NO discount.** It's pure telemetry — `PromoCodeRepository.submit()` inserts the typed value into `public.promo_code_submissions` BEFORE the StoreKit purchase fires (so we capture even cancelled / errored purchases). Empty input is silently skipped. The team reads the table via service role / SQL editor; no in-app surface. Table has RLS allowing only own-row INSERT — no SELECT/UPDATE/DELETE from client. If you ever wire up actual discount logic, do it in `runPurchase()` AFTER the existing telemetry insert, never replace it.

### Auth model - the password situation

The big question we untangled (Tara: *"u have like 4 passwords idk"*): **only parents have passwords. Kids never type one.**

* Parent (owner): real auth.users row, real email, real password. Standard sign-in.
* Kid: real auth.users row, **synthetic email** (`<username>@kid.volee.local`), random server-generated password the user never sees. Sign-in is via the family picker on the parent's device - the picker fetches the kid's `session_secret` from `family_members` (RLS-locked to family owner) and calls `auth.signIn(email: synthEmail, password: secret)` transparently.
* This means kids can't (yet) sign in on their own iPad - that's a Phase 1c feature (will use a magic-link to the parent's email).

### Access rules in the picker

**2026-05-13 (Tara): "let anyone see anyone in the family, no more blocking the kids from switching to the other kids profiles."**

* **Everyone sees everyone** in the family — owner, parents, kids, all visible to all. The previous "kids see only owner" filter was a relic of password-based switching. With the `family_switch` magic-link OTP edge function, switching works passwordlessly for any account.
* `FamilyPickerView.visibleSlots` just returns `members` unchanged. Don't re-add a role-based filter without explicit Tara sign-off.
* **No PIN gating** in MVP. Anyone holding the phone with the parent signed in can switch into any tile. If you ever need a PIN, `family_members.pin_hash` is reserved for that.

### Cross-bracket isolation - see Safety Rules

🚨 18+ and U18 users **never see each other** in any discovery/social/ladder surface. The only crossing point is account management (a parent managing a kid's account from the picker). Family roster includes mixed brackets (a 35yo parent + a 12yo kid is normal) - but the kid still appears only on junior ladders, the parent only on adult ladders. They never cross-browse.

### Database

* `family_groups` - one row per family. `owner_id` (uuid, the paying user, **UNIQUE** as of `2026_05_14_family_groups_owner_unique.sql` — fixes the "kid added to wrong family" bug where a user could end up owning two family_groups), `subscription_status`, optional `apple_family_id` (kept for future receipt cross-ref but unused in v1).
* `family_members` - joins `family_groups` ↔ `auth.users`. Columns: `family_id`, `user_id`, `role` ('owner' | 'parent' | 'kid'), `is_playing` (BOOLEAN NOT NULL DEFAULT true — managing parents = false, free seats), `pin_hash`, `session_secret` (kid auth password - RLS-locked to family owner only), `joined_at`.
* Cap trigger `family_members_enforce_caps` (raised to 5 playing in `2026_05_15_family_members_cap_5_playing.sql`): family plans allow up to 5 PLAYING members + up to 2 parents (any combo of playing/managing). Solo plans: 1 member only. Probe lives at `tests/sql/family_members_cap.sql`.
* `is_family_member(uuid)` is a SECURITY DEFINER helper that breaks RLS recursion. Used by the SELECT policies on both family tables. **Do not write a recursive `EXISTS` against family_members inside its own RLS policy** - recursion will explode. Always go through `is_family_member()`.
* `FamilyRepository.createFamily` is **idempotent** (2026-05-14) — checks for an existing family_groups owned by the caller and returns it; only inserts when absent. Pairs with `ensureOwnerMember()` recovery helper so an orphaned family without its owner row gets self-healed.
* `FamilyRepository.myFamily(userId:)` does owner-first lookup, then falls back `ORDER BY joined_at DESC` — fixes the "kid added to wrong family" bug where the caller was returning an arbitrary row when an owner had two family_groups.

### Edge function: `create_family_kid`

Creating a kid auth.users row from the parent's session needs admin privileges (parents can't normally `auth.admin.createUser`). The edge function `create_family_kid` does this server-side using the service role:

1. Verify caller's JWT belongs to a family owner.
2. Generate synthetic email + random 32-char password.
3. `auth.admin.createUser({ email, password, email_confirm: true })` - bypasses email verification because the email is fake.
4. Insert `profiles` row with the chosen username + family-derived defaults (city inherited from parent, gender unset until kid finishes onboarding).
5. Insert `family_members` row with `role='kid'` and the random password in `session_secret`.
6. Return the new user_id.

Source: `supabase/functions/create_family_kid/index.ts`.

### Onboarding flow per plan type

**Individual:** Welcome → Plan choice → Paywall (no trial, immediate subscription) → OnboardingView (DOB → junior or adult branch) → ProfileSetupView → MainView.

**Family (Tara 2026-05-13/14/15 sequential flow — current as of 2026-05-16):**
1. Welcome → Plan choice → **FamilySignupView** (one parent's first+last name, "I'll play tennis" vs "I'm just managing the family" toggle, kid-count stepper). Managing parents require ≥2 kids; playing parents require ≥1. **v1 ships with one parent only — no parent stepper.** Back chevron returns to PlanChoice.
2. **PaywallView** — back arrow returns to FamilySignupView so the user can adjust kid count without re-purchasing. Live scaled price per `playingMemberCount`.
3. **OnboardingView + ProfileSetupView** for the PARENT (if `parentIsPlaying`), passed `subjectName: "Parent 1"` and `memberLabel: "PARENT 1 OF 1"` so the DOB title reads "When was Parent 1 born?" and a purple chip pins at the top of each step. `requireAdult: true` gates the DOB picker from going under 18. Managing parents skip both and route through `ManagingParentLandingView`.
4. `parentProfileComplete` flips true — gates the next branch so the kid carousel can't fire before the parent finishes.
5. **KidSetupCarousel** runs once per kid in sequence. Each kid runs the FULL `OnboardingView` (DOB → bracket → tier/NTRP → Boys/Girls → city → motivation) with `subjectName: "Kid N"` + `memberLabel: "KID N OF M"`, then a final name-input step. The carousel uses two stages per kid: `.onboarding` first, then `.name`.
6. After the last kid commits, the parent lands on MainView. The kid tiles are fully onboarded — no first-tile-tap onboarding fires.

**`subjectName` / `memberLabel` pattern (2026-05-15):** `OnboardingView` and `ProfileSetupView` both take optional `subjectName: String?` and `memberLabel: String?` params. When `subjectName` is set:
* The DOB step title becomes "When was [name] born?" instead of "When were you born?".
* `skipWelcomeIfKidSetup()` advances step 0 → 1 so the parent doesn't see the welcome page once per kid.
* `memberLabel` renders as a purple chip pinned to the top of every step (e.g. `"PARENT 1 OF 1"`, `"KID 2 OF 3"`).
* `requireAdult: true` clamps the DOB picker to dates that yield age ≥ 18 — used for the family submitter.

Don't strip these params even if they look unused on a given callsite. The Individual flow leaves them nil; only the Family flow passes them in.

**Add Kid is signup-only (2026-05-15).** `FamilyManagementView` does NOT let users add kids after signup. The reason: pricing locks at subscription time, and mid-cycle billing changes aren't wired. The `AddKidSheet` struct is kept as dead code (~80 lines) marked for v1.1. Do not re-surface the Add Kid affordance without explicit Tara sign-off + a billing-update plan.

**Household login card (John 2026-05-16):** `FamilyManagementView` shows a "HOUSEHOLD LOGIN" card to the OWNER only (gated on `isCurrentUserOwner`). Displays the owner's username + a blurb explaining that anyone in the family can sign in on their own device with that username + the password chosen at signup, then use the family picker. We never display the password. Non-owner members don't see the card — they already use that username. Pairs with the AuthView signup tip: "If you pick the family plan, anyone in your household will use this username to sign in. Choose one your whole family can remember."

### Files to know

* `Volee/Models/Family.swift` - FamilyGroup, FamilyMember, FamilyMemberSlot, FamilyKidEmail.
* `Volee/Data/FamilyRepository.swift` - all reads/writes against family tables. Edge function call lives here too.
* `Volee/Data/PromoCodeRepository.swift` - telemetry-only promo code capture (no discount logic).
* `Volee/Views/PlanChoiceView.swift` - Individual / Family picker (post-auth, pre-onboarding). Student tier removed 2026-05-14.
* `Volee/Views/FamilySignupView.swift` - collect parent + kids before payment.
* `Volee/Views/FamilyManagementView.swift` - settings sheet for managing roster after the fact. Owner sees household login card.
* `Volee/Views/FamilyPickerView.swift` - Netflix-tile picker, real session switching.
* `Volee/Views/PaywallView.swift` - StoreKit 2 product display + purchase + entitlement check + promo code field.
* `supabase/functions/create_family_kid/` - edge function (Deno).
* `supabase/migrations/2026_05_16_promo_code_submissions.sql` - promo code telemetry table + RLS.

---

## Reusable Components

* **`HapticButtonStyle` (`.haptic`, `.haptic(.medium)`, `.haptic(.rigid)`)** - drop-in for `.plain` that fires a pre-warmed haptic on press AND scales the label down 3% so taps feel responsive. Generators are cached in `HapticEngine` to kill cold-start latency.
* **`BackButton { dismiss() }`** - chevron + "Back" toolbar button. Use in every sheet's `ToolbarItem(placement: .cancellationAction)`. Replaces the old `Button("Cancel") { dismiss() }` pattern.
* **`Haptics.impact(.medium)` / `.notification(.success)` / `.selection()`** - fire haptics from code (e.g., score confirmed).

---

## Repo Layout

```
Volee/
├── CLAUDE.md                ← this file (auto-loaded every session)
├── .mcp.json                ← Supabase MCP token (gitignored)
├── Volee.xcodeproj
├── Volee/                   Swift source
│   ├── Data/                Repositories (all Supabase queries)
│   ├── ViewModels/
│   ├── Views/
│   │   └── Components/
│   └── Models/
└── supabase/
    ├── schema/              Live table DDL (pulled 2026-04-22)
    ├── rpc/                 Live RPC function bodies (pulled 2026-04-22)
    ├── migrations/          Applied migrations (chronological)
    └── functions/           Edge functions
```

Active development: `main` branch (the only working branch).

---

## Working Style

* Tone: senior CS professor. Direct, no fluff, no product pitches.
* Respond to numbered feedback (`1)`, `2)`, ...) with the same numbered structure - drop nothing.
* Before touching any DB query: check live schema via MCP or read `supabase/schema/`.
* Apply SQL only after John says yes; never ask John to run SQL by hand.
* After any schema change: update the relevant `supabase/schema/` or `supabase/rpc/` file.
* When in doubt about a column or RPC signature: query the live DB, don't guess.
