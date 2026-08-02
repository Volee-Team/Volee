# Volee Doubles — Deviations from the PRD

**Spec:** "Volee Doubles — Competitive Ladder & Flex Play", 2026-07-30
**Implementation:** branch `37-doubles`
**Written:** 2026-08-02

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

### 4.2 REQ-OM2 — a feed, not notifications

**Spec:** *"The system notifies eligible players per the requester's filters."*

**Built:** eligibility is a **feed the client pulls** (`doubles_flex_feed`).
The predicate is correct and complete; nothing pushes it.

**Why this shape:** when notifications are wired, they should target exactly
this predicate — keeping it in one function avoids duplicating it in the
sender.

**Missing:** the actual push. See §5.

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

## 5. Not built — Phase 1 gaps

Straightforwardly missing, in the spec's own Phase 1 list.

| Requirement | Status | Note |
|---|---|---|
| **REQ-E7** — invited partners are notified | ❌ | Invites work; **nothing notifies anyone**. You only find out by opening the app. Biggest functional gap. |
| **REQ-R3** — drip campaign | ❌ | No scheduled notifications at all. |
| **REQ-R4** — "Remind me next season" capture | ⚠️ | Copy says we'll let you know; there's no list and no sender. |
| **REQ-E4** — track selection (Competitive / Flex / Both) | ❌ | Both are reachable; there's no explicit choice. |
| **REQ-E12** — Flex-only enrollment | ⚠️ | Flex needs no enrollment, so it works — but there's no notification-preference setup. |
| **REQ-X2** — "Add Doubles" entry point | ❌ | Currently a `#if DEBUG` row in Settings. **Cannot ship to users as-is.** |
| **REQ-X6** — Singles → Flex one-tap opt-in | ❌ | No opt-in because no notification pool. |
| **REQ-E11** — confirmation summary | ⚠️ | Shows ladder, dates, roster. No rules digest, no fee. |
| **REQ-R5 / E8** — invites expire at close | ⚠️ | Enforced on read, not swept by a job. Expired invites are inert, not cleaned up. |
| **REQ-S1** — three non-overlapping seasons/year | ⚠️ | Schema supports it; nothing enforces the count or non-overlap. |
| **REQ-R1** — registration opens one month prior | ⚠️ | Date fields exist; the one-month rule isn't enforced. |
| **REQ-S3** — prior seasons viewable read-only | ⚠️ | Data is retained; there's no archive UI. |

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

---

## 7. Additions beyond the spec

Built without being asked, each addressing a risk the PRD itself raises.

| Addition | Why |
|---|---|
| **3 open Flex requests per player** | PRD **F6** rates notification fatigue High and names rate-limiting as the mitigation. Unchecked, a few power users make Flex feel like spam and everyone mutes it — killing the core loop. Three is a starting point, not a researched number. |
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
| §3 Competitive Ladder | ~90% — gaps are notifications, disputes, Rate My Match |
| §4 Flex Play | Built; notifications are a feed rather than push |
| §5 Enrollment (competitive path) | Complete |
| §5 Enrollment (track selection, Flex prefs) | Not built |
| Notifications (REQ-R3, E7, OM2 push) | **Not built at all** — the largest gap |
| Admin / disputes | Blocked on a product decision |

**The single biggest functional gap is notifications.** Partner invites,
drip campaigns and open-match broadcasts are all specified and none of them
send anything. Every underlying predicate exists and is tested; what's missing
is a sender.
