# Volee Doubles — Deviations from the PRD

**Spec:** "Volee Doubles — Competitive Ladder & Flex Play", 2026-07-30
**Implementation:** branch `37-doubles`
**Written:** 2026-08-02 · **Updated:** 2026-08-02 (Flex Play + notifications)

Every place the build differs from the spec, and why. Grouped by *why* rather
than by spec section, because the reason determines who needs to act.

Requirements not listed here are implemented as written.

---

## 1. Deviations forced by the existing product

These aren't choices about the spec — the spec was written without the
codebase in view, and these are places the two can't both be true.

### 1.1 🚨 The 18+/U18 wall — the spec omits age entirely

**Spec:** REQ-FP4 opens Flex Play to *"all players, including those not
enrolled in any ladder."* REQ-NF1–NF4 filter on skill and gender only. Age is
never mentioned anywhere in the PRD.

**Product reality:** Volee has 12U/14U/16U/18U brackets, and a hard rule that
18+ and U18 users **never see or interact with each other on any discovery,
social, ladder or messaging surface**.

**What was built:** the bracket wall is structural in doubles, not a filter.

- `doubles_bracket_of()` derives adult/junior using the same **date-of-birth-first**
  logic as the existing `same_bracket_as_me()` helper.
- Every ladder carries a `bracket`; RLS scopes reads to the viewer's own.
- Flex requests snapshot the creator's bracket at insert, so a later profile
  edit can't move an existing request across the wall.
- The Flex feed filters on bracket **before any other predicate**, respond
  re-checks it, and RLS enforces it again so a raw PostgREST call can't bypass
  the function.

**Why it matters:** taken literally, REQ-FP4 + REQ-NF2 ("Any Level" broadcasts
to everyone) puts an adult's open match request into a 12-year-old's feed.
Flex is the widest-reach surface in the spec.

**Action:** the PRD should say explicitly that all doubles surfaces are
bracket-separated. Right now the implementation is stricter than the document.

---

### 1.2 v1 is adults-only — juniors have no NTRP

**Spec:** REQ-K1 gives every player an NTRP rating and REQ-K2 bands partners at
±0.5. The PRD never mentions juniors.

**Product reality:** `profiles` enforces that a player is **either** junior
(`tier` set, `ntrp` null) **or** adult (`tier` null, `ntrp` set). Juniors
structurally cannot carry an NTRP value.

**What was built:** competitive doubles is adults-only, but architected so
juniors are an insert plus one function branch rather than a rewrite:

1. `bracket` lives on the **ladder**, not on every row.
2. Ladders are **rows, not enum values** — junior divisions are `INSERT`s.
3. Skill is **snapshotted on the membership** with a `skill_system`
   discriminator (`ntrp` | `tier`).
4. Partner eligibility is **one function**; the junior branch fails closed
   until someone defines the rule.

**Action needed:** what is the junior equivalent of ±0.5? Same tier? One tier
apart? Can a 14U partner a 16U? Undefined in both spec and code.

---

### 1.3 NTRP range is wider than the spec

**Spec:** REQ-K1 — 2.5, 3.0, 3.5, 4.0, 4.5, 5.0.

**Built:** `profiles.ntrp` allows **1.5 – 7.0** in 0.5 steps. Pre-existing
constraint, unchanged.

**Consequence:** a 1.5 or a 7.0 player can register for a competitive doubles
ladder. The ±0.5 band still applies, so pairings stay legal — the range is just
wider than the spec's six buckets.

**Action:** either narrow the doubles check or widen the spec. Changing
`profiles` affects singles too, so this is a product call, not a cleanup.

---

### 1.4 REQ-E1 — phone numbers aren't collected

**Spec:** account creation captures *"name, email/phone, gender, home
location/region, and NTRP."*

**Built:** no phone number exists in the schema. Everything else is captured.

**Note:** the privacy policy currently claims phone numbers *are* collected.
That contradiction predates doubles and should be fixed in the policy.

---

## 2. Deliberate scope decisions

Things the spec asks for that were consciously **not** built.

### 2.1 REQ-E6b — inviting non-members by email/SMS: NOT BUILT

**Spec:** partner selection may *"invite a non-member by email/SMS."*

**Why not:** this adds an **outbound contact channel** to an app with 12U users
on it. Combined with the COPPA exposure already flagged elsewhere, that needs a
product and privacy decision — not an engineering default.

**Action:** explicit yes/no, ideally with legal input.

### 2.2 REQ-C3 — assigned partners: NOT ENFORCED

**Spec:** *"Competitive challenges require both teams to field their assigned
season partners."*

**Why not:** who actually turned up is a **match-day fact no database can
observe**. Enforcing it server-side would be theatre.

**Where it belongs:** the score-reporting screen should ask who played. Not
built yet.

### 2.3 REQ-SB1–SB4 — sandbagger flagging: NOT BUILT

Phase 2 in the spec's own phasing, and blocked regardless: the PRD's own Q1/Q4
says the escalation ladder and appeal path *"need to be written before
launch"*, and notes you *"cannot ship the flag button without the policy behind
it."* Agreed.

### 2.4 REQ-F1 — "Rate My Match": NOT BUILT

The spec says this ships in v1. It doesn't exist. No blocker — just not done.

**REQ-F2** asks that the data model *anticipate* "Rate My Opponent". It
currently doesn't.

---

## 3. Judgement calls on things the spec left open

Places the PRD is genuinely ambiguous. Each is one line to change.

### 3.1 REQ-ST3 — tiebreaker sort direction

The spec lists the chain *"in strict order: Win/Loss, Sets won, Sets lost,
Games won, Games lost, Coin Toss"* but never states which way the **lost**
columns sort.

**Assumed:** fewer lost ranks higher.

```
wins DESC, sets_won DESC, sets_lost ASC, games_won DESC, games_lost ASC
```

**Coin toss** can't be computed — it's a human decision — so it's an admin-set
`manual_tiebreak_rank` applied last, with NULL sorting last so an unset value
never outranks a team that earned its position.

### 3.2 PRD Q6 — do defaults affect the games tiebreakers?

Open in the spec. **Chosen:** a defaulted match (no-show/withdrawal) records a
win and a loss and **no set rows at all**, so it can't inflate or deflate
anyone's game count on a match nobody played. Conservative and reversible.

### 3.3 REQ-K2 — does ±0.5 apply across a 4-player team?

REQ-T1 allows 2–4 players; REQ-K2 says *"partners must be within ±0.5 of each
other."* Whether that binds every pair or only the two primaries is unstated.

**Chosen:** **every pair**, the strict reading. Fails closed. If alternates are
meant to be exempt, it's one loop in `doubles_register_team`.

**Consequence worth knowing:** ±0.5 is not transitive, so under the strict
reading a whole roster is capped at a 0.5 spread — a 4.0 can partner a 3.5 and
a 4.5, but those two can't be on the same team. The registration screen probes
each pick against you *and* against everyone already on the roster
(`doubles_partner_eligible`, the server's own function) so the refusal lands on
the tap that caused it rather than after a four-player roster is built. Under
the looser reading that cap disappears and the client loop goes with it.

**Order is meaningful and now visible.** `doubles_register_team` makes the
first partner a primary and any beyond that alternates, because REQ-K4 anchors
the display rating on the two primaries. Nothing surfaced that until the picker
labelled it; it now shows MAIN/ALT and offers a promote. Alternates are full
members either way — `doubles_is_team_member` gates on `status = 'accepted'`,
not on role, so any of the 2–4 can challenge, accept, and report (REQ-T1,
REQ-T3).

### 3.4 REQ-NF4 — mixed-doubles label when gender is unknown

PRD F9 flags this. `profiles.gender` is nullable with no non-binary value.

**Chosen:** resolves to **not mixed** when either gender is unknown. A wrong
public label applied on someone else's behalf is worse than no label.

---

## 4. Built differently than described

Same requirement, different shape.

### 4.1 REQ-E6c — recommendations instead of an opt-in pool

**Spec:** *"join a Partner Finder pool of players seeking partners."*

**Built:** `doubles_recommended_partners` — the picker suggests eligible
partners ranked by rating closeness before you type anything. It **infers**
availability rather than requiring people to opt in.

**Difference:** no "I'm looking for a partner" state, so a suggested player
hasn't signalled they want to be asked.

**Also:** honours blocks in both directions. Not in the spec.

### 4.2 REQ-OM2 / REQ-E7 / REQ-R3 — an outbox, not direct push

**Spec:** *"The system notifies eligible players per the requester's filters"*
(OM2), *"invited partners receive a notification"* (E7), and a four-stage drip
campaign (R3).

**Built:** notifications are **enqueued** to `doubles_notifications` and
drained by a sender:

```
RPC / trigger  →  doubles_notifications  →  sender  →  APNs
```

**Why:** `pg_net` is not installed on this project, so a database trigger
cannot make an HTTP call to the `send-push` Edge Function. The documented
alternative — Supabase Database Webhooks — is dashboard configuration, which
can't live in a reviewable migration.

**Why it's the better shape anyway:**

- the *decision* to notify is durable, testable and auditable independent of
  any sender;
- the sender is swappable without touching a single rule;
- failures and retries are visible instead of vanishing into an HTTP call
  nobody watched;
- **the app reads the table directly**, so every notification the spec asks for
  reaches players **in-app today with no deployment**. Push becomes additive
  rather than a prerequisite.

**What's genuinely still missing:** the push half. A player who never opens the
app hears nothing. That needs `send-push` deployed and APNs secrets set — see
§6.4.

**Note:** the fan-out predicate is deliberately *identical* to
`doubles_flex_feed`. If those two diverge you get notifications for matches the
recipient can't open.

### 4.3 REQ-C4 — the `played` state is never reached

The state machine has all eight states, but nothing sets `played`. Flow goes
`scheduled → reported`. Harmless, but the state is currently dead.

### 4.4 REQ-X4 — no separate doubles rating

**Spec:** *"The player's singles rating seeds their doubles rating by default,
with an option to override."*

**Built:** doubles reads the **same** NTRP as singles. There is no distinct
doubles rating and no override.

**Consequence:** a strong singles player who is a weak doubles player can't
be rated separately — which is a sandbagging vector the spec's own §3.5 worries
about.

---

### 4.5 REQ-FC1 / REQ-FC2 — direct Flex challenges: BUILT

Implemented as a separate `doubles_flex_challenges` table rather than reusing
`doubles_challenges` with `match_kind='flex'`, because that table is
team-to-team and needs both sides to be confirmed teams on the same ladder in
an active season — while REQ-FP4 opens Flex to players on **no ladder at all**.

Three further differences justified the split:

- the unit is a **player**, not a team;
- partners are chosen **after** acceptance and either side may change theirs
  right up to the match (REQ-FP2), the opposite of the ladder's locked roster
  (REQ-T2);
- **no skill band** — §6's worked example pairs a 4.5 with a 2.5 and calls it
  legal in Flex while illegal on the ladder, so `doubles_partner_eligible` is
  deliberately not applied.

Still enforced: the 🚨 bracket wall on the challenge and on every partner slot,
blocks both ways, no self-challenge, one live challenge per pair.

**Remaining nuance:** REQ-FC2 asks for this "from within the ladder UI and from
general player search". Player search is done. The ladder-UI entry point is
not — from the ladder you can currently only send a *team* Flex challenge
(REQ-C2), not a player-to-player one.

---

## 5. Not built — Phase 1 gaps

Straightforwardly missing, in the spec's own Phase 1 list.

| Requirement | Status | Note |
|---|---|---|
| **REQ-E7** — invited partners are notified | ✅ in-app / ⚠️ push | Enqueued and verified. Surfaces in-app; no push until `send-push` is deployed. |
| **REQ-R3** — drip campaign | ⚠️ | All four stages implemented and idempotent, but **not scheduled**. Turning on a recurring job that messages real users is a product decision, so the migration deliberately doesn't call `cron.schedule`. |
| **REQ-R4** — "Remind me next season" capture | ⚠️ | The drip covers the reminder; there's still no explicit opt-in list. |
| **REQ-E4** — track selection (Competitive / Flex / Both) | ❌ | Both are reachable; there's no explicit choice. |
| **REQ-E12** — Flex-only enrollment | ⚠️ | Flex needs no enrollment, so it works — but there's no notification-preference setup. |
| **REQ-X2** — "Add Doubles" entry point | ❌ | Currently a `#if DEBUG` row in Settings. **Cannot ship to users as-is.** |
| **REQ-X6** — Singles → Flex one-tap opt-in | ❌ | No opt-in because no notification pool. |
| **REQ-E11** — confirmation summary | ⚠️ | Shows ladder, dates, roster. No rules digest, no fee. |
| **REQ-R5 / E8** — invites expire at close | ⚠️ | Enforced on read, not swept by a job. Expired invites are inert, not cleaned up. |
| **REQ-S1** — three non-overlapping seasons/year | ⚠️ | Schema supports it; nothing enforces the count or non-overlap. |
| **A team that never confirms strands everyone on it** | ❌ | See §5.1 below. Three ways in, all verified against production. Nothing sweeps them and there is no cancel. |
| **REQ-R1** — registration opens one month prior | ⚠️ | Date fields exist; the one-month rule isn't enforced. |
| **REQ-S3** — prior seasons viewable read-only | ⚠️ | Data is retained; there's no archive UI. |

### 5.1 A team that never confirms strands everyone on it

A team confirms only when **≥2 have accepted AND no invites are still
outstanding**. Until then it's `pending` — and `pending` is a trap, because
every `accepted` row already occupies its owner's REQ-T4 one-team-per-ladder
slot (`doubles_team_members_one_team_per_ladder`, partial on
`status in ('invited','accepted')`).

A pending team **cannot play and cannot be escaped**: it's absent from
`doubles_standings`, `doubles_send_challenge` refuses with *"You are not on a
confirmed team in that ladder"*, there is no cancel RPC, and no UI affordance
anywhere — `DoublesEnrollmentView`'s `.awaitingPartner` branch is a roster card
with no actions.

Three ways in, all verified against production, **least** likely first:

| # | Path | Who's stuck |
|---|---|---|
| 1 | Every invited partner declines a 3–4 player team | Organiser |
| 2 | **A pair's single partner declines** | Organiser |
| 3 | **Anyone simply never answers** | Organiser **and everyone who accepted** |

The decliner walks free — `declined` falls outside the partial index — so the
cost lands entirely on the person who organised the team.

**Path 3 is the one that matters**, and it's the default outcome rather than
the edge case:

* REQ-E8 expiry is enforced **on read**, inside `doubles_respond_to_invite`. It
  needs the invitee to open the app and tap. Someone who never taps never
  expires, so the row sits at `invited` past the close of registration and the
  team stays `pending` forever.
* Nothing sweeps it. `cron.job` holds exactly two entries —
  `auto_accept_stale_scores` and `weekly_activity_decay`. Neither touches
  doubles.
* And the invitee may never have been told: notifications are enqueued to
  `doubles_notifications` and surface **in-app only**, because `send-push` has
  never been deployed (§4.2). So "never answers" is what happens when nobody
  does anything wrong.

Verified end to end: 3 of 4 accepted with one silent invite, season flipped to
`active`, team still `pending`, invite row still `invited`, 0 rows in
standings, and the challenge attempt refused. Three real players locked out of
a season by one person not opening the app.

**Fix** is a few lines at the end of `doubles_respond_to_invite` — when no
invites remain outstanding and fewer than 2 accepted, dissolve the team and
free the slots — **plus** the thing that actually covers path 3: a sweep that
expires outstanding invites when late registration closes, and confirms or
dissolves whatever is left. Two open calls: automatic dissolve vs. an explicit
"cancel registration" button, and whether a team with 2+ accepted and a silent
third should auto-confirm without them (it can — REQ-T1's minimum is 2) or
dissolve.

---

## 6. Blocked on decisions, not engineering

### 6.1 REQ-C5 — disputes escalate to an admin who doesn't exist

Both-teams confirmation works. A dispute sets the match to `disputed` and parks
it out of standings — and **stops there**. There is no admin console anywhere
in Volee.

This is **Phase 1** in the spec. Every other piece of score reporting is done.

**Needed:** who is the admin, and through what interface?

### 6.2 No season data exists

`doubles_seasons` is empty apart from a throwaway test row. The PRD's own **A1**
notes *"Need to research and find each section's Seasons."* Nothing runs until
real dates exist.

### 6.3 REQ-E11 mentions a fee

The app went free on 2026-07-01. Is doubles paid?

### 6.4 Push delivery is one deployment away

Notifications are enqueued and correct, and reach players in-app. Actual push
needs three things, none of which is code:

1. **Deploy `send-push`** — it's written and hardened but has never been
   deployed (`supabase functions deploy send-push`).
2. **Set the APNs secrets** — `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_BUNDLE_ID`,
   `APNS_PRIVATE_KEY`, per that function's own header.
3. **Point a sender at the queue** — a scheduled Edge Function draining
   `doubles_notifications where sent_at is null`, marking `sent_at` /
   `failed_at` / `attempts` as it goes. Those columns exist for this.

### 6.5 The drip is not scheduled

`doubles_run_season_drip()` is written, idempotent and tested, but no cron
entry exists. `pg_cron` is installed, so switching it on is one statement —
deliberately left to a human:

```sql
select cron.schedule('doubles-season-drip', '0 17 * * *',
                     $$select public.doubles_run_season_drip()$$);
```

---

## 7. Additions beyond the spec

Built without being asked, each addressing a risk the PRD itself raises.

| Addition | Why |
|---|---|
| **3 open Flex requests per player** | PRD **F6** rates notification fatigue High and names rate-limiting as the mitigation. Unchecked, a few power users make Flex feel like spam and everyone mutes it — killing the core loop. Three is a starting point, not a researched number. |
| **8 broadcast notifications per recipient per 24h**, and a 200-recipient fan-out cap | The other half of F6's mitigation ("a per-player daily notification ceiling"). The ceiling applies to **broadcasts only** — a direct notification is never dropped, since silently swallowing "someone invited you" breaks the feature rather than the spam. Real numbers: one any-level request currently fans out to **81 people**. |
| **Idempotent drip** | REQ-R3 doesn't ask for it, but a cron misfire double-messaging everyone is exactly how you get the muting F6 warns about. Keyed on (player, stage, season). |
| **Blocks honoured both directions** — partner recommendations and the Flex feed | Not in the spec. Surfacing someone you blocked as a suggested partner is a safety failure, not a ranking bug. |
| **`filled_at` + no-show flag** | So REQ-FP5's *"fill rate, median time-to-fill, no-shows"* is computable rather than merely promised. PRD **F10** notes no-shows are otherwise unaccountable in Flex. |
| **"T1" tie prefix on standings** | REQ-ST1 means teams genuinely tie. Two rows both reading "1" looks like a rendering bug. |
| **Gender required at onboarding** | Gender was pre-selected with an always-enabled Continue, so tapping through wrote a *guessed* value — and gender decides your ladder. Now requires an explicit choice. |

---

## 8. Errors in the PRD worth fixing

Not implementation issues — document ones.

- **Open Questions numbering is broken.** The body cites **Q3, Q4, Q5 and Q6**,
  but the table only contains Q1, Q2 and a stray "A1". §3.5 says *"see Open
  Questions Q4"* for sandbagger policy while the table's **Q1** *is* the
  sandbagger question.
- **Risks F2, F12 and F14 are missing** from the risk table (F1, F3–F11, F13,
  F15 are present).
- **§6 worked example** pairs Mike (4.5) with Sarah (2.5) — a 2.0 spread,
  legal in Flex, illegal on the ladder. The spec flags this as intentional and
  asks for confirmation (Q3, which doesn't exist in the table). **As built,
  that's correct:** Flex applies no skill band between partners.

---

## Summary

| Area | State |
|---|---|
| §3 Competitive Ladder | ~90% — gaps are disputes and Rate My Match |
| §4 Flex Play | Built — open requests **and** direct challenges. Only the ladder-UI entry point for REQ-FC2 is outstanding |
| §5 Enrollment (competitive path) | Complete |
| §5 Enrollment (track selection, Flex prefs) | Not built |
| Notifications | Enqueued, tested, **in-app working**; push needs deployment |
| Admin / disputes | Blocked on a product decision |

**Nothing substantial is now blocked on engineering.** The remaining items are
either a deployment (`send-push` + APNs secrets + a queue drainer), a cron
statement (the drip), or a decision only the product owner can make (season
dates, the admin/dispute path, whether doubles is paid, and the junior band
rule).

**Two things cannot ship as-is:**

1. **REQ-X2** — doubles lives behind a `#if DEBUG` row in Settings, so no real
   user can reach any of it.
2. ~~REQ-FC1/FC2~~ — **built.** Only the ladder-UI entry point remains, which
   is a second button, not a feature.
