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

### 2.1 REQ-E6b — inviting non-members: BUILT 2026-09-11 (SMS via the user's own Messages)

Tara 2026-09-11: pick friends from your contacts and a message goes out
asking them to join. `2026_09_11_friend_invites.sql` + `InviteFriendsView`.
Every profile has a six-character invite code (private `invite_codes` table since 2026-12-08). Invite Friends (Friends tab
header, the partner picker's empty state, the doubles ready card) opens the
iOS contact picker — no contacts permission, the app only receives the cards
tapped — and pre-fills a text in Messages with the code and the App Store
link (`app_settings.app_store_url`, editable from Settings → Admin; until
set, the text says "search for Volee on the App Store"). Sign-up has an
optional invite-code field; claiming it makes the two players friends and
notifies both. The server stores only the contact's name, a hash of the
digits and the last four, so the inviter can see who they've asked and who
has joined. Not built: matching by phone number at sign-up (we don't collect
phones) and auto-adding the newcomer to a team — the inviter picks them in
the normal friends-only picker once they're rated.

#### (was) NOT BUILT

**Spec:** partner selection may *"invite a non-member by email/SMS."*

**Why not:** this adds an **outbound contact channel** to an app with 12U users
on it. Combined with the COPPA exposure already flagged elsewhere, that needs a
product and privacy decision — not an engineering default.

**Action:** explicit yes/no, ideally with legal input.

### 2.2 REQ-C3 — assigned partners: LINEUPS, BOTH SIDES (updated 2026-09-09)

Both teams now name their pair. The challenger picks two on the send sheet
(`doubles_send_challenge(... p_players)`), the challenged team on accept, and
either side can swap a sub with **Change** on the card until a score is
reported (`doubles_set_lineup`). Pairs (two-player rosters) are never asked.
Still not enforced: that the two are the *primary* partners — any two
accepted members qualify, which is what "subs" means in practice.

Original note follows for history.

#### (was) NOT ENFORCED

**Spec:** *"Competitive challenges require both teams to field their assigned
season partners."*

**Why not:** who actually turned up is a **match-day fact no database can
observe**. Enforcing it server-side would be theatre.

**Where it belongs:** the score-reporting screen should ask who played. Not
built yet.

### 2.3 REQ-SB1–SB4 — sandbagger flagging: BUILT 2026-09-09 (review is manual)

`2026_09_09_doubles_sandbagger_flags.sql`. After a confirmed competitive
match, the Rate sheet offers the opposing players with a flag toggle and an
optional reason. Server rules: only opponents from a match you played, one
flag per (match, flagger, player), three flags per flagger per season, and a
flag from someone with fewer than three confirmed matches is stored with
weight 0 (PRD F8). Five weighted flags on one player in a season writes a
`doubles_admin_alerts` row. Nothing is player-visible (SB4): the tables and
the `doubles_sandbag_summary` view are service-role only.

Not built: outcomes (SB3) — PRD Q1's policy isn't written — and the SMS to
John's phone he asked for; there is no SMS provider on the project, so the
alert row is the inbox for now.

Original note follows for history.

#### (was) NOT BUILT

Phase 2 in the spec's own phasing, and blocked regardless: the PRD's own Q1/Q4
says the escalation ladder and appeal path *"need to be written before
launch"*, and notes you *"cannot ship the flag button without the policy behind
it."* Agreed.

### 2.4 REQ-F1 — "Rate My Match": BUILT

*Migration `2026_07_30_doubles_rate_my_match.sql` (20260730230000), applied
2026-08-07.*

The spec is one sentence — *"post-match feedback on the match experience"* —
so most of this is decisions:

**It rates the occasion, never a person.** REQ-F2 puts Rate My Opponent
explicitly out of v1, so the tag vocabulary is about the match: *Well matched ·
Close match · Easy to arrange · Great court · Started late · Mismatched level ·
Court problem*. None names or characterises another player. A tag that did
would ship REQ-F2 by accident, without the moderation and appeal policy a
player-visible reputation signal needs. The vocabulary is a CHECK constraint,
so a stale build can't write one either.

**Two occasions, because "post-match" needs a match.** A competitive match once
**both teams confirmed** (REQ-C5 — until then it officially didn't happen), and
a Flex request once **filled and past its start time**. Direct player-to-player
Flex challenges are left out: they have no fill or completion record, so *"did
this happen?"* is unanswerable and prompting would collect feedback on matches
that never took place. The occasion is modelled as exactly-one-of nullable FKs,
so adding them later is a column plus a widened check.

**Ratings are private to the rater.** RLS grants SELECT on your own rows and
nothing else; no aggregate is exposed to players. F2 being out of scope is one
reason, but the load-bearing one is that Volee has 12U users and a free-text
box other players can read is a harassment surface needing a moderation and
reporting policy behind it. Feedback only the operator reads needs none. The
operator reads `doubles_match_rating_summary`, granted to nobody.

**REQ-F2 is anticipated by one nullable column.** `about_player_id`: NULL means
the rating is about the match, set means it's about that player. Uniqueness
already reads "one rating per occasion per rater per subject", so Rate My
Opponent is a write path and a UI with no migration of existing rows.

**Also fixed in passing:** `team_confirmed` was an allowed notification kind
that nothing ever sent.

Surfaced twice — a prompt card on the doubles hub covering both shapes, and a
"How was it?" on a confirmed match in Matches. The hub card sits outside the
enrollment switch, so a player with no ladder still gets asked about the Flex
matches they played (REQ-FP4).

**Still open:** ratings can be changed but not withdrawn, and there is no
operator UI — `doubles_match_rating_summary` is a query, not a screen, because
no admin console exists anywhere in Volee (see REQ-C5).

**REQ-F2** — Rate My Opponent remains correctly out of scope.

---

## 3. Judgement calls on things the spec left open

Places the PRD is genuinely ambiguous. Each is one line to change.

### 3.0 REQ-ST2 — win RATIO, not wins (John 2026-09-10)

`2026_09_10_doubles_standings_win_ratio.sql`: rank by wins ÷ matches played
(0 for no matches), then wins, then the REQ-ST3 chain. No minimum-match
gate (REQ-ST5), so a 1-0 team sits above a 5-1 team until it plays again.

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

**REQ-T4 availability, and where it was missing.** `doubles_register_team`
always refused a partner who was already on a team, and
`doubles_recommended_partners` always filtered them out — but
`doubles_friend_candidates` (which the picker's *search* filters) had no
availability check, and `doubles_partner_eligible` took two player ids and no
ladder, so it structurally could not have one. Searching therefore offered a
taken friend, tapping them succeeded, and the refusal only arrived at "Send
invites" naming nobody: *"One of those players is already on a team in this
ladder."* Fixed in `2026_07_30_doubles_partner_availability.sql`:
`doubles_partner_eligible` takes an **optional** ladder (optional because
`doubles_register_team`'s pairwise loop asks the ladder-independent question and
reports availability better itself), and `doubles_friend_candidates` returns
`already_on_team` **flagged rather than filtered** — same reasoning as the
rating band, which that function also deliberately doesn't apply.

### 4.2 REQ-OM2 / REQ-E7 / REQ-R3 — an outbox, now drained to push (2026-09-11)

**Update 2026-09-11:** pg_net turned out to be available (just not installed).
`2026_09_11_doubles_push_dispatch.sql` installs it and adds a trigger on
`doubles_notifications` that posts each new row to the `send-push` edge
function (deployed v7, `verify_jwt = false`) with the `x-push-secret` header.
The secret lives in Vault as `push_shared_secret` and as the function secret
`PUSH_SHARED_SECRET`; rotate both together. Verified: a probe row produced a
200 `{"sent":0,"reason":"no_tokens"}` from send-push. Everything below this
line describing push as missing is historical.

#### (was) an outbox, not direct push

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
| **REQ-R4** — "Remind me next season" capture | ✅ | Remind-me list runs from the season tick (§6.2). |
| **REQ-E4** — track selection (Competitive / Flex / Both) | ✅ | Home card, 2026-09-29 (§6.0c). |
| **REQ-E12** — Flex-only enrollment | ✅ | Flex alert settings, 2026-09-29 (§6.0c). |
| **REQ-X2** — "Add Doubles" entry point | ✅ | Home card, Ladder tab switch and Challenges; the DEBUG row is gone. |
| **REQ-X6** — Singles → Flex one-tap opt-in | ✅ | 2026-09-29 (§6.0c). |
| **REQ-E11** — confirmation summary | ✅ | Rules digest added 2026-09-29; doubles is free. |
| **REQ-R5 / E8** — invites expire at close | ✅ | Swept hourly by `doubles_settle_stale_registrations` as well as enforced on read. See §5.1. |
| **REQ-S1** — three non-overlapping seasons/year | ⚠️ | Schema supports it; nothing enforces the count or non-overlap. |
| **A team that never confirms strands everyone on it** | ✅ **fixed** | Was: `pending` locked every member out of the season with no way out. Now settled by `doubles_settle_team` — see §5.1. |
| **REQ-R1** — registration opens one month prior | ⚠️ | Date fields exist; the one-month rule isn't enforced. |
| **REQ-S3** — prior seasons viewable read-only | ✅ | Past seasons screen, 2026-09-29. |

### 5.1 A team that never confirms strands everyone on it — FIXED

*Migration `2026_07_30_doubles_registration_settlement.sql` (20260730210000),
applied 2026-08-07.*

**The bug.** A team confirms only when **≥2 have accepted AND no invites are
still outstanding**. Until then it's `pending` — and `pending` was a trap,
because every `accepted` row already occupies its owner's REQ-T4
one-team-per-ladder slot (`doubles_team_members_one_team_per_ladder`, partial
on `status in ('invited','accepted')`). A pending team could not play and could
not be escaped: absent from `doubles_standings`, refused by
`doubles_send_challenge`, no cancel RPC, and no UI affordance anywhere.

Three ways in, all verified against production, **least** likely first:

| # | Path | Who was stuck |
|---|---|---|
| 1 | Every invited partner declines a 3–4 player team | Organiser |
| 2 | A pair's single partner declines | Organiser |
| 3 | **Anyone simply never answers** | Organiser **and everyone who accepted** |

Path 3 was the one that mattered, and it needed nobody to do anything wrong:
REQ-E8 expiry ran **on read** inside `doubles_respond_to_invite`, so an invitee
who never opened the app never expired; nothing swept it (`cron.job` held only
`auto_accept_stale_scores` and `weekly_activity_decay`); and the invitee may
never have been told at all, since notifications surface in-app only until
`send-push` is deployed (§4.2).

**The fix.** One decision point, `doubles_settle_team`, taking a pending team to
`confirmed` or `dissolved`. Two callers: `doubles_respond_to_invite` (paths 1
and 2 resolve the instant the last person answers) and
`doubles_settle_stale_registrations`, scheduled hourly at `:07` (path 3
resolves when registration closes). Both idempotent; the sweep is
exception-safe per team, mirroring `auto_accept_stale_scores`.

Five decisions inside it:

1. **A team with ≥2 accepted confirms without the silent member.** (John,
   2026-08-07.) REQ-T1's minimum is 2, so it's a legal team; dissolving would
   punish the people who answered for the one who didn't.
2. **Confirming promotes an alternate if expiry left fewer than two
   primaries.** If the silent member *was* the primary partner, REQ-K4's team
   rating would otherwise collapse to one player's.
3. **`dissolved` is a state, not a delete.** Deleting a pending team is
   permitted and leaves no debris, but also no trace for a player asking why
   they aren't on a team. The reader surface is small — `doubles_standings`
   already filters to `state in ('confirmed','withdrawn')` and every play path
   requires `confirmed`.
4. **Registration now actually closes on its stated date.** The sweep needs a
   trigger point, and season *state* alone isn't one — a season left in
   `registration_open` past `late_registration_ends_on` would strand teams
   indefinitely. Keying the sweep on the date while the RPCs keyed on state
   would race, so both now call `doubles_season_accepts_registrations`, which
   requires **state AND date**. This is a real behaviour change.
5. **`team_confirmed` was an allowed notification kind that nothing ever
   sent** — the client even has an icon for it. Only whoever answered last
   learned the team was set. Settlement now notifies the whole roster.

New kinds: `team_dissolved`, `invite_expired`.

**Verified against production**, all rolled back before applying: pair-decline
dissolves and frees the organiser immediately; all-decline dissolves; all-accept
still confirms and now notifies all four; 2-accepted-plus-one-silent confirms
through the sweep with the alternate promoted and the rating intact; the second
sweep is a total no-op; registering past the close date is refused while state
still reads `registration_open`; existing confirmed teams untouched.

**Still open:** nothing dissolves a team *mid-registration* on request — there's
no "cancel my registration" button. Settlement only fires on the last answer or
at close. Worth adding if organisers ask for it.

---

## 6. Blocked on decisions, not engineering

### 6.0 Admin console — BUILT 2026-09-10 (simple)

Settings → Admin, visible only to ids in `app_admins` (John's two accounts).
`2026_09_10_admin_console.sql`. Seasons: force a state, toggle calendar
management, shift every date by ±1/7/31 days (walk a season through its
life in minutes), launch a new season, run the daily tick now. Plus the
sandbagger summary and the alert inbox with acknowledge. All `admin_*` RPCs
check `app_is_admin()` server-side.

Admins also read across the 18+/U18 wall (`2026_09_10_admin_reads_all_brackets.sql`), and the Ladder tab's Browse sheet shows them the 18+ / Under 18 toggle so every ladder — orange, green, yellow, adult — is browsable. The shared `admin@volee.test` account is hidden from all other players (`profiles.is_hidden`).

### 6.0a Defect round 2026-09-15 (Kat/Thomas comments on the 07/28 list)

- 02: manager + 1 kid always allowed (floor is 1 regardless of billing).
- 03b: `family_notify_kids_turning_18()` runs daily but is **gated off**
  (`app_settings.kid_age_alerts`) until the transfer flow exists; Settings →
  Admin can preview who would be alerted (`admin_kids_turning_18`). Decision:
  convert, never deactivate.
- 04: "Save and continue later" always shown in the kid carousel; keeps the
  progress record and snoozes the resume prompt for 24h.
- 05: minimum age 7.
- D3: "Volee is free — no subscription" pill on Before You Play while
  `subscriptionsRequired` is false.
- D7: "Approve who joins" removed from the Flex post sheet; first to respond
  gets the spot. Server keeps manual mode, unused.
- D10: empty player search offers "Invite from your contacts".

### 6.0b Builds of 2026-09-18

- **Challenge expiry** (REQ-C4, F3): a `sent` doubles challenge expires when
  its proposed time passes or it is 7 days old; challenger team notified.
  `doubles_expire_stale_challenges`, every 30 minutes.
- **Server-side age guards**: DOB writes refuse under 7; a family `kid`
  can't be given an 18+ DOB, and an 18+ profile can't be added as a kid.
  Fires only when DOB changes, so legacy rows aren't wedged.
- **Account transfer** (defect 03b): `family_transfer` edge function +
  `2026_09_18_family_account_transfer.sql`. Owner enters the member's real
  email from Settings → Family (offered from 30 days before 18); the member
  resets their password, signs in, and accepts. An 18+ junior picks an NTRP
  on accept and is converted to the adult ladders. Probes:
  `tests/flows/family_transfer_probe*.py` (16/16). Turn on the parent alert
  in Settings → Admin now that this exists.
- `tests/flows/vh.py`: the API helper for multi-user probes now lives in
  the repo.

### 6.0c Builds of 2026-09-29 (the remaining Phase 1 gaps)

`2026_09_29_doubles_prd_gaps.sql`, `2026_09_29_flex_alert_local_time.sql`,
probe `tests/sql/doubles_prd_gaps.sql` (15 checks).

- **REQ-E4 track choice.** Home asks anyone not on a team "How do you want to
  play doubles?" (Competitive / Flex / Both), stored in
  `doubles_flex_prefs.track`. "Not now" hides it on that device.
- **REQ-E12 Flex alert settings** (`doubles_flex_prefs`): on/off, host levels,
  kind of match, distance, days, time of day, in the player's time zone.
  Applied by `doubles_flex_wants()` inside the Flex fan-out. No row = alerts
  exactly as before. Reached from the track choice and the bell on Flex Play.
- **REQ-X6** one-tap Flex: choosing Flex opens those settings pre-filled
  (own level ±0.5, own kind of match + mixed, 25 miles); Save.
- **REQ-E2c / E3 "Not sure yet."** A sign-up option that starts the player at
  3.0 with `ntrp_source = 'pending'`: singles works, Flex works, the
  competitive ladder refuses them until they rate themselves on the doubles
  screen (`rate_myself`). A NULL NTRP wasn't used because the app treats
  "has an NTRP" as "is an adult" in ~50 places.
- **REQ-FC2** from the ladder: a Flex chip on every other team's row picks
  one of its players and opens the player Flex challenge.
- **REQ-S3** Past seasons: closed and archived seasons, each ladder's final
  standings read-only.
- **REQ-E11** rules digest on the enrolled team card.
- **Cancel registration** (`doubles_cancel_registration`): the organiser
  withdraws a pending team, anyone else who accepted can step out.
- **Invites** can only be answered through `doubles_respond_to_invite`; the
  direct-update RLS policy that skipped expiry and settlement is gone.
- **Flex locations** now save the picked map pin (posts and both challenge
  types).
- **Flex alert times** are formatted in the recipient's time zone; they were
  UTC ("12:12am" for an evening match).
- **Privacy policy** (repo copy): no phone numbers; location with permission;
  invite hashes. The live Notion page still needs the same edit.

### 6.0d Decisions of 2026-09-30 (John)

- **Inactive teams (risk F3).** A team that declined a competitive challenge
  or let one expire, and hasn't accepted or played a match in 7 days, is
  listed below every active team with an "Inactive" pill. Record untouched;
  accepting or playing puts it straight back. Teams nobody challenged are
  never inactive, so REQ-ST5/ST6 hold for them. `doubles_team_inactive`,
  a trailing `inactive` column on `doubles_standings`, and a daily nudge
  (`doubles_nudge_inactive_teams`, once a week per team).
- **Unplayed teams (F11).** Win ratio, wins, then fewer losses, so 0-0 sits
  below any team with a win and above a winless team with losses.
- **NTRP range (K1).** Stays 2.0-5.0 in the app; the 2.5 floor was tried and
  reversed the same day. Column still allows 1.5-7.0.
- **Drip (R3).** All four stages send (push + in-app) for managed seasons;
  the 48-hour warning keys off the end of late registration.
- **REQ-X4 override:** not built, by choice. The rules it points at were
  never written and it is a sandbagging route.
- Skipped: D9 sign-up grid, junior doubles. Kids convert at season end.
  Sandbagger flags alert the admin only. Men's/Women's must be picked.
  No leaving a team after the edit window.

### 6.1 REQ-C5 — disputes escalate to an admin who doesn't exist

Both-teams confirmation works. A dispute no longer parks the match: since
`2026_08_11_doubles_dispute_reopens_score.sql` it deletes the reported score
and puts the challenge back to `played`, so either team can report again and
the other still confirms. There is no admin console anywhere in Volee, and
this is the honest behaviour for a two-party system without a referee.

**Open:** whether an admin surface is ever needed. Current position (John,
2026-09-09): probably not for v1 — an unresolvable dispute is a social
problem between four people, not a data problem.

### 6.1a Risk F7 — a team that never confirms: FIXED 2026-09-09

A reported doubles score is **confirmed automatically 24 hours after it was
filed** if the other team neither confirms nor disputes
(`2026_09_09_doubles_score_auto_confirm_24h.sql`, cron
`doubles_auto_confirm_stale_scores`, every 10 minutes — the same rule singles
has had since May). The report sheet says so before you submit, the reported
card counts down on both sides, and the team that let the clock run out gets
a "Score confirmed automatically" notification. Auto-confirmed rows carry
`confirmed_by = NULL`.

Still open from the same family: challenge **expiry** (a `sent` challenge
nobody answers stays `sent`; `expired` is never set) and decline limits (F3).

### 6.2 Season lifecycle — FRAMEWORK BUILT 2026-09-09, NOT STARTED

`2026_09_09_doubles_season_lifecycle.sql`. A season with
`lifecycle_managed = true` is moved by `doubles_season_tick()` (daily cron,
09:15 UTC): upcoming → registration_open → late_registration → active →
closed → archived, by date. Closing expires unanswered challenges, cancels
agreed-but-unplayed ones and tells every team (F15). The tick also runs the
REQ-R3 drip and the REQ-R4 "remind me" list. Calendar rules (30-day
registration window, close on start, 7-day late window, ~4 months, no
overlap per bracket) are enforced by trigger for managed seasons.

The season testers are on today is **unmanaged** and untouched.

**To start for real (release day):**

    select public.doubles_season_launch('Fall 2026', '2026-10-05');

That creates the season in `upcoming` (the pre-season) with a Mens and a
Womens ladder per existing region, and the tick takes it from there. Pass
`p_regions => array['Charlotte','Decorah']` to choose regions.

#### (was) No season data exists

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

### 6.5 The drip — scheduled via the season tick (2026-09-09)

`doubles_run_season_drip()` now runs from `doubles_season_tick()` whenever a
managed season is in a registration state. Until a managed season exists it
reaches nobody. Push delivery is still §6.4.

#### (was) not scheduled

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
