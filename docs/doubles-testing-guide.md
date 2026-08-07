# Doubles — Testing Guide

Everything built on `37-doubles`, in the order that makes sense to test it.
Roughly **25 minutes** end to end.

> **All of this is DEBUG-only.** Doubles lives behind `#if DEBUG` in Settings,
> so none of it is reachable in a TestFlight or App Store build. That's
> deliberate — see REQ-X2 in the deviations doc.

---

## Setup

```bash
cd "/Users/johndsouza/Desktop/Code/XCode/Volee"
git checkout 37-doubles && git pull
```

Then run on a simulator or device from Xcode (Debug configuration).

### Test accounts

| Email | Password | NTRP | Purpose |
|---|---|---|---|
| `jonah.frye@volee.test` | `VoleeTest2026!` | 3.5 | **On no team, 7 friends** — the registration and team-building account |
| `marcus.reed@volee.test` | `VoleeTest2026!` | 3.5 | **Main account** — on a **four-player** team, top of the ladder |
| `danny.cole@volee.test` | `VoleeTest2026!` | 3.5 | Marcus's main partner (Court Reporters) |
| `theo.vance@volee.test` | `VoleeTest2026!` | 3.5 | **Alternate** on Court Reporters |
| `owen.pike@volee.test` | `VoleeTest2026!` | 3.5 | **Alternate** on Court Reporters |
| `sam.ellis@volee.test` | `VoleeTest2026!` | 3.5 | Ad Court Kings — the opposing team |
| `luca.moretti@volee.test` | `VoleeTest2026!` | 3.5 | Ad Court Kings |
| `noah.brandt@volee.test` | `VoleeTest2026!` | 3.5 | Deuce Dealers |
| `ravi.shah@volee.test` | `VoleeTest2026!` | 3.5 | Deuce Dealers **and a Winter team** — the "ON A TEAM" case |
| `chris.nolan@volee.test` | `VoleeTest2026!` | **5.0** | The **±0.5 rejection** |
| `elena.ruiz@volee.test` | `VoleeTest2026!` | 3.5 W | Womens — mixed Flex |

All adults, Charlotte NC. Sign in with the **email** — none have usernames.
**Every password is the same.**

Registration is **friends-only**, so the picker shows only accounts you've
added as friends — searching filters that same list rather than the directory.

> ⚠️ **Invite `Theo Vance`, not whoever is at the top of the list.**
>
> The recommended list contains **real users** — anyone in your rating band who
> isn't already on a team in that ladder. Inviting one creates a real pending
> team and files a real notification against their account. They'd never see it
> (doubles is DEBUG-only), but it's still live data on a stranger's profile.
>
> Test accounts sort near the top because they share Charlie's city, but check
> the name before you tap.

### Two test seasons

| Season | State | Use it for |
|---|---|---|
| **TEST — Doubles Preview** | `active` | Ladder, challenges, scores, matches |
| **TEST — Open Registration** | `registration_open` | Enrollment, partner picker |

Two are needed because **registration closes the moment a season goes active**,
so one season can't exercise both halves.

> ⚠️ **Each season has its OWN `Mens · Charlotte` ladder**, and standings are
> scoped per season (REQ-S3). A team registered in one season does **not**
> appear in the other's ladder — that's the rule, not a bug. The ladder header
> now names the season so you can tell which one you're on.
>
> All the `@volee.test` accounts are on the **Preview** ladder, so Parts 2 and 3
> show everyone together. Charlie & Echo also hold a team on the Open
> Registration ladder from Part 1 — REQ-T4 is one team per *ladder* per season,
> so both are valid.

**Getting there every time:** Settings (gear, top right of Home) → scroll to
the bottom → **Doubles (in development)** → **Doubles enrollment**.

---

## Part 1 — Enrollment & partner picker (~8 min)

**Sign in as `jonah.frye@volee.test`.**

### 1.1 Enrollment screen
Go to Doubles enrollment.

- ✅ **"Registration open"** badge, season name, and **Mens · Charlotte**
  auto-selected as your ladder (REQ-E5/X3 — you confirm, you don't choose)
- ✅ Season dates and a register-by date (REQ-X9)
- ❌ It should **not** say "registration closed"

### 1.2 Your friends
Tap **Register for doubles**. Don't type anything.

- ✅ A **"Your friends"** list appears immediately
- ✅ Everyone tagged **"Same rating"** or **"0.5 apart"**, closest first
- ✅ Nobody already on a team in this ladder appears (REQ-T4)
- ✅ **Only friends.** Registration doesn't surface the player directory, so
  someone you haven't added won't be here even if their rating fits.

### 1.3 Eligibility check (REQ-E9/K3/T4)
Two ways a friend can be un-pickable, and both explain themselves on the row
rather than at submit.

**Already on a team (REQ-T4).** Search **"Ravi"**.

- ✅ Charlie is **still in the results** — a friend who silently vanishes from
  search reads as a broken search
- ✅ Badged **ON A TEAM**, no **+** control, and the row reads *"Ravi Shah is
  already on a team in this ladder this season."*
- ✅ Tapping does nothing — he never enters your roster

**Wrong rating (REQ-K3).** Search **"Dubs"** and select **Chris Nolan** (5.0).

Note he is **not** in the recommended list — recommendations only ever contain
legal partners, so the ineligible case has to be reached by search. That's the
distinction the two lists are meant to draw.

- ✅ Red warning with the **server's own wording**:
  *"Partners must be within 0.5 NTRP of each other. These ratings are 3.5 and
  5.0 (a 1.5 spread)."*
- ✅ **No Send invite button** — you're blocked before the invite is spent

Select **Theo Vance** (3.5).

- ✅ Echo moves into a **"Your team"** card, team-name field, **Send invite**

> Marcus Reed and Bravo *do* appear in this list even though they're on a team.
> That's correct: REQ-T4 is one team **per ladder per season**, and their team
> is on the other test season's ladder. Inviting them here would legitimately
> succeed — use Echo so the two seasons stay independent.

### 1.4 Build a 2–4 player team (REQ-T1)
Teams aren't limited to two. With Echo already picked, add **two more** from
the list.

- ✅ The counter climbs **2 of 4 → 3 of 4 → 4 of 4**
- ✅ Your first pick is badged **MAIN**, the rest **ALT** — that's REQ-K4, the
  team's public rating is the higher of the two mains. Alternates play matches
  and win points for the team exactly the same.
- ✅ **Make main** on an ALT row swaps it into the main slot
- ✅ At 4 of 4 the remaining rows dim and the list says *"Your team is full at
  four. Remove someone above to swap one of these in."*
- ✅ The button pluralises: **Send 3 invites**

> **Why each pick takes a moment.** ±0.5 is **not transitive** — a 4.0 can
> partner a 3.5 and a 4.5, but those two can't be on the same team. So every
> pick is checked against you *and* against everyone already on the roster,
> through the same server function that guards registration. A refusal lands on
> the row you tapped, naming both players.

### 1.5 Send the invites
Give the team a name and send.

- ✅ Screen becomes **"Waiting on 3 partners"** (or *"your partner"* for two)
- ✅ Roster reads **you → main partner → alternates**, you **In** and the rest
  **Pending**
- ⚠️ The team stays **pending** until *every* invite is answered — with four
  players, one accept doesn't confirm it. Only when the last person answers
  (and at least two accepted) does the roster lock (REQ-T2).

### 1.6 The other side (REQ-E7)
Sign in as `theo.vance@volee.test`.

- ✅ Their Doubles screen shows the **invitation** with Accept / Decline
- ✅ Copy warns the roster locks for the season (REQ-T2)

Accept.

- ✅ Green banner: *"You're in — your team is locked in for the season."*
- ✅ Both accounts now read **"You're enrolled"**

---

## Part 2 — Ladder & standings (~4 min)

**Sign in as `marcus.reed@volee.test`** → Doubles enrollment.

- ✅ **"You're enrolled"**, roster shows Marcus Reed + Danny Cole, both **In**
- ✅ *"Your roster is locked for the season."*

Tap **Ladder**.

- ✅ Header leads with the **season name**, then **Mens · Charlotte**, then
  "3 teams · ranked by record, then sets, then games"
- ✅ Real records from the match already played:

```
1  Marcus Reed & Danny Cole      1-0   2-0
2  Ravi Shah & Theo Vance     0-0   0-0   "The goats"
3  Doubles Tester & Test Acct   0-1   0-2
```

> Worth noticing: Charlie & Echo rank **above** Test Acct even though both have
> zero wins. That's REQ-ST3 tiebreaker level 3 — **sets lost**, 0 versus 2. The
> chain is doing real work here, not just ordering by record.

- ✅ Your row highlighted purple with a **YOU** badge
- ✅ **Challenge** button on the opponent's row only
- ✅ Full names, not truncated

> Ties show as **T1** rather than two rows both reading "1". You'll only see
> that when records are level.

---

## Part 3 — Challenge → score → confirm (~8 min)

The most intricate flow, and the one I'd most want your eyes on.

### 3.1 Send (REQ-C1/C2)
Still as Alpha, tap **Challenge** on the other team.

- ✅ **Competitive vs Flex** is an explicit choice every time (REQ-C2), with
  copy saying Flex never affects standings
- ✅ Optional time and location

Pick Competitive and send.

### 3.2 Accept (REQ-C4)
**Sign in as `test18489@volee.test`** → Doubles → **Matches**.

- ✅ The challenge, marked **"They challenged you"**, with Accept / Decline

Accept.

### 3.3 Report the score (REQ-M1/M3)
Tap **Report score**. Test the validation deliberately:

| Enter | Expect |
|---|---|
| **6-4** then **6-3** | No third row. *"You win 2–0."* |
| Change set 2 to **3-6** | A **Tiebreak** row appears, with copy explaining it's a 10-point match tiebreak (REQ-M1) |
| **6-6** in any set | *"A set can't end level."* |
| A third set after a 2-0 | *"Someone already won in two sets…"* |
| Toggle **No-show or withdrawal** | Swaps to who-defaulted + reason, and says it adds no sets or games (REQ-M2) |

Submit a real score — say **6-4, 3-6, 10-8**.

### 3.4 Confirm (REQ-C5)

First, still as the reporter, go back to Matches.

- ✅ *"Score reported — waiting on them to confirm."*
- ✅ **No Confirm button** — you can't confirm your own report

**Sign in as `marcus.reed@volee.test`** → Matches.

- ✅ *"They reported a result. Does it look right?"* **with the set scores shown**
- ✅ **Confirm** and **Dispute**

**Check the scores read correctly from your side.** This is the one bug that
would silently record the wrong winner, so it's worth a careful look.

Confirm.

- ✅ Card becomes **FINAL** — *"Result confirmed and counted."*
- ✅ **Ladder** now reflects the new result

---

## Part 4 — Flex Play (~4 min)

Any account. Doubles enrollment → **Flex Play**.

- ✅ *"Flex matches don't need scores and never affect your ranking."* (REQ-FP1)
- ✅ Open requests listed with **Any level** / level tags and "Looking for N more"

### 4.1 Post one (REQ-OM1, NF1–NF4)
Tap **Post a match request**.

- ✅ Skill and gender are labelled as **who hears about it**, not who may play —
  worth checking that reads clearly
- ✅ **Any level** is its own toggle (REQ-NF2); turning it off requires picking
  at least one band
- ✅ **Approve who joins** switches first-to-fill → manual (REQ-OM3)

**Add a partner of the opposite gender** and watch for:

- ✅ *"This will be labelled a Mixed Doubles match."* — derived, never a control
  you set (REQ-NF4)

Post it, then sign in as another account.

- ✅ It appears in their feed, tagged **MIXED DOUBLES**
- ✅ Tap **I'm in** → *"You're on — the match is set."*
- ✅ It disappears from the feed (filled)

### 4.2 Rate limit
Post **4 requests** from one account.

- ✅ The fourth is refused: *"You already have 3 open match requests…"* (PRD F6)

---

## Part 5 — Notifications (~3 min)

Doubles enrollment → **Notifications**.

- ✅ Entries for what happened above — partner invites, challenges, score
  confirmations, Flex broadcasts
- ✅ Unread rows are bolder with a purple dot
- ✅ **Mark all read** clears them

> **Push does not fire yet.** `send-push` has never been deployed and APNs
> secrets aren't set, so nothing arrives on the lock screen. Everything is
> enqueued correctly and shows in-app — see §6.4 of the deviations doc.

**Cross-check while you're here:** every notification you see should be one you
should have received. Nothing about matches you weren't part of.

---

## Part 6 — The onboarding gender fix (~2 min)

Not doubles, but it shipped on this branch.

Fresh signup, either path:

- ✅ At "Which ladder do you play in?" **nothing is pre-selected**
- ✅ **Continue is greyed out at 50%** until you tap a ladder
- ✅ Tapping enables it

Previously "Boys"/"Mens" was pre-selected with Continue always enabled, so
tapping through wrote a *guessed* gender — and gender decides your ladder.

---

## Automated tests

```bash
cd "/Users/johndsouza/Desktop/Code/XCode/Volee"
xcodebuild -project Volee.xcodeproj -scheme Volee \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:VoleeUITests/DoublesUITests/testCompetitiveDoublesJourney test
```

```bash
cd "/Users/johndsouza/Desktop/Code/XCode/Volee"
xcodebuild -project Volee.xcodeproj -scheme Volee \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:VoleeUITests/DoublesUITests/testSocialDoublesJourney test
```

⚠️ **Run them one at a time.** Each signs in against live Supabase auth, and
back-to-back sign-ins get rate limited — `auth.userId` goes nil, the DEBUG
doubles row never renders, and the failure reads *"'Doubles enrollment' never
became reachable"*, which points at entirely the wrong thing. Both pass alone.

Unit tests are unaffected:

```bash
cd "/Users/johndsouza/Desktop/Code/XCode/Volee" && xcodebuild -project Volee.xcodeproj -scheme Volee -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:VoleeTests test
```

---

## What you can't test

| | Why |
|---|---|
| **Push notifications** | `send-push` not deployed, APNs secrets not set |
| **Season drip (REQ-R3)** | Written and idempotent, but no cron entry — switching on a job that messages real users is your call |
| **Junior doubles** | Adults-only by design in v1 |
| **Disputes** | Dispute parks the match out of standings and stops. No admin console exists |
| **Rate My Match** | Not built |

---

## Teardown

Re-running the staging script tears down every `@volee.test` doubles
account and rebuilds the world from scratch. It removes both test seasons and everything
cascading from them. **Do this when you're done** — those are real loginable
credentials.

```bash
cd "/Users/johndsouza/Desktop/Code/XCode/Volee" && supabase db query --linked -f supabase/seed/doubles_demo_stage.sql
```

The `test18489` profile I created for you stays — strip it separately if you
want.

---

## Part 7 — Rate My Match (REQ-F1, ~4 min)

Sign in as `marcus.reed@volee.test`, whose team has played and confirmed
matches, and open **Doubles enrollment**.

### 7.1 The prompt
- ✅ A **"How were your last N matches?"** card on the hub
- ✅ It says *"Only the Volee team sees this — it isn't shown to the other
  players"*
- ✅ Competitive matches are listed by opponent; Flex ones by venue, badged
  **Flex**
- ✅ At most three at a time — the rest surface as you answer

> The card sits **outside** the enrollment switch, so a player with no ladder
> at all still gets asked about the Flex matches they played (REQ-FP4).

### 7.2 Rating one
Tap **Rate**.

- ✅ **Send feedback is disabled** until you pick a star — stars are the only
  required field
- ✅ The tags are all about the **match**, never a player. That's the REQ-F1 /
  REQ-F2 line, and the server rejects any tag outside the list.
- ✅ Positive tags go green, negative ones terracotta
- ✅ The note is optional and caps at 500 characters

Pick 4 stars, two tags, and send.

- ✅ The sheet closes and that match **drops off the prompt**
- ✅ The header count goes down by one

### 7.3 It doesn't ask twice
Pull to refresh.

- ✅ The rated match doesn't come back
- ✅ Rating it again (via **Matches** → a confirmed match → **How was it?**)
  **replaces** your answer rather than erroring

### 7.4 What you can't do
- ✅ Only players who were in the match can rate it — the server refuses anyone
  else, and there's no path to a match you didn't play
- ✅ A match that's **reported but not confirmed** isn't rateable: REQ-C5 means
  it officially didn't happen until the other team agreed
- ✅ Your rating is invisible to everyone else. Sign in as an opponent — there
  is nowhere it appears.

> **Reading the results.** Ratings are private by design, so there's no screen
> for them. The operator query is:
>
> ```
> select * from public.doubles_match_rating_summary;
> ```
