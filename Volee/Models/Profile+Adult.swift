//
//  Profile+Adult.swift
//  Volee
//
//  18+ NTRP ladder helpers. The adult system uses USTA-style NTRP buckets
//  (1.5–7.0 in 0.5 steps) instead of the junior tiers (T1–T6). Both sides
//  share the continuous `rating` column on profiles - the bucket is just a
//  display label that's recomputed after each match.
//
//  Rating ↔ NTRP mapping: NTRP * 100 = rating. So NTRP 1.5 → rating 150,
//  NTRP 7.0 → rating 700. Each NTRP bucket spans 50 rating points (half a
//  junior tier's width). The +1 / +3 match math in report_match_result
//  works unchanged - only the bucket recomputation differs by side.
//

import Foundation

// MARK: - Adult / junior detection

extension Profile {
    /// True when this profile is on the adult NTRP ladder.
    /// (A profile is either junior OR adult; never both. During the brief
    /// post-signup window before profile setup completes neither field is
    /// written, but we never read a profile in that state.)
    var isAdult: Bool { ntrp != nil }

    /// Display label for the NTRP value, e.g. "3.5" or "5.0+". Nil for juniors.
    /// The 5.0 bucket is rendered as "5.0+" because it's the ceiling - anyone
    /// at or above 5.0 lives in the same bucket. Use this everywhere we
    /// render NTRP labels so the "+" suffix stays consistent.
    var ntrpDisplayValue: String? {
        guard let n = ntrp else { return nil }
        return NTRP.label(for: n)
    }
}

// MARK: - NTRP ↔ rating math

enum NTRP {

    /// Valid NTRP bucket values (6 total: 2.5, 3.0, 3.5, 4.0, 4.5, 5.0), per
    /// the doubles PRD (REQ-K1, John 2026-09-30). The database still allows
    /// 1.5-7.0, and players rated 2.0 before this keep that rating.
    /// 5.0 is the ceiling and represents "5.0 and above" - anyone with a
    /// rating ≥ 5.0 lives here. Order matches the descriptions wall a
    /// self-rater scrolls through.
    static let allBuckets: [Double] = [2.5, 3.0, 3.5, 4.0, 4.5, 5.0]

    /// Self-rate buckets the user can pick from the descriptions wall.
    /// Identical to `allBuckets` now that 5.0+ is the ceiling - kept as a
    /// distinct symbol so call sites that explicitly want "self-rate options"
    /// stay readable.
    static let selfRateBuckets: [Double] = allBuckets

    /// Display label for an NTRP bucket value. The 5.0 bucket renders as
    /// "5.0+" so the cap is obvious; everything else is a plain "X.X".
    /// Use this anywhere we surface a bucket to the user - onboarding,
    /// browse pickers, profile chips, etc.
    static func label(for value: Double) -> String {
        if value >= 5.0 - 1e-6 { return "5.0+" }
        return String(format: "%.1f", value)
    }

    /// Initial internal rating for a brand-new adult who picked `ntrp` in
    /// onboarding. Matches the bucket midpoint by construction (NTRP × 100).
    static func startingRating(forNTRP ntrp: Double) -> Int {
        Int((ntrp * 100).rounded())
    }

    /// Recompute the NTRP bucket from a continuous rating. Floors to the
    /// nearest 0.5 step and clamps to [2.5, 5.0] so the bucket label always
    /// matches an entry in `allBuckets`. Anything ≥ 5.0 collapses to 5.0
    /// (the "5.0+" bucket).
    static func bucket(forRating rating: Int) -> Double {
        let raw = (Double(rating) / 50.0).rounded(.down) * 0.5
        return min(5.0, max(2.5, raw))
    }

    /// True if `value` is a valid NTRP bucket (one of `allBuckets`).
    /// Used to gate the "I have a USTA rating" numeric input.
    static func isValidBucket(_ value: Double) -> Bool {
        allBuckets.contains { abs($0 - value) < 1e-6 }
    }

    /// Adult ↔ adult bucket equality with cap-aware semantics. Two values
    /// are in the same bucket if they round to the same step OR both sit
    /// at the 5.0+ ceiling. Used by the browse filter so a player rated
    /// 5.5 still shows up under "5.0+".
    static func sameBucket(_ a: Double, _ b: Double) -> Bool {
        if a >= 5.0 - 1e-6 && b >= 5.0 - 1e-6 { return true }
        return abs(a - b) < 1e-6
    }

    // canChallenge(myNTRP:theirNTRP:) was removed April 2026 along with the
    // ±0.5 adjacency rule it enforced. Eligibility is now: any 18+ can
    // challenge any other 18+; otherwise an accepted friendship is required.
    // See LadderView.canChallenge / PlayerProfileView.handleChallengeTap.
}

// MARK: - Self-rate description copy
//
// Source: NTRP descriptions screenshot the user pasted in chat. 5.0+ is a
// ceiling description - anything above 5.0 requires a real USTA rating
// entered via the numeric input on the prior screen.

enum NTRPDescriptions {

    /// (bucket value, description) pairs in ascending order. The bucket
    /// value drives the stored `ntrp` column when the user taps a row.
    static let selfRate: [(value: Double, label: String, body: String)] = [
        (2.5, "2.5", "New or beginner player: can rally slowly but lacks consistency, control, directional intent, and serve reliability"),
        (3.0, "3.0", "Developing player who can sustain short rallies with moderate pace, working on consistency, court positioning, and basic strategy"),
        (3.5, "3.5", "Intermediate player with improved consistency and directional control, can rally with pace, use some spin, and demonstrate basic match strategy"),
        (4.0, "4.0", "Solid player with dependable strokes, can control depth and direction, handle pace, and execute point construction with moderate success"),
        (4.5, "4.5", "Advanced player with strong, consistent strokes, can dictate play, use spin and variety effectively, and compete with aggressive strategy"),
        (5.0, "5.0+", "High-level player with excellent shot tolerance, power, and precision, capable of advanced tactics and competing at elite sectional/national levels")
    ]
}

// MARK: - Gender label for adults

extension String {
    /// Convert a stored `gender` value into the label for the active ladder
    /// label, taking the user's age category into account.
    /// Juniors: "Boys" / "Girls". Adults: "Mens" / "Womens".
    static func adultGenderOption(forJuniorValue junior: String) -> String {
        switch junior {
        case "Boys":  return "Mens"
        case "Girls": return "Womens"
        default:      return "Mens"
        }
    }
}

// MARK: - Bracket-correct ladder gender for display
//
// Adults must NEVER see "Boys" / "Girls" labels on their own profile -
// those belong to the junior ladder. A pre-2026-05-13 bug in
// EditProfileView let an adult tap the Boys/Girls picker and save the
// wrong-bracket label into profiles.gender, which then surfaced as
// "#X in Atlanta Boys NTRP 3.5" on PlayerProfileView. Rather than
// relying on a one-time DB migration, this read-time helper maps any
// stored value to the bracket-correct label so the display always
// reads the right side. EditProfileView's save also canonicalizes,
// healing the row the next time the user edits.

extension Profile {
    /// Bracket-correct ladder-gender label for rendering. Returns
    /// "Mens"/"Womens" for adults, "Boys"/"Girls" for juniors, regardless
    /// of which side the DB row stored. Nil if no gender is set.
    var displayLadderGender: String? {
        guard let raw = gender else { return nil }
        let t = raw.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        if isAdult {
            switch t {
            case "Boys":  return "Mens"
            case "Girls": return "Womens"
            default:      return t
            }
        } else {
            switch t {
            case "Mens":   return "Boys"
            case "Womens": return "Girls"
            default:       return t
            }
        }
    }
}
