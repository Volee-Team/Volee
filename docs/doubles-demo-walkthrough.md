# Volee Doubles — Demo Walkthrough

A screenshot run showing the whole doubles feature. **~15 minutes**, 12 shots.

The data is staged so every screen already has something real on it — no empty
states, no placeholder names, nothing on screen that says "test".

> **Note for whoever you're showing this to:** doubles is behind a debug flag
> and is **not** in the App Store build. It's complete on the backend and
> reachable in development builds only.

---

## Before you start

```bash
cd "/Users/johndsouza/Desktop/Code/XCode/Volee"
git checkout 37-doubles && git pull
```

Build and run from Xcode (Debug). **Simulator screenshots look cleaner than
device ones** — the status bar reads a tidy 9:41 with full signal.

**Getting to doubles:** Settings (gear, top-right of Home) → scroll down →
**Doubles (in development)** → **Doubles enrollment**.

### The staged world

**Fall 2026** — running now, four teams, three matches already played:

| # | Team | Players | W-L | Sets |
|---|---|---|---|---|
| 1 | **Baseline Bandits** | Dubs Alpha & Dubs Bravo | 2-0 | 4-1 |
| 2 | **Net Prophets** | Test Acct & Doubles Tester | 1-1 | 2-2 |
| 3 | **Topspin Doctors** | Dubs Echo & Dubs Foxtrot | 0-2 | 1-4 |
| 4 | **Court Jesters** | Dubs Hotel & Dubs India | 0-0 | 0-0 |

**Winter 2027** — open for registration, for the signup demo.

### Accounts

| Login | Password | Who |
|---|---|---|
| `dubs.alpha@volee.test` | `VoleeDubs!Alpha26` | **Main account** — Baseline Bandits, top of the ladder |
| `dubs.charlie@volee.test` | `VoleeDubs!Charlie26` | **Unenrolled** — for the signup demo |
| `dubs.foxtrot@volee.test` | `VoleeDubs!Foxtrot26` | Topspin Doctors |
| `dubs.echo@volee.test` | `VoleeDubs!Echo26` | Topspin Doctors |
| `dubs.delta@volee.test` | `VoleeDubs!Delta26` | 5.0 — the ineligible-partner example |
| `dubs.juliet@volee.test` | `VoleeDubs!Juliet26` | **Never on a team, five friends** — the 2–4 team demo |
| `test18489@volee.test` | *(yours)* | Net Prophets |

---

# The run

## Shot 1 — Signing up

**Sign in as `dubs.charlie@volee.test`** → Doubles enrollment.

📸 **The enrollment card.** Shows **Winter 2027**, registration open, with
**Mens · Charlotte** already selected — the app picks your ladder from your
profile rather than asking.

> *Talking point:* nobody chooses a ladder. Gender and rating come from the
> profile, and the server rejects any other choice anyway.

## Shot 2 — Finding a partner

Tap **Register for doubles**. Don't type anything.

📸 **Your friends** — eligible partners, closest rating first, each tagged
**Same rating** or **0.5 apart**.

> *Talking point:* every name here is already a legal partner. It filters on
> rating band, ladder, who's already taken, friendship, and blocks in both
> directions. Registration is friends-only — it never hands a new signup a list
> of strangers.

## Shot 3 — The guardrail

Search **"Dubs"**, select **Dubs Delta** (5.0).

📸 **The rejection**, in the app's own words:
> *"Partners must be within 0.5 NTRP of each other. These ratings are 3.5 and
> 5.0 (a 1.5 spread)."*

> *Talking point:* this is checked **before** the invite goes out, so you never
> waste one — and the message names both ratings rather than just refusing.
> Delta doesn't appear in the recommended list at all; you had to go looking.

## Shot 3b — A team of four (REQ-T1)

**Sign in as `dubs.juliet@volee.test`** → Doubles enrollment → **Register for
doubles**. Juliet is never on a team and has five eligible friends, so the
picker is always fresh.

Tap three friends in turn.

📸 **The roster at 4 of 4** — you badged **MAIN** with your first pick, the
other two **ALT**, remaining friends dimmed, and the button reading **Send 3
invites**.

> *Talking point:* a season team is **2 to 4 players**, not a pair. All of them
> can challenge, accept and report — the record belongs to the team. The two
> **MAIN** players set the rating you're seeded and matched on; the alternates
> are who you call when someone can't make a Saturday.
>
> *Second talking point:* each pick pauses for a beat because ±0.5 is checked
> against **everyone already on the roster**, not just you. A 4.0 can partner a
> 3.5 and a 4.5 — but those two can't play together, and you find that out on
> the tap rather than after building the whole team.

**Afterwards**, clear Juliet's pending team so the demo resets:

```bash
cd "/Users/johndsouza/Desktop/Code/XCode/Volee" && supabase db query --linked "delete from public.doubles_teams t where t.state = 'pending' and exists (select 1 from public.doubles_team_members m join public.profiles p on p.id = m.player_id where m.team_id = t.id and p.display_name = 'Dubs Juliet');"
```

## Shot 4 — The ladder

**Sign in as `dubs.alpha@volee.test`** → Doubles enrollment → **Ladder**.

📸 **Standings.** Four teams, season named at the top, your row highlighted
with a **YOU** badge, and *"1 challenge waiting on you"*.

> *Talking point:* ranked by record, then sets, then games — the league's
> tiebreaker rules, computed rather than entered.

## Shot 5 — Sending a challenge

Tap **Challenge** on **Court Jesters**.

📸 **The challenge sheet** — Competitive vs Flex, a proposed time, a court.

> *Talking point:* every challenge picks a type. Competitive counts toward the
> ladder; Flex is just a game. Any team can challenge any other — no
> "within three places" restriction.

## Shot 6 — Your matches

Back out → **Matches**.

📸 **The list.** Two things are live at once: a challenge from **Topspin
Doctors** waiting on you to accept, and a score from **Net Prophets** waiting
on you to confirm.

## Shot 7 — Confirming a score

On the Net Prophets card:

📸 **The confirmation prompt** — *"They reported a result. Does it look right?"*
with the set scores and **Confirm / Dispute**.

> *Talking point:* the team that reports **cannot** confirm their own result.
> The other side has to agree before it counts.

## Shot 8 — Entering a score

Accept the **Topspin Doctors** challenge, then tap **Report score**.

Type **6-4** in set 1 and **3-6** in set 2.

📸 **The third row appearing** — labelled **Tiebreak**, with copy explaining
it's a 10-point match tiebreak.

> *Talking point:* the form follows the league's format. The decider only
> appears when the first two sets are split, and it's a tiebreak, not a set.
> Try **6-6** and it refuses — a set can't end level.

## Shot 9 — Flex Play

Back out → **Flex Play**.

📸 **The feed** — open matches with **Any level** / level tags, locations,
and how many more players are needed.

> *Talking point:* the casual side. No scores, no ranking impact, different
> partner every time, and open to anyone — you don't need to be on a ladder.

## Shot 10 — Mixed doubles

📸 **The Mixed Doubles tag** on Charlie & Gigi's request.

> *Talking point:* the app works that out from who's playing. It isn't a
> setting anyone picks.

## Shot 11 — Posting a match

Tap **Post a match request**.

📸 **The filters** — level, gender, and whether you approve who joins.

> *Talking point:* these decide **who hears about it**, not who's allowed to
> play. And there's a cap on how many you can have open, so the feature can't
> turn into spam.

## Shot 12 — Notifications

Back out → **Notifications**.

📸 **The list** — partner invites, challenges, score confirmations, match
requests.

> *Talking point:* everything is recorded and delivered in-app today. Push
> notifications are one deployment step away — the queue and the rules are
> done.

---

## Good questions, honest answers

**"Is this live?"**
The backend is live in production. The app side is behind a debug flag, so it
isn't in the App Store build yet.

**"Can juniors use it?"**
Not yet, deliberately. Adults use NTRP ratings and juniors use a different
system, so the junior skill rules need defining. The database is built so
adding them is configuration, not a rewrite. Adults and under-18s never see
each other anywhere in doubles.

**"What's left?"**
Push delivery (a deployment), an admin view for disputed scores, and a proper
entry point in the app. Everything else is built and tested.

**"Why is Court Jesters below a team that lost twice?"**
Good catch, and worth raising with product. The league's tiebreaker order is
record, then **sets won** — Topspin Doctors have won a set, Court Jesters
haven't played. It follows the rules as written; whether that's *intended* for
an unplayed team is a genuine question.

---

## Resetting between runs

Accepting a challenge or confirming a score consumes it. To put everything
back:

```bash
cd "/Users/johndsouza/Desktop/Code/XCode/Volee" && supabase db query --linked -f supabase/seed/doubles_demo_reset.sql
```

That wipes and rebuilds. Ask me to re-run the full stage after it.

## Teardown

When you're done demoing — these are real accounts with passwords written down:

```bash
cd "/Users/johndsouza/Desktop/Code/XCode/Volee" && supabase db query --linked "delete from public.doubles_seasons where id in ('da11a000-0000-4000-8000-000000000001','da11a000-0000-4000-8000-000000000002'); delete from public.doubles_flex_requests where created_by in (select id from auth.users where email like 'dubs.%@volee.test'); delete from public.doubles_notifications; delete from public.profiles where id in (select id from auth.users where email like 'dubs.%@volee.test'); delete from auth.users where email like 'dubs.%@volee.test';"
```
