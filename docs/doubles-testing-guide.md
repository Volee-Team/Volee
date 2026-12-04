# Doubles — Testing Guide

Everything on branch `37-doubles`, built from an **empty world** in the order
that makes each step possible. About **50 minutes** end to end.

Every ✅ is something that should be true. If one isn't, that's a bug — the
part number is enough to report it.

> **Do the parts in order.** Unlike a demo script, this starts with nothing:
> Part 3 needs the teams from Part 1, Part 6 needs the match from Part 4.
> Skipping ahead leaves you on an empty screen wondering if it's broken.

---

## Setup

### 1. Wipe and create fresh accounts

```bash
cd "/Users/johndsouza/Desktop/Code/XCode/Volee" && supabase db query --linked -f supabase/seed/doubles_fresh_start.sql
```

This deletes every doubles test account and all doubles data, then creates
twelve brand-new accounts, their friendships, one season and its ladders — and
**nothing else**. No teams, no matches, no Flex, no notifications, no ratings.
You build all of it.

Expect: **15 accounts · 16 friendships · 1 season · 2 ladders · 0 teams · 0
matches · 0 flex · 0 ratings · 0 real accounts touched.**

> 🚨 That last number matters. This runs against **production**, which has real
> users on it. Everything destructive is scoped to `@volee.test`, a reserved
> non-routable TLD no real signup can hold. If it's ever anything but 0, stop.

> **The other script.** `doubles_demo_stage.sql` does the opposite — it
> pre-builds a populated world with standings, mid-flow states and rateable
> matches. Use that one when you want to *look* at the feature (screenshots,
> showing someone), this one when you want to *drive* it.

### 2. Build and run

```bash
cd "/Users/johndsouza/Desktop/Code/XCode/Volee" && xcodebuild -project Volee.xcodeproj -scheme Volee -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build
```

Then run from Xcode.

### 3. Getting to doubles

**Home → the Doubles card** (or the Ladder tab → Doubles).

> That row used to be `#if DEBUG`, which compiled doubles out of every
> TestFlight and App Store build. It's open now, so testers on the
> `37-doubles` branch can reach it. Settings is a holding place rather than
> the final home — REQ-X2 still wants a real entry point in the navigation.

### The accounts

**Every password is the shared test password (in `tests/.test_password`, not committed)**

Inviting non-members (2026-09-11): Friends tab → person-plus icon, or the empty state in Register for Doubles. On a simulator Messages isn't available, so the text goes to the share sheet instead. A friend enters your code in the **Invite code** field on Sign Up; you're friends immediately.

`admin@volee.test` is the admin account: sign in, Home → gear → scroll to **Admin** (above Sign Out) for the season console (2026-09-10).

| Email | NTRP | Their friends |
|---|---|---|
| `jonah.frye@volee.test` | 3.5 | **Captain 1** — Ravi, Sam, Luca, Noah, Chris |
| `marcus.reed@volee.test` | 3.5 | **Captain 2** — Danny, Theo, Owen, **Ravi**, Chris, Elena |
| `ravi.shah@volee.test` | 3.5 | Friends with **both captains** — Jonah takes him first |
| `sam.ellis@volee.test` | 3.5 | Jonah's team |
| `luca.moretti@volee.test` | 3.5 | Jonah's team |
| `danny.cole@volee.test` | 3.5 | Marcus's team |
| `theo.vance@volee.test` | 3.5 | Marcus's team |
| `owen.pike@volee.test` | 3.5 | Marcus's team |
| `noah.brandt@volee.test` | 3.5 | Spare — stays free |
| `alex.doyle@volee.test` | 3.5 | Spare — stays free |
| `chris.nolan@volee.test` | **5.0** | The ±0.5 rejection |
| `elena.ruiz@volee.test` | 3.5 W | Womens — mixed Flex |

One season, **Fall 2026**, open for registration. One season on purpose: with
two open at once the enrollment screen resolves to whichever starts later and
you can't tell which ladder you just joined.

---

## Part 1 — Jonah builds a four-player team (~12 min)

**Sign in as `jonah.frye@volee.test`** → Home → the Doubles card.

### 1.1 The enrollment screen
- ✅ **Fall 2026**, registration open
- ✅ **Mens · Charlotte** already chosen — the app picks your ladder from your
  profile rather than asking (REQ-E5/X3)
- ✅ Says *"Teams are 2–4 players, all within 0.5 NTRP of each other"*
- ✅ Season dates and a register-by date

### 1.2 Your friends
Tap **Register for doubles**. Don't type anything.

- ✅ **Ravi, Sam, Luca, Noah** — closest rating first, each tagged **Same
  rating**
- ✅ **Chris is not here.** He's a friend, but at 5.0 he isn't a legal partner,
  and this list only ever contains people you can actually pick.
- ✅ **Only friends.** Registration never shows the player directory — there
  are 3.5 Mens accounts on this ladder you aren't friends with, and none of
  them appear.

### 1.3 The ±0.5 refusal (REQ-K3)
Search **"Chris"** and tap **Chris Nolan**.

- ✅ He's findable by search even though he's not recommended — that's the
  difference between the two lists
- ✅ Refused in the server's own words: *"Partners must be within 0.5 NTRP of
  each other. These ratings are 3.5 and 5.0 (a 1.5 spread)."*
- ✅ He doesn't join your roster

Clear the search.

### 1.4 Build the team (REQ-T1)
Tap **Ravi Shah**, then **Sam Ellis**, then **Luca Moretti**.

- ✅ The counter climbs **2 of 4 → 3 of 4 → 4 of 4**
- ✅ Your **first** pick (Ravi) is badged **MAIN**, the rest **ALT**
- ✅ **Make main** on an ALT row swaps it into the main slot
- ✅ The **×** removes someone and the counter drops
- ✅ At 4 of 4, Noah dims and the list says *"Your team is full at four. Remove
  someone above to swap one of these in."*
- ✅ The button pluralises: **Send 3 invites**

> **Why each pick pauses.** ±0.5 is **not transitive** — a 4.0 can partner a
> 3.5 and a 4.5, but those two can't be on the same team. So every pick is
> checked against you *and* against everyone already on your roster. Everyone
> here is 3.5, so nothing is refused; the pause is the check happening.
>
> **MAIN vs ALT** is REQ-K4 — the team's public rating is the higher of the two
> MAINs. Alternates play matches and win points for the team exactly the same.

Name it **Ad Court Kings** and send.

- ✅ Screen becomes **"Waiting on 3 partners"**
- ✅ Roster reads **you → main partner → alternates**, you **In**, the rest
  **Pending**

### 1.5 Answering (REQ-E7/E8)
Sign in as `ravi.shah@volee.test`.

- ✅ An **invitation** with Accept / Decline, and the whole roster
- ✅ It says the roster locks *once everyone has answered* — **not** that
  accepting locks it. On a 3–4 player team it doesn't.

Accept. Then sign in as `sam.ellis@volee.test` and accept.

- ✅ Sign back in as Jonah: still **pending**, still waiting on Luca. Two
  accepts don't confirm a team that has an outstanding invite.

Sign in as `luca.moretti@volee.test` and accept.

- ✅ *"You're in — your team is locked in for the season."*
- ✅ Jonah shows **You're enrolled**, roster locked, four names

---

## Part 2 — Marcus builds the second team (~8 min)

**Sign in as `marcus.reed@volee.test`** → Doubles → **Register for
doubles**.

### 2.1 A friend who's already taken (REQ-T4)
- ✅ Your friends list shows **Danny, Theo, Owen** — but **not Ravi**. He
  joined Jonah's team in Part 1, and this list only holds people you can pick.

Search **"Ravi"**.

- ✅ He's **still in the results** — a friend who silently vanishes from search
  reads as a broken search
- ✅ Badged **ON A TEAM**, with **no + control**, and the row reads *"Ravi Shah
  is already on a team in this ladder this season."*
- ✅ Tapping does nothing — he never enters your roster

Clear the search.

### 2.2 Build and confirm
Pick **Danny, Theo, Owen**. Name it **Court Reporters** and send.

Accept as each of `danny.cole@`, `theo.vance@`, `owen.pike@`.

- ✅ Two confirmed four-player teams on the ladder

### 2.3 The dead end that isn't one any more (optional, ~3 min)
Sign in as `noah.brandt@volee.test` — the spare — and register with **Ravi**.

- ✅ Refused: Ravi is already on a team this season

Instead, have Noah invite **just Alex Doyle**, then sign in as
`alex.doyle@volee.test` and **decline**.

- ✅ Alex sees *"Declined. That team didn't have enough players, so it wasn't
  entered."*
- ✅ Noah is back to **Register for doubles** and can try someone else
  immediately

> Before this branch, that stranded Noah for the whole season with no cancel
> and no way out.

---

## Part 3 — Start the season

Challenges require a **running** season — `doubles_send_challenge` refuses
otherwise, by design: you shouldn't be playing ladder matches before the season
starts. Registration is done, so start it:

```bash
cd "/Users/johndsouza/Desktop/Code/XCode/Volee" && supabase db query --linked "update public.doubles_seasons set state='active' where name='Fall 2026'; update public.doubles_ladders set state='active' where state='open';"
```

Back in the app as Marcus → **Ladder**.

- ✅ The header names the **season** — *Fall 2026* — and its state. Two seasons
  produce two identically-labelled "Mens · Charlotte" ladders, so without this
  you can't tell which one you're on.
- ✅ Both teams listed, **0–0**, yours highlighted
- ✅ Rosters read **"Marcus Reed, Danny Cole, Theo Vance & Owen Pike"** —
  commas then a final "&", because ampersands all the way stops reading as a
  team
- ✅ Any team can be challenged regardless of position (REQ-C1)

---

## Part 4 — Challenge → score → confirm (~10 min)

### 4.1 Send (REQ-C1/C2)
Still Marcus → Ladder → **Ad Court Kings** → **Challenge**.

- ✅ Date, place and a message
- ✅ Competitive vs Flex — Flex between two ladder teams is never scored

Send a competitive one.

- ✅ It appears under **Matches** as **Pending**, with **Cancel** and no
  Accept — only the challenged team can answer

### 4.2 Accept (REQ-C4)
Sign in as `jonah.frye@volee.test` → **Matches**.

- ✅ **Accept / Decline**, and the message you sent

Accept.

### 4.3 Report the score (REQ-M1/M3)
Still Jonah → **Report score**.

- ✅ Columns are named **"Jonah Frye & Ravi Shah +2"** and the opponents — not
  "US" and "THEM". With four people on court, "us" is ambiguous the moment
  someone other than you fills the form in.
- ✅ Enter **6-4** and **3-6** → a **third row appears** labelled **Tiebreak**,
  with *"Sets are split, so the third is a 10-point match tiebreak"*
- ✅ Enter **10-8** — the result line names your team, not "you"
- ✅ Try **6-6** in a set → *"A set can't end level."*
- ✅ Win both sets and enter a third → *"Someone already won in two sets, so
  there's no third set."*
- ✅ Toggle **No-show or withdrawal** → the picker names both teams, and says a
  default adds no sets or games

Submit a real score.

- ✅ *"The other team confirms this before it counts."* — and **no** Confirm
  button on your own report

### 4.4 Confirm (REQ-C5)
Sign in as `marcus.reed@volee.test` → Matches.

- ✅ *"They reported a result. Does it look right?"* with **the actual score**,
  not a blind yes
- ✅ **Confirm** and **Dispute**

Confirm.

- ✅ *"Result confirmed and counted"*
- ✅ Ladder standings have moved

> **Dispute works but goes nowhere** — there's no admin console anywhere in
> Volee (REQ-C5, still open). Don't tap it unless you want a stuck match.

### 4.5 An alternate can act (REQ-T1/T3)
Sign in as `owen.pike@volee.test` — an **alternate** on Marcus's team.

- ✅ Same ladder, same team, same Matches list
- ✅ He can **send a challenge**, **accept** one and **report a score**

> Membership grants this, not role. The record belongs to the team.

---

## Part 5 — Flex Play (~6 min)

Flex is casual: no scores, no standings, no points (REQ-FP1), and open to
**everyone**, including players with no ladder at all (REQ-FP4).

### 5.1 Post one (REQ-OM1, NF1–NF4)
Marcus → **Flex Play** → post.

- ✅ Date, duration, place, level filter, gender filter, first-to-fill vs
  manual approval
- ✅ Add **Elena Ruiz** as your partner → it flips to **Mixed** live, because
  REQ-NF4 derives that from the pair's genders

### 5.2 Join one
Sign in as `sam.ellis@volee.test` and tap **I'm in**.

- ✅ You're asked to **pick a partner** — Flex is doubles, so joining alone
  wouldn't fill it
- ✅ Unlike a ladder roster, this partner is **per match** and never locked
  (REQ-FP2)
- ✅ After joining, the match **still appears** under your matches. It leaves
  the open feed, which is correct, but it doesn't vanish.

### 5.3 Rate limit
Post several in a row.

- ✅ Eventually refused in the server's own words

---

## Part 6 — Rate My Match (REQ-F1, ~5 min)

Needs the confirmed match from Part 4.

**Sign in as `marcus.reed@volee.test`.**

### 6.1 The prompt
- ✅ On the hub: **"How was your match?"**, naming your opponents
- ✅ *"Only the Volee team sees this — it isn't shown to the other players."*

> The card sits outside the enrollment switch on purpose: a player with **no
> ladder** still gets asked about the Flex matches they played.

### 6.2 Rate it
Tap **Rate**.

- ✅ **Send feedback is disabled** until you pick a star — stars are the only
  required field
- ✅ Every tag is about the **match**, never a player. That's the line between
  REQ-F1 and REQ-F2 (Rate My Opponent, deliberately not in v1), and the server
  rejects any tag outside the list.
- ✅ Positive tags go green, negative terracotta
- ✅ The note is optional and stops at 500 characters

Pick 4 stars, two tags, send.

- ✅ The sheet closes and the prompt disappears
- ✅ Pull to refresh — it doesn't come back

### 6.3 Also on the match itself
**Matches** → the **Final** match → **How was it?**

- ✅ Same sheet
- ✅ Rating again **replaces** your answer rather than erroring

### 6.4 What you can't do
- ✅ A match that's **reported but not confirmed** can't be rated — REQ-C5
  means it officially didn't happen until the other team agreed. Report a
  second score and check the prompt doesn't offer it.
- ✅ Your rating is invisible to everyone else. Sign in as Jonah — there is
  nowhere it appears.

> **Rating a Flex match** can't be reached by hand: a Flex request is only
> rateable once it's filled *and* its start time has passed, and you can't
> create one in the past. To test it, fill one in Part 5 then age it:
>
> ```
> update public.doubles_flex_requests set scheduled_for = now() - interval '2 hours' where state = 'filled';
> ```

> **Reading results.** Ratings are private by design, so there's no screen.
> ```
> select * from public.doubles_match_rating_summary;
> ```

---

## Part 7 — Notifications (~3 min)

Marcus → **Notifications**.

- ✅ Entries for everything you did — partner invites and responses,
  challenges, scores reported and confirmed, Flex activity
- ✅ **Team confirmed** appears for everyone on the roster, not just whoever
  answered last
- ✅ The list scrolls clear of the tab bar and the last row is tappable

> ⚠️ **In-app only.** No push is delivered — `send-push` has never been
> deployed and APNs secrets are unset. Notifications are enqueued correctly;
> nothing sends them. Don't test by waiting for your phone to buzz.

---

## Part 8 — Gender is required at signup (~2 min)

Sign out and start a **new** account.

- ✅ On the gender step, **nothing is pre-selected**
- ✅ **Next is disabled** until you choose

> Gender decides which ladder you're eligible for, and a pre-selected default
> meant people shipped whatever the first option was. It is **not** enforced
> `NOT NULL` in the database on purpose — the family-signup path inserts the
> profile before flipping `is_managing_parent`, and a NOT NULL would break it.

---

## Automated tests

Three UI tests drive the real app against real Supabase. They expect the
**staged** world, not this empty one — run `doubles_demo_stage.sql` first.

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
> ⚠️ They **consume state**. Re-run the staging script afterwards.

---

## What can't be tested by hand

| Thing | Why | How to check it instead |
|---|---|---|
| **The registration sweep** | Only fires when a season closes | `update public.doubles_seasons set state='active' where name='Fall 2026';` then `select * from public.doubles_settle_stale_registrations();` |
| **Push delivery** | `send-push` isn't deployed | Read `doubles_notifications` directly |
| **The drip campaign** | Written and idempotent, but never scheduled | `select public.doubles_run_season_drip();` |
| **Disputes** | Reachable, but no admin console exists | — |
| **Juniors** | Adults-only by decision; the junior branch fails closed | — |

---

## Starting over

Re-run the fresh-start script. It tears down before it builds, so it's the
reset as well as the setup:

```bash
cd "/Users/johndsouza/Desktop/Code/XCode/Volee" && supabase db query --linked -f supabase/seed/doubles_fresh_start.sql
```
