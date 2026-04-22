# Volee — Project Context

iOS native app (Swift / SwiftUI). Backend is Supabase (Postgres + Auth + Storage + Realtime + RPC). Image loading via Kingfisher.

---

## Database Reality

Always check `supabase/schema/`, `supabase/rpc/`, and `supabase/migrations/` before generating SQL or Swift fetch code. Never assume a table exists — read the schema.

* **`public.profiles`** — user profiles. No `lat`/`lng` columns here — coordinates are stored in `player_locations`.
* **`public.player_locations`** — GPS coordinates per user. One row per user: `user_id` (FK → profiles), `location` (PostGIS `geography` point), `updated_at`. Written via `upsert_player_location` RPC. There is **NO** `user_locations` table — the real table is `player_locations`.
* **`public.challenges`** — all scheduled and open match data. Open matches have `challenge_type = 'open'`. The legacy `open_challenges` table still exists in the DB but has 0 rows and is unused — all code writes to `challenges`.
* **`challenges.status`** values: `pending`, `accepted`, `declined`, `completed`, `counter_offered`, `cancelled`, `score_pending`, `no_show`.
* **`profiles.no_show_count`** — integer, default 0, incremented via `increment_no_show` RPC.
* **SQL is applied directly via `mcp__supabase__apply_migration`.** Never ask the user to run SQL manually. Never write SQL into Swift source files. Always save canonical copies under `supabase/rpc/<name>.sql` or `supabase/migrations/` after applying.

---

## Business Logic

### Tier system (Ladder)
* Display tiers: **Orange Ball**, **Green Ball**, **Yellow Ball** (with Recreational/Competitive sub-labels — see `TierMeta` in `LadderView.swift`).
* The 100–700 numerical rating is **backend-only**. Never display the raw number in UI.
* Each tier spans 100 rating points; T1=100–199 ... T6=600–700. Position labels are Low/Mid/High within tier.

### Safety / who can challenge whom
* Nearby players are restricted to **adjacent safety tiers**: T1↔T2, T3↔T4, T5↔T6. Don't broaden this.

### Gender ladders
* The boys and girls ladders are **independent**. Rank is computed per-gender within a city.
* When a user views the opposite-gender ladder, show a banner: `"Challenges on the boys/girls ladder won't affect your ranking."` (use `genderFilter` to choose label).

### Match formats
* `bestOf3`, `proSet`, `fast4` → **ranked** (different rating weights).
* `unstructured` → **unranked** (practice mode; activity points only, ladder position unchanged).

### Messaging
* Direct messages are gated: users can DM only when they have an **active scheduled match** OR an **accepted friend request**. Do not loosen this.

### Challenge posting (Open Challenge)
* Time and location are **optional** when posting. Do not gate the "Post" button on either. Only block while a send is in flight.
* Profile setup fields (first name, last name, home city) **are** required and show a red asterisk.

---

## SwiftUI / Code Conventions

* **`AvatarView` (KFImage):** Never use `.cancelOnDisappear(true)` in scrolling lists. When rows scroll off-screen Kingfisher cancels the in-flight download and the placeholder gets stuck. Let it finish in the background; the cache handles re-render.
* **Pull-to-refresh cancellation:** A `.refreshable` Task that gets cancelled mid-flight surfaces as `CancellationError` or `NSURLErrorCancelled`. Filter these out before assigning to a `loadError` — see `isCancellationError(_:)` in `ChallengesView.swift` for the pattern.
* **Reschedule challenges:** `ChallengeRepository.rescheduleChallenge(id:newDate:locationName:locationLat:locationLng:)` updates time and optionally location. The corresponding sheet is "Change Time/Location" (not "Suggest New Time").
* **Pending tab badge:** Counts `pendingChallenges.count` (sent + received), not just received.
* **AppStorage / per-user keys:** Per-user prefs use the suffix `_<uuid>` (e.g. `hasAgreedToTerms_<uid>`). On sign-out, clear generic keys but keep per-user ones so the same account doesn't re-prompt.

---

## Build & Run

* Xcode project: `Volee.xcodeproj`, scheme `Volee`.
* Build target for verification: **iPhone 17** simulator. iPhone 15 is not installed — `xcodebuild ... -destination 'platform=iOS Simulator,name=iPhone 17'`.
* iOS deployment target is iOS 26.0 (uses iOS 26 SDK). Code may use `@Observable`, `NavigationStack`, `.refreshable`, etc. freely.
* No `$30/mo` paywall. `PaywallView` and `SubscriptionManager` were removed — do not reintroduce a subscription gate without explicit instruction.

---

## Repo Layout

```
Volee/                       repo root (this folder)
├── CLAUDE.md                ← this file
├── Volee.xcodeproj          Xcode project
├── Volee/                   Swift source
│   ├── Data/                Repositories (Supabase queries)
│   ├── ViewModels/
│   ├── Views/               SwiftUI views
│   │   └── Components/
│   └── Models/
├── supabase/                Backend source-of-truth
│   ├── schema/              Table DDL
│   ├── rpc/                 RPC function bodies
│   ├── migrations/          Applied SQL migrations (chronological)
│   └── functions/           Edge functions
├── SQL_MIGRATIONS_REQUIRED.md   Pending SQL the user still needs to run
└── Volee.storekit
```

Active development happens on feature branches like `21-more-updates`. `main` is the deployable line.

---

## Working Style

* Tone: senior CS professor instructing a student. Direct, realistic, objective. No product pitches, no filler reassurance.
* Prefer precise Swift snippets and conceptual explanations over broad summaries.
* When the user gives numbered feedback (`1)`, `2)`, ...), respond in the same numbered structure so nothing is dropped.
* When in doubt about a column, table, or RPC signature, **read** `supabase/` rather than guessing.
