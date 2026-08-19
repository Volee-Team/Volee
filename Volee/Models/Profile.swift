//
//  Profile.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import Foundation

struct Profile: Codable, Identifiable {
    let id: UUID
    let display_name: String
    let sport: String
    let rating: Int       // V-Rating (100–700)
    let tier: Int?        // Volee Tier 1–6
    let bio: String?
    let avatar_url: String?
    let utr: Double?      // Universal Tennis Rating (optional)
    let age_range: String? // Age range from onboarding
    let city: String?
    let created_at: Date?
    let updated_at: Date?
    /// When this account accepted the "Before You Play" disclosures.
    ///
    /// Lives on the PROFILE, not UserDefaults. iOS deletes UserDefaults with
    /// the app, so a reinstall used to re-prompt an account that had already
    /// accepted — and a second device never knew at all.
    ///
    /// `var` with a default, unlike its `let` neighbours, purely so the
    /// memberwise initialiser keeps a default for it — otherwise every
    /// hand-built Profile in the test suite has to name a field it doesn't
    /// care about. Decoding is unaffected: a missing key still yields nil.
    var terms_accepted_at: Date? = nil

    // Extended profile fields
    let parent_name: String?      // Managed-by name (e.g. "Managed by Sarah")

    // Compact "fun questions" trio. The legacy columns (favorite_shot,
    // known_for, biggest_moment) still live in the DB but are no longer
    // surfaced in the app - keeping them avoids destroying any tester data
    // that might have been entered in the old four-question UI.
    let outside_tennis: String?   // "When I'm not playing tennis, I…"
    let favorite_player: String?  // "My favorite tennis player is…"
    let other_sports: String?     // "Other sports I play…"

    // Gender - "Boys" or "Girls" - used for gender-separated ladder views
    let gender: String?

    // No-show tracking - incremented each time a player is reported for not showing up
    let no_show_count: Int?

    // Date of birth (collected during onboarding). Drives parent-guardian
    // gating for under-18 players and (for yellow-ball T5/T6 players) feeds
    // age_group below.
    //
    // String, not Date: the column is Postgres `date`, which PostgREST
    // returns as bare "yyyy-MM-dd" - supabase-swift's default decoder
    // expects ISO-8601 with a time component and throws on a date-only
    // value, taking down the whole profile fetch with it (the "cannot
    // load profile" home-screen failure mode). Parse to Date at the call
    // site if you need date math.
    let date_of_birth: String?

    // USTA-style age group for yellow-ball (T5/T6) players: 12U/14U/16U/18U.
    // Null for orange/green tiers - they don't have age-bucketed ladders.
    let age_group: String?

    // Username used by /signin (resolved server-side via get_email_for_username).
    // Optional in the model so old rows without one still decode. Server enforces
    // uniqueness via the citext unique index.
    let username: String?

    // Adult ladder fields. A profile is EITHER junior (tier non-null, ntrp null)
    // OR adult (tier null, ntrp non-null). The shared `rating` column above is
    // the continuous internal score for both - bucketed to either tier or ntrp.
    // See Profile+Adult.swift for helpers and the conversion math.
    let ntrp: Double?
    let ntrp_source: String?    // 'usta_official' | 'self_rated' | 'pending'
    /// User-chosen NTRP that takes effect at the next season boundary
    /// (Tara 2026-05-18). NTRP is otherwise sticky - match results
    /// never auto-change it. Set via Settings → USTA NTRP. Nil when
    /// no change is pending.
    let pending_ntrp: Double?

    // Ball type set during onboarding or by the family signup flow.
    // 'Orange' | 'Green' | 'Yellow' | nil. Used as a placement hint for
    // family-created kids who skip the manual tier picker.
    let ball_type: String?

    // Managing-parent flag. When true the profile has NO tennis identity
    // (tier, ntrp, rating all null) and is invisible to ladder,
    // discovery, and social surfaces. Set by the family signup flow when
    // the owner picks "I'm just managing the family." Optional in the
    // model so older rows decode without the column - server default is
    // false. Defense-in-depth filter: every discovery query should
    // `AND COALESCE(is_managing_parent, false) = false`.
    let is_managing_parent: Bool?

    // ---- Glicko-2 rating fields (Tara 2026-05-13) ----------------------
    // These three columns power the Glicko-2 update inside the
    // report_match_result RPC and the weekly apply_activity_decay cron.
    //
    // The iOS app does not run the math itself - all updates happen
    // server-side. The fields are exposed in the model so:
    //   - LadderView + PlayerProfileView can render the "Inactive Xw"
    //     pill driven by `inactiveWeeks` (see Profile+Activity.swift).
    //   - Future debug surfaces can show RD ("± confidence band") if we
    //     ever decide it's worth surfacing.
    //
    // Optional in the model so rows pre-dating the 2026-05-13 columns
    // still decode (defaults in the DB: RD=100, vol=0.06).

    /// Glicko-2 rating deviation. Lower = more confident in the rating.
    /// New accounts: 350. Established active accounts: ~30-100.
    let rating_deviation: Double?

    /// Glicko-2 volatility. Standard default 0.06. Higher = rating swings
    /// more on upsets.
    let rating_volatility: Double?

    /// Timestamp of the most recent RANKED match this player completed.
    /// Drives activity decay - the weekly cron starts drifting rating
    /// down once this is older than 4 weeks. NULL = no ranked match
    /// recorded under the new system yet (decay falls back to created_at
    /// for the grace check).
    let last_ranked_match_at: Date?
}

// MARK: - SQL migrations
// ALTER TABLE profiles ADD COLUMN IF NOT EXISTS utr double precision;
// ALTER TABLE profiles ADD COLUMN IF NOT EXISTS age_range text;
// ALTER TABLE profiles ADD COLUMN IF NOT EXISTS city text;
// ALTER TABLE profiles ADD COLUMN IF NOT EXISTS parent_name text;
// ALTER TABLE profiles ADD COLUMN IF NOT EXISTS favorite_shot text;     -- legacy, no longer surfaced
// ALTER TABLE profiles ADD COLUMN IF NOT EXISTS known_for text;         -- legacy, no longer surfaced
// ALTER TABLE profiles ADD COLUMN IF NOT EXISTS biggest_moment text;    -- legacy, no longer surfaced
// ALTER TABLE profiles ADD COLUMN IF NOT EXISTS outside_tennis text;
// ALTER TABLE profiles ADD COLUMN IF NOT EXISTS favorite_player text;
// ALTER TABLE profiles ADD COLUMN IF NOT EXISTS other_sports text;
// ALTER TABLE profiles ADD COLUMN IF NOT EXISTS gender text;            -- 'Boys' or 'Girls'
// ALTER TABLE profiles ADD COLUMN IF NOT EXISTS no_show_count integer NOT NULL DEFAULT 0;
// ALTER TABLE profiles ADD COLUMN IF NOT EXISTS date_of_birth date;
// ALTER TABLE profiles ADD COLUMN IF NOT EXISTS age_group text CHECK (age_group IN ('12U','14U','16U','18U'));
// ALTER TABLE profiles ADD COLUMN IF NOT EXISTS username citext UNIQUE;
