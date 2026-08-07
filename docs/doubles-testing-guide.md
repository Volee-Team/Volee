# Doubles — Testing Guide

Everything on branch `37-doubles`, in the order it makes sense to check it.
About **45 minutes** end to end. Each part stands alone, so you can do one and
come back.

Every ✅ is something that should be true. If one isn't, that's a bug — the
part number is enough to report it.

---

## Setup

### 1. Reset the world

Do this first, and again any time a run consumes state (accepting a challenge,
rating a match, registering Jonah). It tears down and rebuilds through the real
RPCs, so what you see is what the app would genuinely have produced.

```bash
cd "/Users/johndsouza/Desktop/Code/XCode/Volee" && supabase db query --linked -f supabase/seed/doubles_demo_stage.sql
```

It prints what it built. Expect: **14 test accounts · 4 teams · 4 players on
the biggest · 3 confirmed matches · 1 awaiting confirm · 1 open challenge · 3
Flex requests · 0 real accounts touched.**

> 🚨 That last number matters. This runs against **production**, which has real
> users on it. Everything destructive is scoped to `@volee.test`, a reserved
> non-routable TLD no real signup can hold. If "real accounts touched" is ever
> anything but 0, stop.

### 2. Build and run

```bash
cd "/Users/johndsouza/Desktop/Code/XCode/Volee" && xcodebuild -project Volee.xcodeproj -scheme Volee -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build
```

Then run from Xcode.

### 3. Getting to doubles

**Settings (gear, top right) → Doubles enrollment.**

> ⚠️ That row is behind `#if DEBUG` and is the **only** way in. No real user
> can reach doubles at all — REQ-X2, still open. Anything you test here, a
> shipped user cannot currently get to.

### Accounts

**Every password is `VoleeTest2026!`**

| Email | NTRP | Who they are |
|---|---|---|
| `marcus.reed@volee.test` | 3.5 | **Main account** — Court Reporters, a **four-player** team, top of the ladder |
| `jonah.frye@volee.test` | 3.5 | **On no team, 7 friends** — the registration account |
| `danny.cole@volee.test` | 3.5 | Marcus's **main** partner |
| `theo.vance@volee.test` | 3.5 | **Alternate** on Court Reporters |
| `owen.pike@volee.test` | 3.5 | **Alternate** on Court Reporters |
| `sam.ellis@volee.test` | 3.5 | Ad Court Kings |
| `luca.moretti@volee.test` | 3.5 | Ad Court Kings |
| `noah.brandt@volee.test` | 3.5 | Deuce Dealers |
| `ravi.shah@volee.test` | 3.5 | Deuce Dealers **and a Winter team** — the "ON A TEAM" case |
| `chris.nolan@volee.test` | **5.0** | The ±0.5 rejection |
| `elena.ruiz@volee.test` | 3.5 W | Womens — mixed Flex |

All adults, Charlotte NC. Sign in with the **email** — none have usernames.

### The two seasons

| Season | State | What it's for |
|---|---|---|
| **Fall 2026** | active | Ladder, standings, matches, ratings |
| **Winter 2027** | registration open | Registration and team building |

A player on an **active** season resolves there, so Marcus can't reach Winter
registration and Jonah can't reach the Fall ladder. That's expected — it's the
enrollment ranking (active beats registration-open), not a bug.

---

## Part 1 — Building a 2–4 player team (~10 min)

**Sign in as `jonah.frye@volee.test`** → Settings → Doubles enrollment.

### 1.1 The enrollment screen
- ✅ **Winter 2027**, registration open
- ✅ **Mens · Charlotte** already chosen — the app picks your ladder from your
  profile rather than asking (REQ-E5/X3)
- ✅ Says *"Teams are 2–4 players, all within 0.5 NTRP of each other"*
- ✅ Season dates and a register-by date

### 1.2 Your friends
Tap **Register for doubles**. Don't type anything.

- ✅ A **"Your friends"** list appears immediately, closest rating first
- ✅ Everyone tagged **Same rating** or **0.5 apart**
- ✅ **Only friends.** Registration never shows the player directory, so
  someone you haven't added isn't here even if their rating fits.
- ✅ Nobody already on a Winter team appears — Ravi is missing from this list

### 1.3 The two ways a friend can be un-pickable
Both explain themselves **on the row**, not at submit.

**Already on a team (REQ-T4).** Search **"Ravi"**.

- ✅ Ravi is **still in the results** — a friend who silently vanishes from
  search reads as a broken search
- ✅ Badged **ON A TEAM**, with **no + control**, and the row reads *"Ravi Shah
  is already on a team in this ladder this season."*
- ✅ Tapping does nothing — he never enters your roster

**Wrong rating (REQ-K3).** Search **"Chris"** and tap **Chris Nolan** (5.0).

- ✅ Refused in the server's own words: *"Partners must be within 0.5 NTRP of
  each other. These ratings are 3.5 and 5.0 (a 1.5 spread)."*
- ✅ He doesn't join your roster

Clear the search.

### 1.4 Build a four-player team (REQ-T1)
Tap **Danny Cole**, then **Theo Vance**, then **Owen Pike**.

- ✅ The counter climbs **2 of 4 → 3 of 4 → 4 of 4**
- ✅ Your **first** pick is badged **MAIN**, the rest **ALT**
- ✅ **Make main** on an ALT row swaps it into the main slot
- ✅ The **×** removes someone, and the counter drops
- ✅ At 4 of 4 the remaining friends dim and the list says *"Your team is full
  at four. Remove someone above to swap one of these in."*
- ✅ The button pluralises: **Send 3 invites**

> **Why each pick pauses.** ±0.5 is **not transitive** — a 4.0 can partner a
> 3.5 and a 4.5, but those two can't be on the same team. So every pick is
> checked against you *and* against everyone already on your roster. Everyone
> here is 3.5, so nothing is refused; the pause is the check happening.
>
> MAIN vs ALT is REQ-K4 — the team's **public rating** is the higher of the two
> MAINs. Alternates play matches and win points for the team exactly the same.

### 1.5 Send
Name the team and send.

- ✅ Screen becomes **"Waiting on 3 partners"**
- ✅ Roster reads **you → main partner → alternates**, you **In**, the rest
  **Pending**

### 1.6 Answering (REQ-E7/E8)
Sign in as `danny.cole@volee.test`.

- ✅ An **invitation** with Accept / Decline, and the whole roster
- ✅ It says the roster locks *once everyone has answered* — **not** that
  accepting locks it. On a 3–4 player team it doesn't.

Accept. Then sign in as `theo.vance@volee.test` and accept.

- ✅ Back on Jonah: still **pending**, still waiting on Owen. Two accepts don't
  confirm a team that has an outstanding invite.

Sign in as `owen.pike@volee.test` and accept.

- ✅ *"You're in — your team is locked in for the season."*
- ✅ Jonah now shows **You're enrolled**, roster locked

### 1.7 The dead-end that isn't one any more
Reset, then have Jonah invite **just Danny**, and have Danny **decline**.

- ✅ Danny sees *"Declined. That team didn't have enough players, so it wasn't
  entered."*
- ✅ Jonah is back to **Register for doubles** and can register with someone
  else immediately

> Before this branch that stranded Jonah for the whole season with no cancel.

**Reset before Part 2.**

---

## Part 2 — Ladder & standings (~5 min)

**Sign in as `marcus.reed@volee.test`** → Doubles enrollment.

- ✅ **You're enrolled**, Court Reporters, **four** names with ALT badges on
  Theo and Owen

Tap **Ladder**.

- ✅ The header names the **season** — *Fall 2026* — and its state. Two seasons
  produce two identically-labelled "Mens · Charlotte" ladders, so without this
  you can't tell which one you're on.
- ✅ Standings, your team highlighted:

| # | Team | W–L |
|---|---|---|
| 1 | Court Reporters | 2–0 |
| 2 | Ad Court Kings | 1–1 |
| 3 | Deuce Dealers | 0–2 |

- ✅ Rosters read **"Marcus Reed, Danny Cole, Theo Vance & Owen Pike"** — commas
  then a final "&", because ampersands all the way stops reading as a team
- ✅ Any team can be challenged regardless of position (REQ-C1)
- ✅ A team you already have a live challenge with isn't offerable

---

## Part 3 — Challenge → score → confirm (~10 min)

### 3.1 Accept a challenge (REQ-C4)
Still Marcus → **Matches**.

- ✅ One **Pending** challenge from Deuce Dealers, *"Rematch? Same courts as
  last time."*, with **Accept / Decline**
- ✅ Also one **Awaiting confirm** from Ad Court Kings

Accept the Deuce Dealers one.

- ✅ It flips to **Accepted** with a **Report score** button

### 3.2 Report a score (REQ-M1/M3)
Tap **Report score**.

- ✅ Columns are named **"Marcus Reed & Danny Cole +2"** and the opponents —
  not "US" and "THEM". With four people on court, "us" is ambiguous the moment
  someone else fills the form in.
- ✅ Two set fields. Enter **6-4** and **3-6**.
- ✅ A **third row appears** labelled **Tiebreak**, with *"Sets are split, so
  the third is a 10-point match tiebreak"*
- ✅ Enter **10-8** — the result line names your team, not "you"
- ✅ Try **6-6** in a set → *"A set can't end level."*
- ✅ Win the first two sets and enter a third → *"Someone already won in two
  sets, so there's no third set."*
- ✅ Toggle **No-show or withdrawal** → the picker names both teams, and it
  says a default adds no sets or games

Submit a real score.

- ✅ *"The other team confirms this before it counts."* — and you get **no**
  Confirm button on your own report

### 3.3 Confirm (REQ-C5)
Sign in as `noah.brandt@volee.test` → Matches.

- ✅ *"They reported a result. Does it look right?"* with **the actual score**,
  not a blind yes
- ✅ **Confirm** and **Dispute**

Confirm.

- ✅ *"Result confirmed and counted"*
- ✅ Back on the Ladder, standings have moved

> **Dispute works but goes nowhere** — there's no admin console anywhere in
> Volee (REQ-C5, still open). Don't tap it unless you want a stuck match.

### 3.4 An alternate can act (REQ-T1/T3)
Sign in as `owen.pike@volee.test` — an **alternate** on Marcus's team.

- ✅ Same ladder, same team, same Matches list
- ✅ He can **send a challenge**, **accept** one and **report a score**

> Membership is what grants this, not role. The record belongs to the team.

**Reset before Part 4.**

---

## Part 4 — Flex Play (~6 min)

Flex is casual: no scores, no standings, no points (REQ-FP1), and open to
**everyone** — including players with no ladder at all (REQ-FP4).

### 4.1 The feed
Marcus → **Flex Play**.

- ✅ Open requests near you, with date, place and level
- ✅ One badged **Mixed** (Marcus + Elena — REQ-NF4 derives that from the pair)

### 4.2 Post one (REQ-OM1, NF1–NF4)
- ✅ Date, duration, place, level filter, gender filter, and first-to-fill vs
  manual approval
- ✅ Adding a partner of the opposite gender flips it to **Mixed** live

### 4.3 Join one
Sign in as `luca.moretti@volee.test` and tap **I'm in** on an open request.

- ✅ You're asked to **pick a partner** — Flex is doubles, so joining alone
  wouldn't fill it
- ✅ Unlike a ladder team, this partner is **per match** and never locked
  (REQ-FP2)
- ✅ After joining, the match **still appears** under your matches — it leaves
  the open feed, which is correct, but it doesn't vanish

### 4.4 Rate limit
Post several in a row.

- ✅ Eventually refused with the server's own wording

---

## Part 5 — Notifications (~3 min)

Marcus → **Notifications**.

- ✅ Entries for everything above — partner invites and responses, challenges,
  scores reported and confirmed, Flex activity
- ✅ **Team confirmed** appears for everyone on the roster, not just whoever
  answered last
- ✅ The list scrolls clear of the tab bar and the last row is tappable

> ⚠️ **In-app only.** No push is delivered — `send-push` has never been
> deployed and APNs secrets are unset. Notifications are enqueued correctly;
> nothing sends them. Don't test by waiting for your phone to buzz.

---

## Part 6 — Rate My Match (REQ-F1, ~5 min)

**Sign in as `marcus.reed@volee.test`.**

### 6.1 The prompt
- ✅ On the hub: **"How were your last 3 matches?"**
- ✅ Two competitive (by opponent) and one **Flex** (by venue — *Veterans
  Park*), badged
- ✅ *"Only the Volee team sees this — it isn't shown to the other players."*
- ✅ At most three listed at a time

> The card sits outside the enrollment switch on purpose: a player with **no
> ladder** still gets asked about the Flex matches they played.

### 6.2 Rate one
Tap **Rate**.

- ✅ **Send feedback is disabled** until you pick a star — stars are the only
  required field
- ✅ Every tag is about the **match**, never a player. That's the line between
  REQ-F1 and REQ-F2 (Rate My Opponent, deliberately not in v1), and the server
  rejects any tag outside the list.
- ✅ Positive tags go green, negative terracotta
- ✅ The note is optional and stops at 500 characters

Pick 4 stars, two tags, send.

- ✅ The sheet closes and the header count **drops by one**
- ✅ Pull to refresh — it doesn't come back

### 6.3 Also on the match itself
**Matches** → a **Final** match → **How was it?**

- ✅ Same sheet
- ✅ Rating again **replaces** your answer rather than erroring

### 6.4 What you can't do
- ✅ A match that's **reported but not confirmed** can't be rated — REQ-C5
  means it officially didn't happen until the other team agreed
- ✅ Your rating is invisible to everyone else. Sign in as an opponent — there
  is nowhere it appears.

> **Reading results.** Ratings are private by design, so there's no screen.
> ```
> select * from public.doubles_match_rating_summary;
> ```

---

## Part 7 — Gender is required at signup (~2 min)

Sign out and start a **new** account.

- ✅ On the gender step, **nothing is pre-selected**
- ✅ **Next is disabled** until you choose

> Gender decides which ladder you're eligible for, and a pre-selected default
> meant people shipped whatever the first option was. It is **not** enforced
> `NOT NULL` in the database on purpose — the family-signup path inserts the
> profile before flipping `is_managing_parent`, and a NOT NULL would break it.

---

## Automated tests

Three UI tests drive the real app against real Supabase.

```bash
cd "/Users/johndsouza/Desktop/Code/XCode/Volee" && xcodebuild test -project Volee.xcodeproj -scheme Volee -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:VoleeUITests/DoublesUITests/testCompetitiveDoublesJourney
```

| Test | What it proves |
|---|---|
| `DoublesUITests/testCompetitiveDoublesJourney` | Registration through to a confirmed score |
| `DoublesDemoCapture/testCaptureTeamBuilding` | A four-player roster, MAIN/ALT, and that a taken friend can't be added |
| `DoublesDemoCapture/testCaptureRateMyMatch` | The rating prompt appears, submits, and stops asking |

> ⚠️ **Run them one at a time.** Each signs in against live Supabase auth, and
> back-to-back sign-ins get rate limited — the app then never signs in and
> every assertion fails for a reason that has nothing to do with the code.
>
> ⚠️ They **consume state**: the last two register Jonah and write ratings.
> Re-run the staging script afterwards.

---

## What can't be tested by hand

| Thing | Why | How to check it instead |
|---|---|---|
| **The registration sweep** | Only fires when a season closes | Set a season past its close date in SQL, then `select * from public.doubles_settle_stale_registrations();` |
| **Push delivery** | `send-push` isn't deployed | Read `doubles_notifications` directly |
| **The drip campaign** | Written and idempotent, but never scheduled | `select public.doubles_run_season_drip();` |
| **Disputes** | Reachable, but no admin console exists | — |
| **Juniors** | Adults-only by decision; the junior branch fails closed | — |

---

## Teardown

There isn't a separate one — the staging script tears down before it builds, so
re-running it is the reset:

```bash
cd "/Users/johndsouza/Desktop/Code/XCode/Volee" && supabase db query --linked -f supabase/seed/doubles_demo_stage.sql
```

To remove the test accounts entirely without rebuilding, delete the build steps
from the script and run only section 0.
