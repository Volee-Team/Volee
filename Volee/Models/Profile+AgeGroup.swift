//
//  Profile+AgeGroup.swift
//  Volee
//
//  Yellow-ball age-group helper. Mirrors the server-side
//  `public.yellow_age_group(date)` SQL function in
//  supabase/rpc/yellow_age_group.sql so the iOS bucket label and the
//  ladder-position math agree on which (city, gender, tier, age_group)
//  ladder a yellow player belongs to.
//
//  Tara 2026-05-14: yellow ball (T5 + T6) is now split into 12U / 14U /
//  16U / 18U age buckets. Bucket is DERIVED from date_of_birth every
//  read - the stored `profiles.age_group` column is deprecated /
//  denormalised.
//

import Foundation

extension Profile {

    /// Returns the USTA-style age group string ("12U" / "14U" / "16U" /
    /// "18U") derived from `date_of_birth` for yellow-ball juniors.
    /// Returns nil for adults, for non-yellow tiers, or when DOB is
    /// missing / unparseable.
    ///
    /// Mapping (current-age, NOT USTA-EOY convention - the SQL function
    /// uses the same simple rule so the two sides agree):
    ///   age <  12 -> "12U"
    ///   age 12-13 -> "14U"
    ///   age 14-15 -> "16U"
    ///   age 16-17 -> "18U"
    ///   age >= 18 -> nil (adults are bucketed by NTRP, not age)
    ///
    /// `date_of_birth` is stored as `String?` because Postgres `date`
    /// emits "yyyy-MM-dd" which supabase-swift's default decoder can't
    /// handle as `Date`. Parse here at the call site.
    var yellowAgeGroup: String? {
        // Only yellow tiers carry an age group. T1-T4 + adults don't.
        guard let t = tier, t == 5 || t == 6 else { return nil }
        guard let years = ageYears else { return nil }
        switch years {
        case ..<12:   return "12U"
        case 12...13: return "14U"
        case 14...15: return "16U"
        case 16...17: return "18U"
        default:      return nil  // 18+, no junior bucket
        }
    }

    /// Integer years since `date_of_birth`. Returns nil if DOB is
    /// missing or unparseable. Anchored on a UTC calendar so the
    /// boundary date matches the server's `AGE(CURRENT_DATE, dob)`.
    private var ageYears: Int? {
        guard let dobStr = date_of_birth, !dobStr.isEmpty else { return nil }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale   = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        guard let dob = f.date(from: dobStr) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let comps = cal.dateComponents([.year], from: dob, to: Date())
        return comps.year
    }
}

// MARK: - Bucket comparison

extension Profile {

    /// True iff this profile and `other` belong to the same yellow-ball
    /// age-group ladder bucket. For non-yellow profiles, returns true
    /// (no age-group dimension applies; the city + tier filter handles
    /// the bucket entirely).
    ///
    /// NULL-safe: two yellow players both missing DOB bucket together
    /// (same as the SQL's `IS NOT DISTINCT FROM` semantic).
    func sharesYellowAgeBucket(_ other: Profile) -> Bool {
        // If either side is non-yellow, age-group isn't part of the bucket.
        let aYellow = (tier == 5 || tier == 6) && (ntrp == nil)
        let bYellow = (other.tier == 5 || other.tier == 6) && (other.ntrp == nil)
        guard aYellow && bYellow else { return true }
        return yellowAgeGroup == other.yellowAgeGroup
    }
}

// MARK: - Available age groups

/// Hard-coded set of USTA junior age groups. Used by the LadderView
/// picker chip and any UI that needs to enumerate the four buckets.
/// Listed youngest-first so the picker sheet reads naturally.
enum YellowAgeGroup: String, CaseIterable, Identifiable {
    case u12 = "12U"
    case u14 = "14U"
    case u16 = "16U"
    case u18 = "18U"

    var id: String { rawValue }

    /// UI label - "U12 / U14 / U16 / U18" (Tara 2026-05-17). Backend
    /// storage stays on the legacy "12U" rawValue so already-written
    /// rows keep working; ONLY UI surfaces use this property.
    var displayLabel: String {
        switch self {
        case .u12: return "U12"
        case .u14: return "U14"
        case .u16: return "U16"
        case .u18: return "U18"
        }
    }

    /// Plain-English description for the picker subtitle.
    var description: String {
        switch self {
        case .u12: return "Under 12"
        case .u14: return "Ages 12-13"
        case .u16: return "Ages 14-15"
        case .u18: return "Ages 16-17"
        }
    }
}

/// Format a raw backend age-group string ("12U") as the UI label
/// ("U12"). Pass-through for unknown values so the call sites can't
/// crash on a malformed input - they'll just render the raw string
/// (defensive default; in practice the DB only contains the four
/// legal buckets).
///
/// Tara 2026-05-17: "flip all of them to U12/U14/U16/U18" in UI; the
/// `12U / 14U / 16U / 18U` representation is preserved server-side so
/// `profiles.age_group`, the SQL `yellow_age_group()` function, and
/// existing `Profile.yellowAgeGroup` callsites that compare strings
/// (LadderView filter logic) all still work.
func displayAgeGroup(_ raw: String?) -> String? {
    guard let raw else { return nil }
    if let bucket = YellowAgeGroup(rawValue: raw) {
        return bucket.displayLabel
    }
    return raw
}
