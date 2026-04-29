//
//  Profile+Adult.swift
//  Volee
//
//  18+ NTRP ladder helpers. The adult system uses USTA-style NTRP buckets
//  (1.5–7.0 in 0.5 steps) instead of the junior tiers (T1–T6). Both sides
//  share the continuous `rating` column on profiles — the bucket is just a
//  display label that's recomputed after each match.
//
//  Rating ↔ NTRP mapping: NTRP * 100 = rating. So NTRP 1.5 → rating 150,
//  NTRP 7.0 → rating 700. Each NTRP bucket spans 50 rating points (half a
//  junior tier's width). The +1 / +3 match math in report_match_result
//  works unchanged — only the bucket recomputation differs by side.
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
    var ntrpDisplayValue: String? {
        guard let n = ntrp else { return nil }
        // Self-rate caps at 5.0; anything above came from the official entry.
        // Both render with one decimal for visual consistency.
        return String(format: "%.1f", n)
    }
}

// MARK: - NTRP ↔ rating math

enum NTRP {

    /// Valid NTRP bucket values (12 total: 1.5, 2.0, ..., 7.0).
    /// Order matches the descriptions wall a self-rater scrolls through.
    static let allBuckets: [Double] = stride(from: 1.5, through: 7.0, by: 0.5).map { $0 }

    /// Self-rate buckets the user can pick from the descriptions wall.
    /// 5.0+ is a single ceiling — anything genuinely above 5.0 needs a real
    /// USTA rating, entered via the numeric field.
    static let selfRateBuckets: [Double] = [2.0, 2.5, 3.0, 3.5, 4.0, 4.5, 5.0]

    /// Initial internal rating for a brand-new adult who picked `ntrp` in
    /// onboarding. Matches the bucket midpoint by construction (NTRP × 100).
    static func startingRating(forNTRP ntrp: Double) -> Int {
        Int((ntrp * 100).rounded())
    }

    /// Recompute the NTRP bucket from a continuous rating. Floors to the
    /// nearest 0.5 step and clamps to [1.5, 7.0] so the bucket label always
    /// matches an entry in `allBuckets`.
    static func bucket(forRating rating: Int) -> Double {
        let raw = (Double(rating) / 50.0).rounded(.down) * 0.5
        return min(7.0, max(1.5, raw))
    }

    /// True if `value` is a valid NTRP bucket (1.5–7.0 in 0.5 steps).
    /// Used to gate the "I have a USTA rating" numeric input.
    static func isValidBucket(_ value: Double) -> Bool {
        guard value >= 1.5, value <= 7.0 else { return false }
        // value * 2 should be a whole number (1.5*2=3, 2.0*2=4, ...).
        let doubled = value * 2
        return doubled == doubled.rounded()
    }

    /// Adult ↔ adult challenge adjacency. Mirrors the junior tier-pair rule
    /// (T5↔T6 etc.) — adults can challenge anyone within ±0.5 NTRP. Same
    /// bucket is always allowed; one step up or down is allowed too.
    static func canChallenge(myNTRP: Double, theirNTRP: Double) -> Bool {
        abs(myNTRP - theirNTRP) <= 0.5 + 1e-6
    }
}

// MARK: - Self-rate description copy
//
// Source: NTRP descriptions screenshot the user pasted in chat. 5.0+ is a
// ceiling description — anything above 5.0 requires a real USTA rating
// entered via the numeric input on the prior screen.

enum NTRPDescriptions {

    /// (bucket value, description) pairs in ascending order. The bucket
    /// value drives the stored `ntrp` column when the user taps a row.
    static let selfRate: [(value: Double, label: String, body: String)] = [
        (2.0, "2.0", "Very new player with minimal experience, learning basic strokes and struggling to sustain a rally."),
        (2.5, "2.5", "Beginner with limited consistency, can rally slowly but lacks control, directional intent, and serve reliability."),
        (3.0, "3.0", "Developing player who can sustain short rallies with moderate pace, working on consistency, court positioning, and basic strategy."),
        (3.5, "3.5", "Intermediate player with improved consistency and directional control, can rally with pace, use some spin, and demonstrate basic match strategy."),
        (4.0, "4.0", "Solid player with dependable strokes, can control depth and direction, handle pace, and execute point construction with moderate success."),
        (4.5, "4.5", "Advanced player with strong, consistent strokes, can dictate play, use spin and variety effectively, and compete with aggressive strategy."),
        (5.0, "5.0+", "High-level player with excellent shot tolerance, power, and precision, capable of advanced tactics and competing at elite sectional/national levels.")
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
