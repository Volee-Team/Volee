# Volee study guide — how the whole app works

Work through this with the code open. Each lesson says what to read, the ideas
that matter, something safe to try, and practice questions with hidden answers.
Plan on 10–12 hours for all of it. Lessons 1, 3, 5 and 9 are the ones an
interviewer is most likely to dig into.

> **The database is production.** Real players are in it. Everything under
> "Try it" is read-only or rolls itself back. Never run an `update`, `delete`
> or `insert` you wrote yourself against it while studying.

| # | Lesson | Time |
|---|---|---|
| 0 | The map | 30 min |
| 1 | How a Supabase app is put together | 60 min |
| 2 | Accounts, sign-in and families | 60 min |
| 3 | Players, ladders and the 18+/U18 wall | 75 min |
| 4 | Singles challenges | 60 min |
| 5 | Scores, Glicko-2 and seasons | 75 min |
| 6 | Friends, messages and safety | 40 min |
| 7 | Competitive doubles | 75 min |
| 8 | Flex Play | 40 min |
| 9 | Notifications and push | 50 min |
| 10 | Subscriptions and Apple's webhook | 50 min |
| 11 | Admin, security and testing | 60 min |
| 12 | The ML forecasts | 20 min |
| 13 | Put it together | — |

---

## Lesson 0 — The map (30 min)

**What Volee is.** An iPhone app for local tennis ladders. Players challenge
each other, play, report the score, and move up or down a ladder for their
city, gender and level. Adults and juniors are kept completely apart. Doubles
adds season teams and casual "Flex" matches.

**The two halves.**

* **The app** — Swift and SwiftUI, in `Volee/`. It draws screens and asks the
  server for things. It decides almost nothing that matters.
* **The backend** — Supabase: a Postgres database, sign-in, file storage, and
  small server programs called edge functions. The rules live here.

**Repo layout.**

| Folder | What's in it |
|---|---|
| `Volee/Views/` | One file per screen (about 55) |
| `Volee/ViewModels/` | State shared across screens: sign-in, notifications, doubles |
| `Volee/Data/` | "Repositories": the only code that talks to Supabase |
| `Volee/Models/` | Plain data shapes: `Profile`, `Challenge`, `Match`, `Doubles` |
| `supabase/migrations/` | Every database change, one dated SQL file each (about 100) |
| `supabase/functions/` | Edge functions: `send-push`, `sign-in`, `storekit_notifications`, … |
| `tests/sql/`, `tests/flows/` | Database checks and multi-user scripts |
| `VoleeTests/`, `VoleeUITests/` | Unit tests and simulator tests |
| `docs/` | The doubles spec deviations, legal text, this guide |
| `CLAUDE.md` | The product rules. Read it once, start to finish. |

**Try it.** Open `CLAUDE.md` and read "Safety Rules", "Tier & Ladder System"
and "Score Reporting". Then open `Volee/Views/MainView.swift` and find the
four tabs.

<details><summary>Q1. Why does the app "decide almost nothing that matters"?</summary>

Anyone can take the app apart and call the server directly. So every rule that
protects players or fairness (who can challenge whom, who can see a minor, who
won) is enforced in the database. The app repeats some rules only to show a
helpful message before the server refuses.
</details>

<details><summary>Q2. A new screen needs a list of players. Which folder does the network call go in?</summary>

`Volee/Data/`, in a repository. Views call repositories; they don't call
Supabase themselves.
</details>

---

## Lesson 1 — How a Supabase app is put together (60 min)

**Read:** `Volee/SupabaseClient.swift`, `Volee/Data/ChallengeRepository.swift`
(skim), `supabase/migrations/2026_06_19_*` (pick two).

**Five ideas carry the whole backend.**

1. **Tables.** `profiles`, `challenges`, `matches`, `friendships`, `messages`,
   `doubles_*`. A profile row's `id` is the same as the signed-in user's id.
2. **Row-level security (RLS).** Each table has policies that say which rows a
   signed-in user may read or write. The app talks to the database directly,
   so RLS is the lock on the door. `auth.uid()` is "who is asking".
3. **RPCs.** Database functions the app calls by name, such as
   `report_match_result`. A function marked `SECURITY DEFINER` runs with full
   rights, so it must check `auth.uid()` itself. Multi-step rules live here so
   they happen all at once or not at all.
4. **Triggers and cron.** A trigger runs when a row changes (a new
   notification row sends a push). Cron jobs run on a timer (scores
   auto-confirm, seasons tick, ratings decay).
5. **Edge functions.** Small server programs for things the database can't or
   shouldn't do: calling Apple, changing someone's login email, hiding emails
   during sign-in.

**Migrations.** Every change to tables, policies or functions is a dated SQL
file. The live database is the truth; the files are the record of how it got
there.

**Try it.** In `supabase/migrations/2026_09_29_doubles_prd_gaps.sql`, find the
line that drops a policy, and read the comment above it.

<details><summary>Q1. What goes wrong if a table has RLS turned off?</summary>

Anyone with the app's public key can read or change every row. The June 2026
security pass found this kind of hole: open challenges, including a child's
court and time, were readable without signing in.
</details>

<details><summary>Q2. Why is `SECURITY DEFINER` dangerous?</summary>

The function ignores RLS. If it trusts an id passed in by the caller instead
of checking `auth.uid()`, any user can act as any other. `perform_season_reset`
once let any user wipe every rating.
</details>

<details><summary>Q3. Why did invites stop being answerable by a direct table update?</summary>

The update policy let a player set their own invite to `accepted`, skipping the
function that checks expiry and settles the team. The policy was dropped so the
function is the only way in.
</details>

---

## Lesson 2 — Accounts, sign-in and families (60 min)

**Read:** `Volee/ViewModels/AuthViewModel.swift`, `supabase/functions/sign-in`,
`Volee/Data/FamilyRepository.swift`, the "Family Plan" section of `CLAUDE.md`.

**Sign-in.** You can type an email or a username. An email signs in directly.
A username goes to the `sign-in` edge function, which looks up the email on the
server and returns only a session. The app never learns anyone's email.

**Families.** One adult owns a family and can manage kids.

* The owner has a normal account with an email and password.
* Each kid has a real account with a made-up email
  (`username@kid.volee.local`) and a password nobody sees. The parent's phone
  switches into the kid's account from a picker.
* A **managing parent** doesn't play. They have no ladder, no rating and no
  tutorial.

**Turning 18.** A family member who is old enough can be handed their own
account: the parent enters the member's real email (the `family_transfer` edge
function), the member signs in and accepts. Their profile, record and friends
go with them.

**Try it.** Read `VoleeTests/SmokeTests.swift` for the family price test.

<details><summary>Q1. Why does username sign-in need an edge function?</summary>

Looking up an email from a username must happen with full rights. If the app
could call that lookup, anyone could harvest emails. The edge function does the
lookup and hands back a session, not the email.
</details>

<details><summary>Q2. Why do kids get a real account at all?</summary>

Everything else (ladders, challenges, RLS) is keyed on "the signed-in user".
Giving a kid a real account means none of that needs a special case.
</details>

<details><summary>Q3. Why is a managing parent a special case in so many places?</summary>

They have no NTRP and no tier. Code that says "no NTRP means junior" would
treat them as a child, so they're excluded by name wherever brackets are
worked out.
</details>

---

## Lesson 3 — Players, ladders and the 18+/U18 wall (75 min)

**Read:** `Volee/Models/Profile*.swift`, `Volee/Views/LadderView.swift` (the
`sameLadder` and `normalizeCity` parts),
`supabase/migrations/2026_09_25_junior_to_adult_at_season_end.sql`.

**Two kinds of player.**

| | Junior | Adult |
|---|---|---|
| Level | `tier` 1–6: Orange, Green, Yellow × Recreational, Competitive | `ntrp` 2.0–5.0 |
| Gender word | Boys / Girls | Mens / Womens |
| Extra split | Yellow ball splits by age group, worked out from date of birth | none |

A profile is one or the other, never both. Both share one hidden `rating`
number that Glicko-2 moves. The raw number is never shown.

**A ladder is** city + gender + level (+ age group for yellow ball). Each is
ranked separately. City names are cleaned up first, so "Atlanta GA" and
"Downtown ATL" are the same ladder.

**The wall.** Adults and under-18s never see or contact each other: not on
ladders, search, nearby players, open challenges, messages or doubles. One
function, `profile_is_minor`, answers "is this a minor?" and RLS, the challenge
gate, nearby players and doubles all use it.

**Moving up.** A junior who turns 18 finishes the season they're in as a
junior. When it ends, the app asks for their NTRP level
(`AdultTransitionView`), and they become an adult. Until they answer, nobody
can challenge them.

**Try it.** Run `tests/sql/junior_to_adult_at_season_end.sql` with
`supabase db query --linked -f`. It changes test accounts inside a transaction
and rolls back. Read the 12 checks.

<details><summary>Q1. Why is the wall one function instead of a check in each place?</summary>

Before it was one function, three places disagreed. A junior who turned 18
disappeared from juniors' view on their birthday but still had no adult rating,
so they were stuck in between. One definition can't drift.
</details>

<details><summary>Q2. Why work out the age group from date of birth on every read?</summary>

A stored age group goes stale the day someone has a birthday. Deriving it means
it's always right, and there's nothing to update.
</details>

<details><summary>Q3. Two juniors in different cities want to play. What has to be true?</summary>

They must be accepted friends. Juniors on the same ladder can challenge
directly; across ladders the friend gate applies.
</details>

<details><summary>Q4. Why can't the app just leave an unrated adult's NTRP empty?</summary>

About fifty places in the app read "has an NTRP" as "is an adult". An adult
with no NTRP would be shown junior screens. So "not sure yet" starts at 3.0
and is marked `pending` instead.
</details>

---

## Lesson 4 — Singles challenges (60 min)

**Read:** `Volee/Models/Challenge.swift`, `Volee/Views/SendChallengeView.swift`,
`RespondToChallengeSheet.swift`, `ChallengeDetailView.swift`,
`Volee/Views/Components/MatchReminderPicker.swift`.

**Two kinds.** A **direct** challenge goes to one player and needs a time and
a place. An **open** challenge is posted for anyone on your side of the wall
to pick up.

**The life of a challenge** (`challenges.status`):

```
pending ──accept──► accepted ──play──► score_pending ──confirm──► completed
   │                   │
   ├─decline─► declined└─cancel─► cancelled
   └─suggest new time─► counter_offered ──accept──► accepted
```

A counter offer goes back to the *other* player as pending. Either player can
cancel, even after accepting.

**Who may challenge whom** is checked by a trigger,
`enforce_challenge_friend_gate`: adults freely, juniors if on the same ladder
or friends, never across the wall.

**Reminders** are local notifications scheduled on the phone, counted back from
the match time. If the match time has passed, there's nothing to schedule, so
the picker says so instead of showing dead rows.

**Try it.** Read `VoleeUITests/RespondPresetCapture.swift` to see how a test
drives the Respond sheet.

<details><summary>Q1. Why is the friend gate a database trigger and not just an app check?</summary>

The app check gives a nice "Add as friend?" prompt. The trigger is what
actually stops a challenge sent by someone calling the server directly.
</details>

<details><summary>Q2. A tester said the reminder rows "wouldn't click". What was really happening?</summary>

The challenge's proposed time was already past, so every reminder would fire in
the past and the rows were disabled on purpose. The bug was the missing
explanation, not the taps.
</details>

<details><summary>Q3. Why are reminders local instead of sent from the server?</summary>

They're personal and tied to one device, and they must fire even with no
network. The server doesn't need to know you want a nudge at 8 PM.
</details>

---

## Lesson 5 — Scores, Glicko-2 and seasons (75 min)

**Read:** `Volee/Views/ReportMatchView.swift`, `supabase/rpc/glicko2_math.sql`,
`report_match_result` in the migrations, "Match Formats" in `CLAUDE.md`.

**Reporting.** After the scheduled time, one player enters the score. The other
confirms or disputes. If they do nothing for 24 hours, a cron job confirms it.
Formats `bestOf3`, `proSet` and `fast4` are ranked; `unstructured` is not.

**Glicko-2 in one paragraph.** Every player has a rating (how good), a
deviation or RD (how unsure we are) and a volatility (how erratic). Before a
match, two ratings give a win chance. After it, the winner goes up and the
loser goes down, and the size of the move depends on how surprising the result
was and how unsure we were. New players have a big RD, so they move fast.

**Decay.** A weekly job nudges inactive players' ratings down after a
four-week grace period and widens their RD, so an old rating counts for less.

**Seasons.** Singles seasons are four months, starting March 1, July 1 and
November 1. Wins and losses on the profile are career totals; the home card
shows the season record.

**Try it.** Run `tests/sql/glicko2_glickman_worked_example.sql`. It checks the
math against the worked example in Glickman's paper.

<details><summary>Q1. Why does a new player's rating move more than a veteran's?</summary>

Their RD is large: we know little about them, so each result tells us a lot.
As they play, RD shrinks and the moves get smaller.
</details>

<details><summary>Q2. Why auto-confirm a score after 24 hours?</summary>

Otherwise a loser could block a result forever by never confirming.
</details>

<details><summary>Q3. Why validate the math against a published example?</summary>

Glicko-2 has many steps and it's easy to get one subtly wrong. A known input
with a known answer proves the whole chain.
</details>

<details><summary>Q4. The score entry warns on a mismatch but doesn't block. Why?</summary>

Real matches end oddly (retirements, agreed formats). The rule is "trust the
user": block only what can't be stored, warn on the rest.
</details>

---

## Lesson 6 — Friends, messages and safety (40 min)

**Read:** `Volee/Data/FriendshipRepository.swift`, `MessageRepository.swift`,
`SafetyRepository.swift`, `Volee/Services/LocationManager.swift`.

* **Friends** are requests that get accepted. They unlock cross-ladder junior
  challenges, doubles partners and messaging.
* **Messages** are allowed only between friends or two players with a match
  arranged, and never across the wall. The database function `can_message`
  decides.
* **Blocks and reports** hide a player both ways and flag them to admins.
* **Nearby players** uses the phone's location (with permission, to about
  100 m), stored in `player_locations`, and filtered by the wall.

<details><summary>Q1. Why gate messaging at all?</summary>

The app has players as young as seven. An open inbox is the most direct way
for a stranger to reach a child.
</details>

<details><summary>Q2. The privacy policy said "we don't collect geolocation". Why did that have to change?</summary>

The app does store an approximate location for nearby players. A policy has to
describe what the code actually does.
</details>

---

## Lesson 7 — Competitive doubles (75 min)

**Read:** `docs/doubles-spec-deviations.md` (the best single document on
doubles), `supabase/migrations/2026_07_30_doubles_foundation.sql`,
`Volee/Views/DoublesEnrollmentView.swift`, `DoublesLadderView.swift`.

**Seasons** move through states by date: upcoming → registration open → late
registration → active → closed → archived. A daily job (`doubles_season_tick`)
moves them. A season is started with `doubles_season_launch`.

**Teams.** Two to four players, same gender ladder, everyone within 0.5 NTRP
of everyone else. One player registers and invites the rest. The team confirms
when at least two have accepted and nobody is still undecided. After
registration closes the roster is locked.

**Challenges.** Any team can challenge any other. Both sides name the two
players who'll play. One team reports, the other confirms, and an unconfirmed
score counts after 24 hours. An unanswered challenge expires after 7 days.

**Standings** are a database view, `doubles_standings`, sorted by:

1. active teams before inactive ones
2. win percentage
3. wins, then fewer losses
4. sets, then games

A team is **inactive** if it declined or ignored a challenge and hasn't
accepted or played a match in 7 days. It drops below the active teams until it
plays; its record doesn't change.

**Also here:** sandbagger flags (private, alert an admin at five), Rate My
Match (private feedback about the match, never about a person).

**Try it.** Run `tests/sql/doubles_inactive_teams.sql` and
`tests/sql/doubles_prd_gaps.sql`. Both roll back.

<details><summary>Q1. Why is the ±0.5 rule checked for every pair, not just two partners?</summary>

The spec doesn't say, so the strict reading was chosen: it fails closed. A side
effect is that a whole roster spans at most 0.5.
</details>

<details><summary>Q2. Why are standings a view instead of a stored table?</summary>

A view is computed from the matches every time, so it can't disagree with
them. Nothing has to remember to update a ranking.
</details>

<details><summary>Q3. Why does an inactive team keep its record?</summary>

The goal is to stop a team sitting on its position by dodging, not to punish
it permanently. One accepted match puts it straight back where its record says.
</details>

<details><summary>Q4. A team of three registers and one never answers. What happens?</summary>

When registration closes, an hourly job settles it: two accepted is a legal
team, so it confirms without the silent player.
</details>

---

## Lesson 8 — Flex Play (40 min)

**Read:** `Volee/Views/DoublesFlexView.swift`, `DoublesFlexPostView.swift`,
`DoublesFlexPrefsView.swift`, `supabase/migrations/2026_07_30_doubles_flex_play.sql`.

Flex is casual doubles: any partner, any level, no score, no ranking.

* **Open request:** post a time and place; the first players to respond fill
  the match.
* **Direct challenge:** ask one player; each side brings any partner.
* **Who hears about a request:** the wall first, then the poster's filters
  (levels, gender), then each recipient's own settings (levels, kind of match,
  distance, days, time of day).
* **Spam limits:** three open requests per player, eight broadcast alerts per
  person per day, 200 recipients per request.

<details><summary>Q1. A player has never opened Flex settings. Do they get alerts?</summary>

Yes. No settings row means "as before". Settings only narrow or mute.
</details>

<details><summary>Q2. Why was "Wed 12 Aug at 12:12am" wrong for an evening match?</summary>

The database runs in UTC. The time was printed without converting to the
player's time zone, so it was hours off and on the wrong day.
</details>

---

## Lesson 9 — Notifications and push (50 min)

**Read:** `supabase/migrations/2026_09_11_doubles_push_dispatch.sql`,
`supabase/functions/send-push/index.ts`,
`Volee/ViewModels/InAppNotificationManager.swift`, `Volee/App/AppDelegate.swift`.

**The chain for a doubles notification:**

```
a rule decides to notify
   → a row in doubles_notifications      (the app reads this: in-app list)
   → a trigger posts it to send-push     (edge function)
   → send-push looks up the player's device tokens
   → Apple delivers it to the phone
```

**Device tokens.** On sign-in the app asks permission, Apple hands back a
token, and the app saves it in `push_tokens`.

**The lesson that cost four months.** The app had a file granting it the right
to receive push, but the Xcode project never used the file. Apple issued no
tokens, the app ignored the error, and `push_tokens` stayed empty for every
user. Nothing looked broken because in-app notifications worked.

**The registration drip** is four reminders around a doubles season's sign-up
window: opens, halfway, 48 hours left, closed. One per player per stage.

**Try it.** Run `tests/sql/doubles_drip_stages.sql`. It turns push off inside
its transaction before sending anything, then rolls back.

<details><summary>Q1. Why write the notification to a table first instead of calling Apple directly?</summary>

The decision to notify is saved, visible and testable on its own. The app
shows it in-app even if push fails, and the sender can be swapped without
touching any rule.
</details>

<details><summary>Q2. How could "zero rows in `push_tokens`" have been caught on day one?</summary>

By checking the outcome, not the code: after shipping push, look for a token
row and send one real push to one real phone.
</details>

<details><summary>Q3. Why must the drip not start before the doubles update is live?</summary>

It goes to every rated adult. People on the old version would be told to
register for a feature their app doesn't have.
</details>

---

## Lesson 10 — Subscriptions and Apple's webhook (50 min)

**Read:** `Volee/Data/SubscriptionManager.swift`, `SubscriptionStatus.swift`,
`supabase/functions/storekit_notifications`, "Subscriptions" in `CLAUDE.md`.

* Purchases use **StoreKit 2**. One Apple ID pays; the family is unlocked
  because `family_groups.subscription_status` says `active` in our database.
* Apple tells the server about renewals, cancellations and refunds by calling
  the `storekit_notifications` edge function. Each message is signed by Apple,
  and the function verifies the signature before believing it.
* **The app is free right now.** `Subscription.subscriptionsRequired` is
  `false`, so every gate lets everyone through. The machinery is still there.

<details><summary>Q1. Why must the server verify Apple's signature?</summary>

The webhook address is public. Without the check, anyone could post a fake
"this user subscribed" message and unlock a paid plan.
</details>

<details><summary>Q2. Real Apple messages were rejected for three months. What happened?</summary>

The verification library crashed on Supabase's server runtime, so every
message, real or fake, failed. It was replaced with a small verifier built on
the platform's own crypto, and Apple's test message now succeeds.
</details>

<details><summary>Q3. The app became free but some people kept being billed. Why?</summary>

Making the app free only changed our gate. Apple keeps charging an existing
subscription until the user cancels or it's refunded.
</details>

---

## Lesson 11 — Admin, security and testing (60 min)

**Read:** `Volee/Views/AdminView.swift`, `tests/sql/README.md`,
`tests/flows/vh.py`, "Testing & Verification Protocol" in `CLAUDE.md`.

**Admin.** Users listed in `app_admins` get Settings → Admin: move a season,
launch one, see sandbagger flags and alerts. Every admin function checks
`app_is_admin()` on the server.

**Four kinds of test.**

| Kind | Where | Good for |
|---|---|---|
| Unit | `VoleeTests/` | Pure Swift logic: price tables, date buckets |
| SQL probe | `tests/sql/` | Database rules; each rolls back |
| Flow script | `tests/flows/` | Two or more signed-in test users acting on each other |
| UI capture | `VoleeUITests/` | Driving the real app in the simulator and taking screenshots |

**The habit that matters:** a clean build proves nothing. Reproduce the bug,
fix it, then show the screen or the query result that proves it's fixed.

**Try it.** Run the unit tests: `xcodebuild -project Volee.xcodeproj -scheme
Volee -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
-parallel-testing-enabled NO -only-testing:VoleeTests test`.

<details><summary>Q1. Why do SQL probes run inside a transaction that rolls back?</summary>

They run against the live database. Rolling back means they can change test
accounts, check the result, and leave no trace.
</details>

<details><summary>Q2. Why are all test accounts on `@volee.test`?</summary>

So any test or cleanup can be scoped to them and can never touch a real
player.
</details>

<details><summary>Q3. Name three bugs in this guide that a compile could never have caught.</summary>

Any three of: no push tokens; Apple's webhook rejecting real messages; Flex
times in UTC; the reminder rows with no explanation; the invite policy that
skipped the checks.
</details>

---

## Lesson 12 — The ML forecasts (20 min)

Every accepted adult singles challenge gets a hidden win-chance forecast from
three sources: Glicko-2, a margin-aware Glicko-2, and a model trained on pro
matches. They're stored in `ml_forecasts` and scored when the result comes in.
Nothing shows to players and nothing changes matchmaking. This is **shadow
mode**: measure first, ship later.

Read `docs/ml-shadow-forecasts.md`. The full course is `STUDY.md` in the
Volee-ML repo.

<details><summary>Q1. Why not show the forecast to players straight away?</summary>

The model learned from professionals. Whether it holds for club players is
unknown until it's been scored on a few hundred real Volee matches.
</details>

---

## Lesson 13 — Put it together

**Trace one match end to end.** Without looking, write the path for: Sam
challenges Theo to singles, Theo suggests a new time, Sam accepts, they play,
Sam reports, Theo never confirms. For each step name the screen, the function
or trigger on the server, and what changes in which table. Then check yourself
against Lessons 4 and 5.

**Questions an interviewer might ask.**

<details><summary>How do you keep adults and minors apart?</summary>

One database function defines "minor". Row-level security, the challenge
trigger, nearby players and doubles all call it, so no screen can leak across.
The app repeats the rule only for friendly messages.
</details>

<details><summary>Why Glicko-2 instead of a simple points ladder?</summary>

It tracks how sure we are about each player, so new players settle quickly and
long-inactive ratings count for less. It's validated against the published
example.
</details>

<details><summary>What's the worst bug you shipped, and how did you find it?</summary>

Push never worked: the entitlement file wasn't in the build settings, so no
device ever registered. Found by counting rows in `push_tokens` before a
release, fixed in the project, and proven by a real push to a real phone.
</details>

<details><summary>How do you test changes on a live database safely?</summary>

Dry-run each migration in a transaction and roll back; run probes that change
only `@volee.test` accounts and roll back; turn off the push trigger inside
any test that would notify people.
</details>

<details><summary>Where does the app trust the client, and should it?</summary>

Reminders and screen state, yes. Anything about who can do what, no: those
live in RLS, triggers and functions. Known soft spot: singles season dates are
computed on the phone and mirrored in one SQL function.
</details>

<details><summary>What would you build next?</summary>

Retrain the forecast model on Volee's own matches once the shadow scoreboard
has a few hundred; a decline limit or doubles-rating override only if players
ask; junior doubles once the partner rule is decided.
</details>
