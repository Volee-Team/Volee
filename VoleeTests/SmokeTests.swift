//
//  SmokeTests.swift
//  VoleeTests
//
//  Smoke tests + regression coverage for bugs that hit production.
//  Every entry here corresponds to a real failure mode - when a tester
//  reports a bug, add a test here that reproduces it BEFORE writing the
//  fix. Then running `xcodebuild test` proves the fix and catches future
//  regressions.
//

import XCTest
@testable import Volee

final class SmokeTests: XCTestCase {

    // MARK: - Bedrock

    func testTestHarnessRuns() {
        // If this fails, the test target itself is broken and you can stop
        // looking for bugs in app code.
        XCTAssertTrue(true)
    }
}

// MARK: - Profile decoding (regression for the "Could not load profile" bug)
//
// The DOB onboarding round shipped a Profile model with `date_of_birth: Date?`.
// The Postgres column is DATE, which PostgREST emits as `"yyyy-MM-dd"` -
// supabase-swift's default decoder can't parse a date-only string, so any
// row with a DOB took down the whole fetch and the home screen showed
// "Could not load profile". Fixed by changing the field to `String?`.
// These tests would have caught it.

final class ProfileDecodingTests: XCTestCase {

    private var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601  // matches what supabase-swift uses
        return d
    }

    /// Profile with a date_of_birth set (the case that crashed home loading).
    func testProfileDecodesWhenDateOfBirthIsSet() throws {
        let json = """
        {
          "id": "91e36461-840d-411c-9fc1-e8ea97b20573",
          "display_name": "Sarah Bella",
          "sport": "tennis",
          "rating": 500,
          "tier": 5,
          "bio": null,
          "avatar_url": null,
          "utr": 6.0,
          "age_range": null,
          "city": "Charlotte",
          "created_at": "2026-04-26T18:06:04.687475+00:00",
          "updated_at": "2026-04-26T18:06:04.687475+00:00",
          "parent_name": null,
          "outside_tennis": null,
          "favorite_player": null,
          "other_sports": null,
          "gender": "Girls",
          "no_show_count": 0,
          "date_of_birth": "2007-02-14",
          "age_group": "18U",
          "username": null,
          "ntrp": null,
          "ntrp_source": null
        }
        """.data(using: .utf8)!

        let profile = try decoder.decode(Profile.self, from: json)
        XCTAssertEqual(profile.display_name, "Sarah Bella")
        XCTAssertEqual(profile.date_of_birth, "2007-02-14")
        XCTAssertEqual(profile.age_group, "18U")
        XCTAssertNil(profile.ntrp, "Junior profile should have ntrp = null")
        XCTAssertFalse(profile.isAdult)
    }

    /// Profile with a NULL date_of_birth (older accounts before the column existed).
    func testProfileDecodesWhenDateOfBirthIsNull() throws {
        let json = """
        {
          "id": "97ea73ae-7199-477d-b7b8-8fb7b5fa118a",
          "display_name": "Gigi",
          "sport": "tennis",
          "rating": 300,
          "tier": 3,
          "bio": null, "avatar_url": null, "utr": null,
          "age_range": null, "city": "Atlanta",
          "created_at": "2026-04-20T10:00:00+00:00",
          "updated_at": "2026-04-20T10:00:00+00:00",
          "parent_name": null,
          "outside_tennis": null, "favorite_player": null, "other_sports": null,
          "gender": null, "no_show_count": 0,
          "date_of_birth": null, "age_group": null, "username": null,
          "ntrp": null, "ntrp_source": null
        }
        """.data(using: .utf8)!

        let profile = try decoder.decode(Profile.self, from: json)
        XCTAssertNil(profile.date_of_birth)
    }

    /// Adult profile: tier null, ntrp + ntrp_source set, gender = Mens/Womens.
    /// Pins the decode path used for the new NTRP ladder.
    func testProfileDecodesAdultNTRPRow() throws {
        let json = """
        {
          "id": "11111111-2222-3333-4444-555555555555",
          "display_name": "Adam Adult",
          "sport": "tennis",
          "rating": 350,
          "tier": null,
          "bio": null, "avatar_url": null, "utr": null,
          "age_range": null, "city": "Atlanta",
          "created_at": "2026-04-28T10:00:00+00:00",
          "updated_at": "2026-04-28T10:00:00+00:00",
          "parent_name": null,
          "outside_tennis": null, "favorite_player": null, "other_sports": null,
          "gender": "Mens", "no_show_count": 0,
          "date_of_birth": "1990-06-12", "age_group": null, "username": "adam",
          "ntrp": 3.5, "ntrp_source": "self_rated"
        }
        """.data(using: .utf8)!

        let profile = try decoder.decode(Profile.self, from: json)
        XCTAssertNil(profile.tier, "Adult profile should have tier = null")
        XCTAssertEqual(profile.ntrp, 3.5)
        XCTAssertEqual(profile.ntrp_source, "self_rated")
        XCTAssertEqual(profile.gender, "Mens")
        XCTAssertTrue(profile.isAdult)
    }
}

// MARK: - NTRP math (regression for adult ladder rating ↔ bucket conversion)

final class NTRPTests: XCTestCase {

    func testStartingRatingMapsBucketTo50PointSlots() {
        // NTRP × 100 = rating. Each bucket spans 50 rating points.
        XCTAssertEqual(NTRP.startingRating(forNTRP: 1.5), 150)
        XCTAssertEqual(NTRP.startingRating(forNTRP: 3.5), 350)
        XCTAssertEqual(NTRP.startingRating(forNTRP: 7.0), 700)
    }

    func testBucketRecomputationFloorsToHalfStep() {
        // Bucket clamp range is [2.0, 5.0] now - recalibrated by the
        // April 2026 NTRP migration when the self-rate set narrowed from
        // 1.5–7.0 to 2.0–5.0+. 5.0 is the ceiling ("5.0+").

        // Within a bucket: 350-399 all → 3.5
        XCTAssertEqual(NTRP.bucket(forRating: 350), 3.5)
        XCTAssertEqual(NTRP.bucket(forRating: 374), 3.5)
        XCTAssertEqual(NTRP.bucket(forRating: 399), 3.5)
        // Crossing into the next bucket: 400 → 4.0
        XCTAssertEqual(NTRP.bucket(forRating: 400), 4.0)
        // Below the 2.0 floor clamps to 2.0
        XCTAssertEqual(NTRP.bucket(forRating: 100), 2.0)
        XCTAssertEqual(NTRP.bucket(forRating: 0),   2.0)
        // Above 5.0 collapses to the 5.0+ ceiling
        XCTAssertEqual(NTRP.bucket(forRating: 1200), 5.0)
        XCTAssertEqual(NTRP.bucket(forRating: 700),  5.0)
    }

    func testBucketValidation() {
        // Apr 2026 bucket set: 2.0, 2.5, 3.0, 3.5, 4.0, 4.5, 5.0
        // (5.0 is the ceiling and renders as "5.0+" in the UI.)
        XCTAssertTrue(NTRP.isValidBucket(2.0))
        XCTAssertTrue(NTRP.isValidBucket(3.5))
        XCTAssertTrue(NTRP.isValidBucket(5.0))
        XCTAssertFalse(NTRP.isValidBucket(3.3),  "3.3 is not a 0.5 step")
        XCTAssertFalse(NTRP.isValidBucket(1.5),  "1.5 is below the 2.0 floor")
        XCTAssertFalse(NTRP.isValidBucket(5.5),  "5.5 is above the 5.0 ceiling - collapses to 5.0+")
        XCTAssertFalse(NTRP.isValidBucket(7.0),  "7.0 is above the 5.0 ceiling")
    }

    /// Cap-aware bucket equality: anyone rated ≥5.0 belongs to the same
    /// "5.0+" bucket. Pins behavior so future migrations that adjust the
    /// rating column don't accidentally bucket 5.5 into a phantom row.
    func testSameBucketCeiling() {
        XCTAssertTrue(NTRP.sameBucket(5.0, 5.5))
        XCTAssertTrue(NTRP.sameBucket(5.5, 6.0))
        XCTAssertTrue(NTRP.sameBucket(7.0, 5.0))
        XCTAssertTrue(NTRP.sameBucket(3.5, 3.5))
        XCTAssertFalse(NTRP.sameBucket(4.5, 5.0))
        XCTAssertFalse(NTRP.sameBucket(3.0, 3.5))
    }
}

// MARK: - Ladder ordering (regression for the rank-delta bug)
//
// The original report_match_result RPC used Olympic-style ranking
// (COUNT(rating > X) + 1 - ties share a rank), but the Swift UI uses
// sequential ranking. With three players where two were tied, the card
// said "1st → 2nd" but the live ladder showed "1st → 3rd". Fixed by
// using ROW_NUMBER OVER (ORDER BY rating DESC, id ASC) on the SQL side
// AND a matching `ladderSorted()` helper on the Swift side. This test
// pins the Swift side.

final class LadderSortTests: XCTestCase {

    private func makeProfile(rating: Int, idHex: String) -> Profile {
        // Pad the hex to a real UUID. The trailing nibble drives the
        // tiebreaker so the assertion below is deterministic.
        let padded = String(repeating: "0", count: 32 - idHex.count) + idHex
        let s = "\(padded.prefix(8))-\(padded.dropFirst(8).prefix(4))-\(padded.dropFirst(12).prefix(4))-\(padded.dropFirst(16).prefix(4))-\(padded.suffix(12))"
        return Profile(
            id: UUID(uuidString: s)!, display_name: "p\(idHex)", sport: "tennis",
            rating: rating, tier: 5, bio: nil, avatar_url: nil, utr: nil,
            age_range: nil, city: "Atlanta", created_at: nil, updated_at: nil,
            parent_name: nil, outside_tennis: nil, favorite_player: nil,
            other_sports: nil, gender: "Boys", no_show_count: 0,
            date_of_birth: nil, age_group: nil, username: nil,
            ntrp: nil, ntrp_source: nil,
            pending_ntrp: nil,
            ball_type: nil, is_managing_parent: nil,
            rating_deviation: nil, rating_volatility: nil,
            last_ranked_match_at: nil
        )
    }

    func testLadderSortedBreaksTiesByIdAscending() {
        // Two players tied at 550, one at 600. Expected order: 600 first,
        // then the two 550s sorted by id ASC.
        let alpha = makeProfile(rating: 550, idHex: "a")
        let beta  = makeProfile(rating: 550, idHex: "b")
        let top   = makeProfile(rating: 600, idHex: "c")

        let sorted = [beta, top, alpha].ladderSorted()
        XCTAssertEqual(sorted.map(\.rating), [600, 550, 550])
        // Tiebreaker: id "a" < id "b" so alpha (id ...a) comes before beta (id ...b)
        XCTAssertEqual(sorted[1].id, alpha.id, "Tiebreaker should be id ASC")
        XCTAssertEqual(sorted[2].id, beta.id)
    }

    func testLadderSortedDescendsByRatingFirst() {
        let p1 = makeProfile(rating: 100, idHex: "1")
        let p2 = makeProfile(rating: 700, idHex: "2")
        let p3 = makeProfile(rating: 400, idHex: "3")
        let sorted = [p1, p2, p3].ladderSorted()
        XCTAssertEqual(sorted.map(\.rating), [700, 400, 100])
    }
}

// (Card washes were removed 2026-09-08 — John: "cream cards, one pill".)
//
// Pending = terracotta (red), accepted = teal (blue), score_pending = ochre,
// counter_offered = gold, completed = sage (green), score_disputed = terracotta.
// If anyone changes Theme colors in a way that collapses this mapping, these
// tests catch it.

final class ChallengeCardTintTests: XCTestCase {

    private func challenge(status: String, scoreDisputedAt: Date? = nil) -> Challenge {
        Challenge(
            id: UUID(),
            from_user: UUID(),
            to_user: UUID(),
            sport: "tennis",
            message: nil,
            status: status,
            scheduled_for: nil,
            scheduled_for_end: nil,
            location_name: nil,
            location_lat: nil,
            location_lng: nil,
            counter_offer_date: nil,
            counter_offer_message: nil,
            counter_offer_location: nil,
            counter_offer_by: nil,
            match_format: nil,
            challenge_type: "direct",
            range_miles: nil,
            city: nil,
            is_ranked: nil,
            guest_fee: nil,
            balls_provided: nil,
            court_info: nil,
            advice: nil,
            created_at: nil,
            updated_at: nil,
            proposed_score: nil,
            proposed_winner: nil,
            proposed_by: nil,
            cancelled_by: nil,
            score_disputed_at: scoreDisputedAt,
            rating_window: nil
        )
    }






}

// MARK: - Same-ladder friend-gate bypass (Tara 2026-05-17)
//
// Two juniors who share (city, gender, tier, age_bucket_if_yellow) can
// challenge each other directly. Friending is only required for juniors
// on DIFFERENT ladders. Pin this here so a future "tighten the gate"
// refactor can't quietly re-add the friend requirement for same-ladder
// challenges (the original report: Tara on T1 ladder couldn't challenge
// Ian Smith also on T1 without friending first).

final class SameLadderGateTests: XCTestCase {

    private func junior(
        idHex: String,
        tier: Int,
        gender: String = "Boys",
        city: String = "Atlanta",
        dob: String? = "2014-06-01"  // age ~12 → 14U for yellow tiers
    ) -> Profile {
        let padded = String(repeating: "0", count: 32 - idHex.count) + idHex
        let s = "\(padded.prefix(8))-\(padded.dropFirst(8).prefix(4))-\(padded.dropFirst(12).prefix(4))-\(padded.dropFirst(16).prefix(4))-\(padded.suffix(12))"
        return Profile(
            id: UUID(uuidString: s)!, display_name: "p\(idHex)", sport: "tennis",
            rating: 200, tier: tier, bio: nil, avatar_url: nil, utr: nil,
            age_range: nil, city: city, created_at: nil, updated_at: nil,
            parent_name: nil, outside_tennis: nil, favorite_player: nil,
            other_sports: nil, gender: gender, no_show_count: 0,
            date_of_birth: dob, age_group: nil, username: nil,
            ntrp: nil, ntrp_source: nil,
            pending_ntrp: nil,
            ball_type: nil, is_managing_parent: nil,
            rating_deviation: nil, rating_volatility: nil,
            last_ranked_match_at: nil
        )
    }

    /// Tara's reported case: two T1 girls in the same city should be
    /// challengeable directly, no friend request.
    func testSameLadderJuniorsCanChallenge() {
        let tara = junior(idHex: "a", tier: 1, gender: "Girls")
        let ian  = junior(idHex: "b", tier: 1, gender: "Girls")
        XCTAssertTrue(LadderView.sameLadder(tara, ian),
                      "Same city+gender+tier non-yellow → same ladder, no friend gate")
    }

    func testDifferentTierJuniorsRequireFriend() {
        let a = junior(idHex: "a", tier: 1)
        let b = junior(idHex: "b", tier: 3)
        XCTAssertFalse(LadderView.sameLadder(a, b),
                       "Different tier → different ladder, friend gate must apply")
    }

    func testDifferentCityJuniorsRequireFriend() {
        let atl = junior(idHex: "a", tier: 1, city: "Atlanta")
        let clt = junior(idHex: "b", tier: 1, city: "Charlotte")
        XCTAssertFalse(LadderView.sameLadder(atl, clt),
                       "Different city → different ladder")
    }

    func testDifferentGenderJuniorsRequireFriend() {
        let boy  = junior(idHex: "a", tier: 1, gender: "Boys")
        let girl = junior(idHex: "b", tier: 1, gender: "Girls")
        XCTAssertFalse(LadderView.sameLadder(boy, girl),
                       "Different gender → different ladder")
    }

    func testYellowSameTierDifferentAgeRequireFriend() {
        let u14 = junior(idHex: "a", tier: 5, dob: "2014-06-01") // ~12 → 14U
        let u16 = junior(idHex: "b", tier: 5, dob: "2011-06-01") // ~15 → 16U
        XCTAssertFalse(LadderView.sameLadder(u14, u16),
                       "Yellow ball with different age buckets → different ladders")
    }

    func testYellowSameTierSameAgeAreSameLadder() {
        let a = junior(idHex: "a", tier: 5, dob: "2014-06-01")
        let b = junior(idHex: "b", tier: 5, dob: "2014-06-15")
        XCTAssertTrue(LadderView.sameLadder(a, b),
                      "Same yellow tier + same age bucket → same ladder")
    }

    func testCityNormalizationAllowsSameLadder() {
        // "atlanta GA" and "Downtown ATL" both normalize to "Atlanta"
        // via LadderView.normalizeCity, so they share a ladder.
        let a = junior(idHex: "a", tier: 1, city: "atlanta GA")
        let b = junior(idHex: "b", tier: 1, city: "Downtown ATL")
        XCTAssertTrue(LadderView.sameLadder(a, b),
                      "Differently-spelled cities that normalize to the same canonical name → same ladder")
    }

    func testEmptyCityNeverShareLadder() {
        let a = junior(idHex: "a", tier: 1, city: "")
        let b = junior(idHex: "b", tier: 1, city: "")
        XCTAssertFalse(LadderView.sameLadder(a, b),
                       "Empty city should never match - we can't claim 'same ladder' without a city")
    }
}

// MARK: - Family Plan helpers
//
// Coverage for the Family Plan signup flow (Phase 1b). These pin the
// pricing display strings, plan-tier branching (allowsKids), kid-account
// auth synthesis (synthetic email + isSynthetic check), and the
// FamilyAutoUsername.suggestDeterministic helper used in ContentView.
// If any of these regress the signup flow either misbills or fails to
// provision a kid account.

final class FamilyPlanTierTests: XCTestCase {

    func testAllowsKidsOnlyOnFamilyTier() {
        XCTAssertFalse(FamilyPlanTier.individual.allowsKids)
        XCTAssertTrue(FamilyPlanTier.family.allowsKids)
    }

    func testDisplayPricesMatchTaraSpec() {
        // Tara 2026-05-18: Individual $6.99/mo, Family STARTING AT
        // $10.99/mo (scales per playing member - see familyPrice).
        // displayPrice is the "starting at" label - the live scaled
        // label comes from FamilyPlanTier.familyPrice(memberCount:).
        XCTAssertEqual(FamilyPlanTier.individual.displayPrice, "$6.99 / mo")
        XCTAssertEqual(FamilyPlanTier.family.displayPrice,     "$10.99 / mo")
    }

    /// Pin the per-member pricing scale Tara locked 2026-05-14.
    /// Regression guard: the function silently dropped its argument
    /// once and returned a flat $10.99 - causing "Family of 3 playing"
    /// to show $10.99 on the paywall. This test fails if anyone
    /// re-flattens it.
    func testFamilyPriceScalesByPlayingMemberCount() {
        // Below 2 clamps to base so a 0-passed `displayPrice` callsite
        // still shows "starting at $10.99".
        XCTAssertEqual(FamilyPlanTier.familyPrice(memberCount: 0), "$10.99 / mo")
        XCTAssertEqual(FamilyPlanTier.familyPrice(memberCount: 1), "$10.99 / mo")
        XCTAssertEqual(FamilyPlanTier.familyPrice(memberCount: 2), "$10.99 / mo")
        XCTAssertEqual(FamilyPlanTier.familyPrice(memberCount: 3), "$14.99 / mo")
        XCTAssertEqual(FamilyPlanTier.familyPrice(memberCount: 4), "$18.99 / mo")
        XCTAssertEqual(FamilyPlanTier.familyPrice(memberCount: 5), "$22.99 / mo")
    }

    /// Pin the 5-SKU split (Tara 2026-05-18). One Individual product +
    /// four Family products, one per playing-member count 2/3/4/5.
    /// These IDs are what App Store Connect AND the local .storekit
    /// file MUST mirror exactly; renaming any one of them is a 3-place
    /// coordinated change (ASC + .storekit + this test).
    func testStoreKitProductIDsMatchAppStoreConnectExpectations() {
        XCTAssertEqual(FamilyPlanTier.individual.storeKitProductID(), "com.volee.individual")
        XCTAssertEqual(FamilyPlanTier.individual.storeKitProductID(memberCount: 5),
                       "com.volee.individual",
                       "Individual ignores memberCount")
        XCTAssertEqual(FamilyPlanTier.family.storeKitProductID(memberCount: 2), "com.volee.family2")
        XCTAssertEqual(FamilyPlanTier.family.storeKitProductID(memberCount: 3), "com.volee.family3")
        XCTAssertEqual(FamilyPlanTier.family.storeKitProductID(memberCount: 4), "com.volee.family4")
        XCTAssertEqual(FamilyPlanTier.family.storeKitProductID(memberCount: 5), "com.volee.family5")
    }

    /// Below-2 clamps up to the family2 SKU; above-5 clamps down to family5.
    /// Defensive against UI bugs that might pass a stale memberCount.
    func testFamilyStoreKitProductIDClampsOutOfRangeCounts() {
        XCTAssertEqual(FamilyPlanTier.family.storeKitProductID(memberCount: 0), "com.volee.family2")
        XCTAssertEqual(FamilyPlanTier.family.storeKitProductID(memberCount: 1), "com.volee.family2")
        XCTAssertEqual(FamilyPlanTier.family.storeKitProductID(memberCount: 99), "com.volee.family5")
    }

    /// `SubscriptionManager.allProductIDs` pulls from this list. Must
    /// stay in sync with ASC + .storekit. If you rename any product
    /// in ASC, update this list too. No-dot form: the original
    /// `com.volee.family.2` was locked by an earlier ASC delete (Apple
    /// holds product IDs for ~6 months post-removal), so we ship the
    /// `com.volee.familyN` form that Apple lets us create fresh.
    func testAllStoreKitProductIDsEnumeratesEveryASCEntry() {
        XCTAssertEqual(FamilyPlanTier.allStoreKitProductIDs, [
            "com.volee.individual",
            "com.volee.family2",
            "com.volee.family3",
            "com.volee.family4",
            "com.volee.family5",
        ])
    }

    func testRawValuesMatchDBPlanTierCheck() {
        // The CHECK on family_groups.plan_tier accepts exactly these strings
        // (plus the deprecated 'student' value the DB still tolerates for
        // back-compat). If you rename one, update the migration too.
        XCTAssertEqual(FamilyPlanTier.individual.rawValue, "individual")
        XCTAssertEqual(FamilyPlanTier.family.rawValue,     "family")
    }

    /// Pin the post-2026-05-14 removal: the Swift enum no longer
    /// surfaces .student. A future row with plan_tier='student' must
    /// FAIL to decode rather than silently round-trip - that's how the
    /// app surfaces orphan rows for cleanup.
    func testStudentTierRemovedFromEnum() {
        XCTAssertNil(FamilyPlanTier(rawValue: "student"),
                     "Student tier was removed 2026-05-14 - decoding 'student' must return nil so any orphan rows surface as decode failures.")
        XCTAssertFalse(FamilyPlanTier.allCases.contains(where: { $0.rawValue == "student" }))
    }

    /// Same as above for family_plus_one (dropped 2026-05-18).
    func testFamilyPlusOneTierRemovedFromEnum() {
        XCTAssertNil(FamilyPlanTier(rawValue: "family_plus_one"),
                     "family_plus_one was dropped 2026-05-18 when the family plan became scale-by-count with 4 separate SKUs.")
        XCTAssertFalse(FamilyPlanTier.allCases.contains(where: { $0.rawValue == "family_plus_one" }))
    }
}

final class FamilyKidEmailTests: XCTestCase {

    func testSyntheticEmailLowercaseAndSuffix() {
        XCTAssertEqual(FamilyKidEmail.email(forUsername: "Lucy_V"), "lucy_v@kid.volee.local")
        XCTAssertEqual(FamilyKidEmail.email(forUsername: "max"),    "max@kid.volee.local")
    }

    func testIsSyntheticDetectsKidAddresses() {
        XCTAssertTrue(FamilyKidEmail.isSynthetic("lucy_v@kid.volee.local"))
        XCTAssertTrue(FamilyKidEmail.isSynthetic("LUCY_V@kid.volee.local"))
        XCTAssertFalse(FamilyKidEmail.isSynthetic("alex@gmail.com"))
        XCTAssertFalse(FamilyKidEmail.isSynthetic("kid@volee.local"),
                       "Email must end with @kid.volee.local exactly - different subdomain isn't synthetic.")
    }
}

final class FamilyAutoUsernameTests: XCTestCase {

    func testStripsSpacesAndPunctuation() {
        // "Lucy Van Der Meer" → "lucyvandermeer" (14) → first 12 = "lucyvanderme"
        XCTAssertEqual(
            FamilyAutoUsername.suggestDeterministic(forName: "Lucy Van Der Meer", suffix: 0473),
            "lucyvanderme0473",
            "Strips spaces; takes first 12 chars; appends 4-digit suffix."
        )
    }

    func testFallsBackToKidWhenNameIsEmpty() {
        XCTAssertEqual(
            FamilyAutoUsername.suggestDeterministic(forName: "", suffix: 1),
            "kid0001"
        )
    }

    func testNoSpecialCharactersLeak() {
        // Name with apostrophes, hyphens, accents - the edge function's
        // regex `^[a-zA-Z0-9_]+$` would reject any of these surviving.
        let result = FamilyAutoUsername.suggestDeterministic(
            forName: "John O'Sully-Greene",
            suffix: 42
        )
        XCTAssertEqual(result, "johnosullygr0042")
        XCTAssertNotNil(
            result.range(of: "^[a-zA-Z0-9_]+$", options: .regularExpression),
            "Auto-username must satisfy the edge function's regex"
        )
    }

    func testSuffixWrapsAt9999() {
        // Defensive - even an absurd suffix should still produce a 4-digit
        // tail, not a 5-digit overflow.
        let result = FamilyAutoUsername.suggestDeterministic(forName: "Lucy", suffix: 12_345_678)
        XCTAssertTrue(result.hasPrefix("lucy"))
        XCTAssertEqual(result.count, "lucy".count + 4,
                       "Suffix should always be exactly 4 digits.")
    }
}

// MARK: - Open challenge "still acceptable" filter
//
// Regression for Tara 2026-05-03: the Open tab badge said "1" while the
// list said "0 available." Cause: the badge counted ALL of others' open
// challenges, but the list hides anything ending within the next hour
// (the "by the time the user taps Accept the picker default would already
// be past the end" guard). Now both call sites share Challenge.isAcceptableOpenChallenge.
//
// These tests pin the helper so the badge and the list never silently drift again.

final class OpenChallengeAcceptableTests: XCTestCase {

    private func makeOpen(end: Date?) -> Challenge {
        Challenge(
            id: UUID(),
            from_user: UUID(),
            to_user: nil,
            sport: "tennis",
            message: nil,
            status: "pending",
            scheduled_for: nil,
            scheduled_for_end: end,
            location_name: nil, location_lat: nil, location_lng: nil,
            counter_offer_date: nil, counter_offer_message: nil,
            counter_offer_location: nil, counter_offer_by: nil,
            match_format: nil,
            challenge_type: "open",
            range_miles: nil, city: nil, is_ranked: nil,
            guest_fee: nil, balls_provided: nil, court_info: nil, advice: nil,
            created_at: nil, updated_at: nil,
            proposed_score: nil, proposed_winner: nil, proposed_by: nil,
            cancelled_by: nil, score_disputed_at: nil, rating_window: nil
        )
    }

    private func makeDirect() -> Challenge {
        Challenge(
            id: UUID(),
            from_user: UUID(),
            to_user: UUID(),
            sport: "tennis", message: nil, status: "pending",
            scheduled_for: nil, scheduled_for_end: nil,
            location_name: nil, location_lat: nil, location_lng: nil,
            counter_offer_date: nil, counter_offer_message: nil,
            counter_offer_location: nil, counter_offer_by: nil,
            match_format: nil,
            challenge_type: "direct",
            range_miles: nil, city: nil, is_ranked: nil,
            guest_fee: nil, balls_provided: nil, court_info: nil, advice: nil,
            created_at: nil, updated_at: nil,
            proposed_score: nil, proposed_winner: nil, proposed_by: nil,
            cancelled_by: nil, score_disputed_at: nil, rating_window: nil
        )
    }

    func testOpenWithNoEndTimeIsAcceptable() {
        XCTAssertTrue(makeOpen(end: nil).isAcceptableOpenChallenge)
    }

    func testOpenEndingTwoHoursOutIsAcceptable() {
        let end = Date().addingTimeInterval(2 * 3600)
        XCTAssertTrue(makeOpen(end: end).isAcceptableOpenChallenge)
    }

    func testOpenEndingInThirtyMinutesIsHidden() {
        // The 1-hour cushion: a post that closes in 30 min would have
        // already-past-window picker defaults by tap time.
        let end = Date().addingTimeInterval(30 * 60)
        XCTAssertFalse(makeOpen(end: end).isAcceptableOpenChallenge,
                       "Posts ending within the 1-hour cushion must be hidden from the list AND not counted in the badge.")
    }

    func testOpenAlreadyExpiredIsHidden() {
        let end = Date().addingTimeInterval(-3600)
        XCTAssertFalse(makeOpen(end: end).isAcceptableOpenChallenge)
    }

    func testDirectChallengeNeverAcceptableAsOpen() {
        XCTAssertFalse(makeDirect().isAcceptableOpenChallenge,
                       "A direct challenge isn't an open post - should never count toward the Open tab.")
    }
}

// MARK: - UTC ISO8601 helper (regression for the open-challenge accept bug)
//
// The Supabase Swift SDK was emitting Date as a TZ-stripped local string
// ("2026-04-29T10:00:00") which PG re-interpreted as UTC, shifting the
// user's intent by 4 hours. We bypass the SDK by hand-formatting a
// canonical UTC string. This test pins the format so any future
// formatter regression (or someone "improving" it back to ISO8601DateFormatter)
// surfaces immediately.

final class UTCISO8601Tests: XCTestCase {

    /// Build a Date from UTC components so the test isn't sensitive to
    /// hardcoded epoch values (which I keep getting wrong).
    private func utc(_ year: Int, _ month: Int, _ day: Int,
                     _ hour: Int = 0, _ minute: Int = 0) -> Date {
        var c = DateComponents()
        c.year = year; c.month = month; c.day = day
        c.hour = hour; c.minute = minute; c.second = 0
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(from: c)!
    }

    func testFormatsKnown2026DateCorrectly() {
        XCTAssertEqual(
            ChallengeRepository.utcISO8601String(from: utc(2026, 4, 29, 14, 0)),
            "2026-04-29T14:00:00Z"
        )
    }

    func testFormatsReferenceDate() {
        // Foundation reference date = 2001-01-01 00:00:00 UTC
        XCTAssertEqual(
            ChallengeRepository.utcISO8601String(from: Date(timeIntervalSinceReferenceDate: 0)),
            "2001-01-01T00:00:00Z"
        )
    }

    func testFormatsAfternoonUTC() {
        XCTAssertEqual(
            ChallengeRepository.utcISO8601String(from: utc(2026, 4, 29, 18, 0)),
            "2026-04-29T18:00:00Z"
        )
    }
}

// MARK: - Age helpers (regression for parent-guardian gating)

final class AgeHelperTests: XCTestCase {

    func testIsMinorTrueForUnder18() {
        let dob = Calendar.current.date(byAdding: .year, value: -14, to: Date())!
        XCTAssertTrue(isMinor(dob: dob))
    }

    func testIsMinorFalseForAdult() {
        let dob = Calendar.current.date(byAdding: .year, value: -25, to: Date())!
        XCTAssertFalse(isMinor(dob: dob))
    }

    func testYellowAgeGroupBuckets() {
        let cal = Calendar.current
        let now = Date()
        XCTAssertEqual(yellowAgeGroup(forDOB: cal.date(byAdding: .year, value: -10, to: now)!), "12U")
        XCTAssertEqual(yellowAgeGroup(forDOB: cal.date(byAdding: .year, value: -13, to: now)!), "14U")
        XCTAssertEqual(yellowAgeGroup(forDOB: cal.date(byAdding: .year, value: -15, to: now)!), "16U")
        XCTAssertEqual(yellowAgeGroup(forDOB: cal.date(byAdding: .year, value: -17, to: now)!), "18U")
        XCTAssertEqual(yellowAgeGroup(forDOB: cal.date(byAdding: .year, value: -25, to: now)!), "18U",
                       "Adults still bucket to 18U for now")
    }
}

// MARK: - MatchFormat.estimatedDuration
//
// PickAcceptTimeSheet uses `estimatedDuration` to compute the implied match
// END time from the picked START time. If these numbers drift away from the
// human-readable `estimatedTime` strings, the "You'll play 3:00 – 3:45"
// label in the sheet will lie about the actual locked-in end. Lock the
// values down so a future "let me round these to nicer numbers" PR doesn't
// silently change behavior.

final class MatchFormatDurationTests: XCTestCase {
    func testFast4Is45Minutes() {
        XCTAssertEqual(MatchFormat.fast4.estimatedDuration, 45 * 60)
    }
    func testProSetIs60Minutes() {
        XCTAssertEqual(MatchFormat.proSet.estimatedDuration, 60 * 60)
    }
    func testBestOf3Is90Minutes() {
        XCTAssertEqual(MatchFormat.bestOf3.estimatedDuration, 90 * 60)
    }
    func testCasualHasNoFixedDuration() {
        // Casual matches are open-ended - the accepter locks in a single
        // moment and there's no end timestamp written. Surfacing nil here
        // tells PickAcceptTimeSheet to skip the implied-end UI for Casual.
        XCTAssertNil(MatchFormat.unstructured.estimatedDuration)
    }

    /// VoleeDate is the single source of truth for date copy in the app.
    /// Rules (per design): show "Today" / "Tomorrow" / "Yesterday" for
    /// nearby days; "Mon, Apr 29" otherwise; NEVER show the year. These
    /// tests pin those rules so a future "let me make the date prettier"
    /// PR can't quietly reintroduce a year string.
    func testVoleeDateTodayTomorrowYesterday() {
        let now = Date()
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: now)!
        let yesterday = cal.date(byAdding: .day, value: -1, to: now)!
        XCTAssertEqual(VoleeDate.day(now, calendar: cal, now: now), "Today")
        XCTAssertEqual(VoleeDate.day(tomorrow, calendar: cal, now: now), "Tomorrow")
        XCTAssertEqual(VoleeDate.day(yesterday, calendar: cal, now: now), "Yesterday")
    }

    /// Days more than a day out should render as "EEE, MMM d" - and the
    /// string must NEVER contain a 4-digit year. This is the regression
    /// guard for the "April 29 2026" cluttered-output bug.
    func testVoleeDateNeverIncludesYear() {
        let cal = Calendar.current
        // Pick a date a couple weeks out so it's neither Today/Tomorrow
        // nor Yesterday - we hit the EEE, MMM d branch.
        let future = cal.date(byAdding: .day, value: 14, to: Date())!
        let s = VoleeDate.day(future, calendar: cal, now: Date())
        // Comma between weekday and month, e.g. "Mon, Apr 29".
        XCTAssertTrue(s.contains(","),
                      "Expected weekday-comma format, got '\(s)'")
        // No 4-digit year sequence anywhere in the output.
        let yearRegex = try! NSRegularExpression(pattern: "\\b(19|20)\\d{2}\\b")
        let range = NSRange(s.startIndex..<s.endIndex, in: s)
        XCTAssertEqual(yearRegex.numberOfMatches(in: s, range: range), 0,
                       "Date string '\(s)' must not contain a year - VoleeDate rules.")
    }

    /// dayAndTime must compose the day part with " at <time>". Verifies
    /// the "Today at 3:00 PM" copy that drives action-item subtitles.
    func testVoleeDateDayAndTimeUsesTodayPrefix() {
        let now = Date()
        let cal = Calendar.current
        let s = VoleeDate.dayAndTime(now, calendar: cal, now: now)
        XCTAssertTrue(s.hasPrefix("Today at "),
                      "Expected 'Today at <time>', got '\(s)'")
    }

    /// dayAndRange must produce "Today, 10:00 AM – 2:00 PM" form (one
    /// day part, comma, start–end). Verifies the open-challenge window
    /// rendering on cards.
    func testVoleeDateDayAndRangeFormat() {
        let cal = Calendar.current
        let start = cal.date(bySettingHour: 10, minute: 0, second: 0, of: Date())!
        let end   = cal.date(bySettingHour: 14, minute: 0, second: 0, of: Date())!
        let s = VoleeDate.dayAndRange(start: start, end: end, calendar: cal, now: Date())
        XCTAssertTrue(s.hasPrefix("Today, "),
                      "Expected 'Today, ...' prefix for same-day range, got '\(s)'")
        XCTAssertTrue(s.contains(" – "),
                      "Expected en-dash separator in range, got '\(s)'")
    }

    /// Tara 2026-05-14: the OLD "implied end must stay inside the
    /// window" rule was dropped. Accepter can now pick any time in
    /// [windowStart, windowEnd] - the implied match end may spill past
    /// the window and that's OK ("they figure it out later"). This
    /// test pins the math used by the gold "May run past their window"
    /// warning in PickAcceptTimeSheet.
    func testLateAcceptImpliesEndPastWindow() {
        let cal = Calendar.current
        let windowStart = cal.date(from: DateComponents(year: 2026, month: 5, day: 1, hour: 10))!
        let windowEnd   = cal.date(from: DateComponents(year: 2026, month: 5, day: 1, hour: 16))!  // 10-4
        // Accept at 3:50pm with Fast4 (45m): match runs to 4:35pm,
        // which IS past the window. UI should still allow this and
        // show the gold "May run past" advisory.
        let chosenStart = cal.date(from: DateComponents(year: 2026, month: 5, day: 1, hour: 15, minute: 50))!
        let duration = MatchFormat.fast4.estimatedDuration!
        let impliedEnd = chosenStart.addingTimeInterval(duration)
        XCTAssertGreaterThan(impliedEnd, windowEnd,
                             "3:50pm + 45m should imply 4:35pm, which is past 4pm. The picker must accept this; SQL accept_open_challenge no longer rejects it.")
        XCTAssertGreaterThanOrEqual(chosenStart, windowStart)
        XCTAssertLessThanOrEqual(chosenStart, windowEnd)
        // Best of 3 (90m) at the same chosen start: 5:20pm. Also past.
        let bo3 = MatchFormat.bestOf3.estimatedDuration!
        XCTAssertGreaterThan(chosenStart.addingTimeInterval(bo3), windowEnd)
    }
}

// MARK: - Reminder persistence (sender-side option-b auto-cancel/reschedule)
//
// Pins ReminderStore's roundtrip + index behavior. The sweep in ReminderSync
// relies on `allStoredChallengeIds()` to enumerate stored entries, so an
// off-by-one in the index would silently leak stale local notifications.
//
// All tests use a fresh UUID() per case so they don't collide with each
// other or with any real challenges that happened to be stored on the
// simulator's UserDefaults from a previous run.

final class ReminderStoreTests: XCTestCase {

    private func samplePrefs() -> ReminderPrefs {
        var p = ReminderPrefs.default(for: Date().addingTimeInterval(86400))
        p.oneDay = true
        p.morningOf = true
        return p
    }

    func testSaveLoadRoundtrip() {
        let id = UUID()
        let prefs = samplePrefs()
        ReminderStore.save(prefs, challengeId: id)
        defer { ReminderStore.clear(challengeId: id) }

        let loaded = ReminderStore.load(challengeId: id)
        XCTAssertNotNil(loaded)
        XCTAssertEqual(loaded?.oneDay,    true)
        XCTAssertEqual(loaded?.morningOf, true)
        XCTAssertEqual(loaded?.twoDays,   false)
        XCTAssertEqual(loaded?.custom,    false)
    }

    func testLoadMissingReturnsNil() {
        // Brand-new UUID has never been saved.
        XCTAssertNil(ReminderStore.load(challengeId: UUID()))
    }

    func testClearRemovesEntryAndIndex() {
        let id = UUID()
        ReminderStore.save(samplePrefs(), challengeId: id)
        XCTAssertTrue(ReminderStore.allStoredChallengeIds().contains(id),
                      "Saved id should appear in the index.")

        ReminderStore.clear(challengeId: id)
        XCTAssertNil(ReminderStore.load(challengeId: id))
        XCTAssertFalse(ReminderStore.allStoredChallengeIds().contains(id),
                       "Cleared id should NOT appear in the index. If this regresses, ReminderSync will keep re-scheduling cancelled reminders.")
    }

    func testIndexTracksMultipleChallenges() {
        // Both ids saved → both in the index. Order doesn't matter.
        let idA = UUID()
        let idB = UUID()
        ReminderStore.save(samplePrefs(), challengeId: idA)
        ReminderStore.save(samplePrefs(), challengeId: idB)
        defer {
            ReminderStore.clear(challengeId: idA)
            ReminderStore.clear(challengeId: idB)
        }
        let stored = ReminderStore.allStoredChallengeIds()
        XCTAssertTrue(stored.contains(idA))
        XCTAssertTrue(stored.contains(idB))
    }

    /// notificationIds(for:) is the contract ReminderPrefs.cancel relies on:
    /// 5 stable IDs derived from the challenge UUID. If anyone renames a
    /// preset suffix without updating both schedule + cancel, alerts will
    /// stack instead of overwrite. This test pins the contract.
    func testNotificationIdsAreStableAndUnique() {
        let id = UUID()
        let ids = ReminderPrefs.notificationIds(for: id)
        XCTAssertEqual(ids.count, 5, "Five presets: 2d, 1d, night, morning, custom.")
        XCTAssertEqual(Set(ids).count, 5, "All ids must be unique.")
        let uuidStr = id.uuidString
        for id in ids {
            XCTAssertTrue(id.hasPrefix("match_reminder_\(uuidStr)"),
                          "Id \(id) should namespace by challenge uuid so cancel() can find it.")
        }
    }

    /// ReminderPrefs is Codable so the JSON roundtrip stays stable across
    /// app launches. Pins both the toggle fields and the Date fields.
    func testCodableRoundtripPreservesAllFields() throws {
        var original = samplePrefs()
        original.twoDays = true
        original.nightBefore = true
        original.custom = true

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ReminderPrefs.self, from: data)

        XCTAssertEqual(decoded, original,
                       "If this fails, ReminderStore can't reliably resurrect saved prefs after an app relaunch.")
    }
}

// MARK: - ReminderSync (sweep behavior)
//
// These pin the cancel-vs-reschedule decision tree per challenge state.
// We can't easily assert what got scheduled (UNUserNotificationCenter
// is async + system-controlled), but we CAN assert what ReminderStore
// looks like after the sweep, which is the observable side effect for
// downstream callers.
//
// Key invariants:
//   - declined / cancelled / completed → stored prefs removed
//   - row missing in current list      → stored prefs removed
//   - unaccepted open challenge        → stored prefs remain (poster
//                                          is holding for someone to
//                                          accept)
//   - accepted with scheduled_for      → stored prefs remain
//                                          (reschedule keeps them, just
//                                          updates the local notifs)

final class ReminderSyncTests: XCTestCase {

    private func sample() -> ReminderPrefs {
        var p = ReminderPrefs.default(for: Date().addingTimeInterval(86400))
        p.oneDay = true
        return p
    }

    /// Build a Challenge with any status / type. Defaults match an
    /// accepted direct challenge an hour from now - tests override only
    /// the fields they care about.
    private func makeChallenge(
        id: UUID = UUID(),
        type: String = "direct",
        status: String = "accepted",
        toUser: UUID? = UUID(),
        scheduledFor: Date? = Date().addingTimeInterval(3600)
    ) -> Challenge {
        Challenge(
            id: id,
            from_user: UUID(),
            to_user: toUser,
            sport: "tennis", message: nil, status: status,
            scheduled_for: scheduledFor, scheduled_for_end: nil,
            location_name: nil, location_lat: nil, location_lng: nil,
            counter_offer_date: nil, counter_offer_message: nil,
            counter_offer_location: nil, counter_offer_by: nil,
            match_format: nil,
            challenge_type: type,
            range_miles: nil, city: nil, is_ranked: nil,
            guest_fee: nil, balls_provided: nil, court_info: nil, advice: nil,
            created_at: nil, updated_at: nil,
            proposed_score: nil, proposed_winner: nil, proposed_by: nil,
            cancelled_by: nil, score_disputed_at: nil, rating_window: nil
        )
    }

    @MainActor
    func testDeclinedChallengeClearsStoredPrefs() {
        let id = UUID()
        ReminderStore.save(sample(), challengeId: id)
        defer { ReminderStore.clear(challengeId: id) }

        let declined = makeChallenge(id: id, status: "declined")
        ReminderSync.syncWithCurrentChallenges([declined]) { _ in "Alex" }

        XCTAssertNil(ReminderStore.load(challengeId: id),
                     "A declined challenge must drop its stored reminder prefs.")
    }

    @MainActor
    func testCancelledChallengeClearsStoredPrefs() {
        let id = UUID()
        ReminderStore.save(sample(), challengeId: id)
        defer { ReminderStore.clear(challengeId: id) }

        let cancelled = makeChallenge(id: id, status: "cancelled")
        ReminderSync.syncWithCurrentChallenges([cancelled]) { _ in "Alex" }

        XCTAssertNil(ReminderStore.load(challengeId: id))
    }

    @MainActor
    func testCompletedChallengeClearsStoredPrefs() {
        let id = UUID()
        ReminderStore.save(sample(), challengeId: id)
        defer { ReminderStore.clear(challengeId: id) }

        let completed = makeChallenge(id: id, status: "completed")
        ReminderSync.syncWithCurrentChallenges([completed]) { _ in "Alex" }

        XCTAssertNil(ReminderStore.load(challengeId: id),
                     "A completed match is over - reminders for it are noise.")
    }

    @MainActor
    func testMissingChallengeClearsStoredPrefs() {
        let id = UUID()
        ReminderStore.save(sample(), challengeId: id)
        defer { ReminderStore.clear(challengeId: id) }

        // Empty current-challenges list: the row we have prefs for isn't
        // visible to the user anymore (RLS hid it or it was deleted).
        ReminderSync.syncWithCurrentChallenges([]) { _ in "Alex" }

        XCTAssertNil(ReminderStore.load(challengeId: id),
                     "Row missing from the live list must clear local prefs - otherwise stale notifications keep firing.")
    }

    /// CRITICAL: unaccepted open challenges must NOT drop their prefs.
    /// The poster set reminders intending them to fire relative to the
    /// accepter's chosen time. If we clear here, the poster's reminders
    /// would silently vanish before the match got scheduled.
    @MainActor
    func testUnacceptedOpenChallengePreservesPrefs() {
        let id = UUID()
        ReminderStore.save(sample(), challengeId: id)
        defer { ReminderStore.clear(challengeId: id) }

        let openPending = makeChallenge(
            id: id,
            type: "open",
            status: "pending",
            toUser: nil,
            scheduledFor: Date().addingTimeInterval(86400)
        )
        ReminderSync.syncWithCurrentChallenges([openPending]) { _ in "Anyone" }

        XCTAssertNotNil(ReminderStore.load(challengeId: id),
                        "Unaccepted open challenge MUST keep its prefs - the sweep is waiting for someone to lock the match time.")
    }

    /// Once accepted, the open challenge has a real scheduled_for and a
    /// real to_user. Sweep falls through to the reschedule path; stored
    /// prefs stay put (the schedule() call inside reschedule is a side
    /// effect we can't observe from this test, but the store stays
    /// authoritative for the NEXT sweep too).
    @MainActor
    func testAcceptedOpenChallengePreservesPrefs() {
        let id = UUID()
        ReminderStore.save(sample(), challengeId: id)
        defer { ReminderStore.clear(challengeId: id) }

        let openAccepted = makeChallenge(
            id: id,
            type: "open",
            status: "accepted",
            toUser: UUID(),
            scheduledFor: Date().addingTimeInterval(3600)
        )
        ReminderSync.syncWithCurrentChallenges([openAccepted]) { _ in "Alex" }

        XCTAssertNotNil(ReminderStore.load(challengeId: id),
                        "Accepted challenges trigger a reschedule, not a cancel - stored prefs must remain so future sweeps stay coherent.")
    }

    @MainActor
    func testAcceptedDirectChallengeWithFutureTimePreservesPrefs() {
        let id = UUID()
        ReminderStore.save(sample(), challengeId: id)
        defer { ReminderStore.clear(challengeId: id) }

        let direct = makeChallenge(id: id, type: "direct", status: "accepted")
        ReminderSync.syncWithCurrentChallenges([direct]) { _ in "Alex" }

        XCTAssertNotNil(ReminderStore.load(challengeId: id))
    }

    @MainActor
    func testChallengeWithoutScheduledTimeClearsStoredPrefs() {
        let id = UUID()
        ReminderStore.save(sample(), challengeId: id)
        defer { ReminderStore.clear(challengeId: id) }

        // Direct challenge with no time. This shouldn't happen in practice
        // (CLAUDE.md: direct challenges require both time and location),
        // but defensive: we can't anchor reminders without a time.
        let untimed = makeChallenge(
            id: id, type: "direct", status: "accepted",
            scheduledFor: nil
        )
        ReminderSync.syncWithCurrentChallenges([untimed]) { _ in "Alex" }

        XCTAssertNil(ReminderStore.load(challengeId: id),
                     "No scheduled_for = no anchor for reminders = clear them.")
    }
}

// MARK: - Reminder iOS notification integration
//
// Pure-logic tests above prove our decision tree. THIS test class proves
// the iOS plumbing actually works - that schedule() really adds requests
// to UNUserNotificationCenter, that cancel() really removes them, and
// that reschedule() snaps a request from one fire date to another via
// the stable IDs.
//
// Requires notification authorization on the test runner. If denied
// (e.g., fresh simulator with no permission), schedule() silently
// no-ops behind the auth gate and the test reports a skip. On a sim
// where Volee has been launched at least once and notifications were
// granted, these tests give real proof of iOS integration.
//
// Cleanup is mandatory - every test removes its own request IDs in a
// defer so an aborted run doesn't leak phantom reminders into the host
// app's notification queue.
import UserNotifications

final class ReminderNotificationIntegrationTests: XCTestCase {

    /// Polls authorization status. Returns true only if explicitly
    /// authorized - .notDetermined means we'd trigger a UI prompt that
    /// would hang an automated test, so we treat it as "skip".
    private func notificationsAuthorized() async -> Bool {
        await withCheckedContinuation { cont in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                cont.resume(returning: settings.authorizationStatus == .authorized
                                       || settings.authorizationStatus == .provisional)
            }
        }
    }

    /// Reads what's actually queued in the OS for a given challenge.
    private func pendingIds(matching challengeId: UUID) async -> [String] {
        let prefix = "match_reminder_\(challengeId.uuidString)"
        let all = await UNUserNotificationCenter.current().pendingNotificationRequests()
        return all.map(\.identifier).filter { $0.hasPrefix(prefix) }
    }

    /// Pulls the fire date components for a specific request.
    private func fireDate(forId id: String) async -> DateComponents? {
        let all = await UNUserNotificationCenter.current().pendingNotificationRequests()
        guard let req = all.first(where: { $0.identifier == id }) else { return nil }
        return (req.trigger as? UNCalendarNotificationTrigger)?.dateComponents
    }

    /// Build prefs with 2-day + 1-day selected so schedule should add
    /// exactly two requests. Picking presets that anchor on a long
    /// horizon (a future date) so the test doesn't actually fire any
    /// alerts during the test run.
    private func prefsWith2dAnd1d() -> ReminderPrefs {
        let future = Date().addingTimeInterval(7 * 86400) // 7 days out
        var p = ReminderPrefs.default(for: future)
        p.twoDays = true
        p.oneDay  = true
        return p
    }

    func testScheduleAddsExactlyTheSelectedPresets() async throws {
        guard await notificationsAuthorized() else {
            throw XCTSkip("Notification authorization not granted on this runner. To run this test, grant Volee notification permission in Simulator → Settings → Notifications.")
        }

        let challengeId = UUID()
        defer { ReminderPrefs.cancel(challengeId: challengeId) }

        let matchDate = Date().addingTimeInterval(7 * 86400)
        let prefs = prefsWith2dAnd1d()

        // schedule() is async via DispatchGroup → completion. Wrap in a
        // continuation so the test waits for the request adds to actually
        // hit UNUserNotificationCenter.
        await withCheckedContinuation { cont in
            prefs.schedule(challengeId: challengeId,
                           opponentName: "TestOpponent",
                           matchDate: matchDate) {
                cont.resume()
            }
        }

        let ids = await pendingIds(matching: challengeId)
        XCTAssertEqual(Set(ids),
                       ["match_reminder_\(challengeId.uuidString)_2d",
                        "match_reminder_\(challengeId.uuidString)_1d"],
                       "schedule() must add exactly the toggled-on presets - no extras, no misses.")
    }

    func testCancelRemovesAllScheduledRequests() async throws {
        guard await notificationsAuthorized() else {
            throw XCTSkip("Notification authorization not granted.")
        }

        let challengeId = UUID()
        // No defer cancel - we cancel as part of the test itself.

        let matchDate = Date().addingTimeInterval(7 * 86400)
        let prefs = prefsWith2dAnd1d()

        await withCheckedContinuation { cont in
            prefs.schedule(challengeId: challengeId,
                           opponentName: "TestOpponent",
                           matchDate: matchDate) {
                cont.resume()
            }
        }
        let preCount = await pendingIds(matching: challengeId).count
        XCTAssertEqual(preCount, 2, "Pre-condition: 2 requests should be pending.")

        ReminderPrefs.cancel(challengeId: challengeId)
        // removePendingNotificationRequests is fire-and-forget; give the
        // OS a beat to propagate. 200ms is plenty in practice.
        try await Task.sleep(nanoseconds: 200_000_000)

        let postCount = await pendingIds(matching: challengeId).count
        XCTAssertEqual(postCount, 0,
                       "cancel() must remove every request belonging to this challenge.")
    }

    /// The crown jewel: rescheduling shifts the fire dates to a new
    /// match time. This pins the counter-offer-accept behavior - same
    /// challenge id, new scheduled_for, notifications snap to the new
    /// times.
    func testRescheduleShiftsFireDatesToNewMatchTime() async throws {
        guard await notificationsAuthorized() else {
            throw XCTSkip("Notification authorization not granted.")
        }

        let challengeId = UUID()
        defer { ReminderPrefs.cancel(challengeId: challengeId) }

        let cal = Calendar.current
        // Match originally scheduled for noon, 7 days out. 1-day-before
        // would fire at noon, 6 days out.
        let originalMatch = cal.date(byAdding: .day, value: 7, to: cal.startOfDay(for: Date()))!
            .addingTimeInterval(12 * 3600)
        let originalFireDay = cal.date(byAdding: .day, value: 6, to: cal.startOfDay(for: Date()))!.addingTimeInterval(12 * 3600)

        var prefs = ReminderPrefs.default(for: originalMatch)
        prefs.oneDay = true
        ReminderStore.save(prefs, challengeId: challengeId)

        await withCheckedContinuation { cont in
            prefs.schedule(challengeId: challengeId,
                           opponentName: "TestOpponent",
                           matchDate: originalMatch) {
                cont.resume()
            }
        }

        let originalId = "match_reminder_\(challengeId.uuidString)_1d"
        let originalComps = await fireDate(forId: originalId)
        XCTAssertEqual(originalComps?.day, cal.component(.day, from: originalFireDay))

        // Counter-accept moves the match 2 hours later. reschedule() with
        // the new time should overwrite the existing request (stable ID).
        let newMatch = originalMatch.addingTimeInterval(2 * 3600)
        let newFireDay = originalFireDay.addingTimeInterval(2 * 3600)

        await withCheckedContinuation { cont in
            ReminderPrefs.reschedule(
                challengeId: challengeId,
                opponentName: "TestOpponent",
                newMatchDate: newMatch,
                completion: { cont.resume() }
            )
        }

        let newComps = await fireDate(forId: originalId)
        XCTAssertEqual(newComps?.day,    cal.component(.day, from: newFireDay))
        XCTAssertEqual(newComps?.hour,   cal.component(.hour, from: newFireDay),
                       "Reschedule must shift the hour component to match the new match time, not retain the original.")
    }

    /// CROWN JEWEL: full chain. ReminderSync.syncWithCurrentChallenges is
    /// what ChallengesView calls on every refresh; this test simulates the
    /// poster-side post-acceptance state and verifies that the iOS
    /// notification queue ends up with the right fire dates for the
    /// accepter's chosen time.
    ///
    /// Scenario:
    ///   1. Alice posts an open challenge with window Sat 2-4pm (the
    ///      poster's intended start), selects "1 day before" reminder.
    ///   2. PostOpenChallengeView.post() saved prefs to ReminderStore
    ///      WITHOUT scheduling iOS notifications (because no specific
    ///      match time yet).
    ///   3. Bob accepts and picks Sat 3pm. The challenge row now has
    ///      status=accepted, to_user=Bob, scheduled_for=Sat 3pm.
    ///   4. Alice opens the app → ChallengesView refreshes → calls
    ///      ReminderSync.syncWithCurrentChallenges → sweep sees the
    ///      accepted state with scheduled_for → calls reschedule →
    ///      iOS notification gets scheduled at Fri 3pm (1 day before
    ///      Bob's chosen 3pm time).
    @MainActor
    func testFullChainOpenPostThenAcceptScheduledAtChosenTime() async throws {
        guard await notificationsAuthorized() else {
            throw XCTSkip("Notification authorization not granted.")
        }

        let challengeId = UUID()
        defer {
            ReminderPrefs.cancel(challengeId: challengeId)
        }

        let cal = Calendar.current
        // Bob picks Sat 3pm.
        let bobsChosenTime = cal.date(byAdding: .day, value: 7, to: cal.startOfDay(for: Date()))!
            .addingTimeInterval(15 * 3600)
        // 1 day before Bob's 3pm = Fri 3pm.
        let expectedFire = bobsChosenTime.addingTimeInterval(-86400)

        // Step 1 + 2: Alice saved prefs at post time. No iOS scheduling yet.
        var alicesPrefs = ReminderPrefs.default(for: bobsChosenTime)
        alicesPrefs.oneDay = true
        ReminderStore.save(alicesPrefs, challengeId: challengeId)

        // Sanity: nothing in the iOS queue yet (this is what
        // PostOpenChallengeView's post() leaves us with).
        let preSweepIds = await pendingIds(matching: challengeId)
        XCTAssertEqual(preSweepIds, [],
                       "PRE-CONDITION: PostOpenChallengeView should NOT schedule iOS notifications - we hold prefs until acceptance.")

        // Step 3: build the post-acceptance challenge row state.
        let accepted = Challenge(
            id: challengeId,
            from_user: UUID(),      // Alice
            to_user: UUID(),        // Bob
            sport: "tennis", message: nil,
            status: "accepted",     // <-- the key transition
            scheduled_for: bobsChosenTime,  // <-- Bob's chosen time, locked in
            scheduled_for_end: nil,  // open RPC clears the range
            location_name: nil, location_lat: nil, location_lng: nil,
            counter_offer_date: nil, counter_offer_message: nil,
            counter_offer_location: nil, counter_offer_by: nil,
            match_format: nil,
            challenge_type: "open",
            range_miles: nil, city: nil, is_ranked: nil,
            guest_fee: nil, balls_provided: nil, court_info: nil, advice: nil,
            created_at: nil, updated_at: nil,
            proposed_score: nil, proposed_winner: nil, proposed_by: nil,
            cancelled_by: nil, score_disputed_at: nil, rating_window: nil
        )

        // Step 4: ChallengesView refresh → sync. This is the exact call
        // ChallengesView.loadChallenges makes.
        ReminderSync.syncWithCurrentChallenges([accepted]) { _ in "Bob" }

        // Sync's reschedule path is async (DispatchGroup → completion).
        // Give it a beat to land in the OS queue.
        try await Task.sleep(nanoseconds: 300_000_000)

        // The proof: iOS now has a 1-day-before request anchored to
        // Bob's chosen time, not Alice's window start.
        let scheduledId = "match_reminder_\(challengeId.uuidString)_1d"
        let comps = await fireDate(forId: scheduledId)
        XCTAssertNotNil(comps,
                        "After the sweep on an accepted challenge, iOS should hold a 1-day-before reminder. If this fails, the chain SendOpenChallenge → DB → refresh → sweep → reschedule → UNUserNotificationCenter is broken somewhere.")
        XCTAssertEqual(comps?.day,    cal.component(.day, from: expectedFire))
        XCTAssertEqual(comps?.hour,   cal.component(.hour, from: expectedFire))
        XCTAssertEqual(comps?.minute, cal.component(.minute, from: expectedFire))
    }

    /// Symmetric decline-side proof: sender's iOS notification queue gets
    /// cleaned out when the receiver declines, just from running the
    /// sweep over the updated DB state. No per-event push handlers needed.
    @MainActor
    func testFullChainSendThenDeclineCancelsIOSNotifications() async throws {
        guard await notificationsAuthorized() else {
            throw XCTSkip("Notification authorization not granted.")
        }

        let challengeId = UUID()
        defer { ReminderPrefs.cancel(challengeId: challengeId) }

        // Sender sends a direct challenge, schedules reminders at post time.
        let matchDate = Date().addingTimeInterval(7 * 86400)
        var prefs = ReminderPrefs.default(for: matchDate)
        prefs.oneDay = true
        prefs.twoDays = true
        ReminderStore.save(prefs, challengeId: challengeId)
        await withCheckedContinuation { cont in
            prefs.schedule(challengeId: challengeId,
                           opponentName: "Bob",
                           matchDate: matchDate) {
                cont.resume()
            }
        }

        let preCount = await pendingIds(matching: challengeId).count
        XCTAssertEqual(preCount, 2,
                       "Pre-condition: 2 iOS notifications should be pending after the sender's send.")

        // Receiver declines on their device. Next time the SENDER refreshes
        // their challenges list, this is the row they see.
        let declined = Challenge(
            id: challengeId,
            from_user: UUID(),
            to_user: UUID(),
            sport: "tennis", message: nil,
            status: "declined",   // <-- key transition
            scheduled_for: matchDate, scheduled_for_end: nil,
            location_name: nil, location_lat: nil, location_lng: nil,
            counter_offer_date: nil, counter_offer_message: nil,
            counter_offer_location: nil, counter_offer_by: nil,
            match_format: nil,
            challenge_type: "direct",
            range_miles: nil, city: nil, is_ranked: nil,
            guest_fee: nil, balls_provided: nil, court_info: nil, advice: nil,
            created_at: nil, updated_at: nil,
            proposed_score: nil, proposed_winner: nil, proposed_by: nil,
            cancelled_by: nil, score_disputed_at: nil, rating_window: nil
        )

        // The exact call ChallengesView.loadChallenges makes after the
        // refreshed list lands.
        ReminderSync.syncWithCurrentChallenges([declined]) { _ in "Bob" }
        try await Task.sleep(nanoseconds: 300_000_000)

        let postCount = await pendingIds(matching: challengeId).count
        XCTAssertEqual(postCount, 0,
                       "After a decline → sweep, the sender's iOS notification queue should be empty. If this fails, declined-challenge reminders will keep firing stale.")
        XCTAssertNil(ReminderStore.load(challengeId: challengeId),
                     "Stored prefs should also be cleared so the next sweep doesn't try to reschedule.")
    }
}

// MARK: - Glicko-2 rating system (Profile decode + inactiveWeeks math)
//
// Server-side math is validated against Glickman's published worked
// example by tests/sql/glicko2_glickman_worked_example.sql. This
// Swift-side block covers:
//   - Profile decodes cleanly with the new RD/volatility/last_match
//     columns present.
//   - Profile decodes cleanly with those columns ABSENT (back-compat
//     for any rows pre-dating the 2026-05-13 migration).
//   - inactiveWeeks honors the 4-week grace window.
//   - inactiveWeeks falls back to created_at when last_ranked_match_at
//     is nil (matches the server-side COALESCE in apply_activity_decay).

final class Glicko2ProfileTests: XCTestCase {

    private var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// Profile JSON includes the new Glicko-2 columns (RD, volatility,
    /// last_ranked_match_at). All three round-trip into the model.
    func testProfileDecodesWithGlicko2Columns() throws {
        let json = """
        {
          "id": "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
          "display_name": "Glicko Tester",
          "sport": "tennis",
          "rating": 425,
          "tier": 4,
          "bio": null, "avatar_url": null, "utr": null,
          "age_range": null, "city": "Atlanta",
          "created_at": "2026-04-01T10:00:00+00:00",
          "updated_at": "2026-05-13T10:00:00+00:00",
          "parent_name": null,
          "outside_tennis": null, "favorite_player": null, "other_sports": null,
          "gender": "Boys", "no_show_count": 0,
          "date_of_birth": null, "age_group": null, "username": null,
          "ntrp": null, "ntrp_source": null,
          "ball_type": null,
          "is_managing_parent": false,
          "rating_deviation": 97.4321,
          "rating_volatility": 0.060015,
          "last_ranked_match_at": "2026-05-10T18:30:00+00:00"
        }
        """.data(using: .utf8)!

        let profile = try decoder.decode(Profile.self, from: json)
        XCTAssertEqual(try XCTUnwrap(profile.rating_deviation),  97.4321, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(profile.rating_volatility), 0.060015, accuracy: 0.000001)
        XCTAssertNotNil(profile.last_ranked_match_at)
    }

    /// Older rows (or rows from the pre-Glicko era) lack the three new
    /// columns entirely. Must still decode - new fields default to nil.
    func testProfileDecodesWithoutGlicko2Columns() throws {
        let json = """
        {
          "id": "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
          "display_name": "Legacy Row",
          "sport": "tennis",
          "rating": 300,
          "tier": 3,
          "bio": null, "avatar_url": null, "utr": null,
          "age_range": null, "city": "Atlanta",
          "created_at": "2026-04-01T10:00:00+00:00",
          "updated_at": "2026-05-13T10:00:00+00:00",
          "parent_name": null,
          "outside_tennis": null, "favorite_player": null, "other_sports": null,
          "gender": "Boys", "no_show_count": 0,
          "date_of_birth": null, "age_group": null, "username": null,
          "ntrp": null, "ntrp_source": null
        }
        """.data(using: .utf8)!

        let profile = try decoder.decode(Profile.self, from: json)
        XCTAssertNil(profile.rating_deviation,
                     "Missing rating_deviation should decode to nil, NOT throw - otherwise legacy profiles can't load.")
        XCTAssertNil(profile.rating_volatility)
        XCTAssertNil(profile.last_ranked_match_at)
    }
}

final class InactiveWeeksTests: XCTestCase {

    private let cal = Calendar(identifier: .gregorian)

    /// Build a minimal Profile fixture with the two date anchors we care
    /// about. All the tennis-identity fields are nil since they don't
    /// affect inactiveWeeks.
    private func makeProfile(
        lastMatch: Date?,
        createdAt: Date?
    ) -> Profile {
        Profile(
            id: UUID(),
            display_name: "T",
            sport: "tennis",
            rating: 400,
            tier: 4,
            bio: nil, avatar_url: nil, utr: nil, age_range: nil,
            city: nil,
            created_at: createdAt,
            updated_at: nil,
            parent_name: nil,
            outside_tennis: nil, favorite_player: nil, other_sports: nil,
            gender: nil, no_show_count: 0,
            date_of_birth: nil, age_group: nil, username: nil,
            ntrp: nil, ntrp_source: nil,
            pending_ntrp: nil, ball_type: nil,
            is_managing_parent: false,
            rating_deviation: 100, rating_volatility: 0.06,
            last_ranked_match_at: lastMatch
        )
    }

    private func date(daysAgo days: Int) -> Date {
        Date().addingTimeInterval(-Double(days) * 86_400)
    }

    func testReturnsNilWithinGracePeriod() {
        // 3 weeks since last match = still in grace, no pill.
        let p = makeProfile(lastMatch: date(daysAgo: 21), createdAt: date(daysAgo: 365))
        XCTAssertNil(p.inactiveWeeks, "3 weeks idle is still within the 4-week grace window.")
    }

    func testReturnsValueAtFourWeeks() {
        // 28 days = exactly 4 weeks. Pill should now show.
        let p = makeProfile(lastMatch: date(daysAgo: 28), createdAt: date(daysAgo: 365))
        XCTAssertEqual(p.inactiveWeeks, 4)
    }

    func testReturnsHigherValueWhenLongIdle() {
        // 12 weeks idle.
        let p = makeProfile(lastMatch: date(daysAgo: 84), createdAt: date(daysAgo: 365))
        XCTAssertEqual(p.inactiveWeeks, 12)
    }

    /// Mirrors apply_activity_decay's `COALESCE(last_ranked_match_at,
    /// created_at, NOW())`: a brand-new account with no matches yet
    /// should NOT show the inactive pill during their grace period.
    func testFallsBackToCreatedAtWhenNoMatchYet() {
        // Created 2 weeks ago, never played a ranked match: still in
        // grace.
        let p = makeProfile(lastMatch: nil, createdAt: date(daysAgo: 14))
        XCTAssertNil(p.inactiveWeeks,
                     "New account that's never played a ranked match shouldn't be flagged inactive during the 4-week grace.")
    }

    func testFallsBackToCreatedAtAfterGrace() {
        // Created 6 weeks ago, never played: pill SHOULD show.
        let p = makeProfile(lastMatch: nil, createdAt: date(daysAgo: 42))
        XCTAssertEqual(p.inactiveWeeks, 6,
                       "Account that's existed for 6 weeks without a single ranked match should surface as 6 weeks inactive.")
    }

    func testReturnsNilWhenBothAnchorsMissing() {
        // Theoretically impossible (created_at is NOT NULL in the DB)
        // but defensive: nil out both anchors and confirm we don't
        // crash and don't surface a phantom pill.
        let p = makeProfile(lastMatch: nil, createdAt: nil)
        XCTAssertNil(p.inactiveWeeks)
    }
}

// MARK: - Yellow-ball age-group bucket (Tara 2026-05-14)
//
// Pins the Swift side of the yellow-ball age split. Mirrors the SQL
// `yellow_age_group(date)` function. If the bucket boundaries diverge
// between client and server, ranks computed at write-time (server) will
// disagree with the ladder a player sees (client). These tests pin the
// client side; tests/sql/yellow_age_group_buckets.sql pins the server.

final class YellowAgeGroupTests: XCTestCase {

    /// Build a yellow-ball profile fixture with the DOB plumbed through.
    /// Tier is the only field that matters beyond DOB - everything else
    /// is filler for the model's required fields.
    private func makeYellowProfile(dobString: String?, tier: Int = 5) -> Profile {
        Profile(
            id: UUID(),
            display_name: "T",
            sport: "tennis",
            rating: 500,
            tier: tier,
            bio: nil, avatar_url: nil, utr: nil, age_range: nil,
            city: nil, created_at: nil, updated_at: nil,
            parent_name: nil,
            outside_tennis: nil, favorite_player: nil, other_sports: nil,
            gender: "Boys", no_show_count: 0,
            date_of_birth: dobString, age_group: nil, username: nil,
            ntrp: nil, ntrp_source: nil,
            pending_ntrp: nil, ball_type: nil,
            is_managing_parent: false,
            rating_deviation: nil, rating_volatility: nil,
            last_ranked_match_at: nil
        )
    }

    /// Build a DOB string for a target current age.
    private func dobString(forAge years: Int) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let dob = cal.date(byAdding: .year, value: -years, to: Date())!
        let f = DateFormatter()
        f.calendar = cal
        f.locale   = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: dob)
    }

    func testUnder12BucketsTo12U() {
        for age in [5, 8, 11] {
            let p = makeYellowProfile(dobString: dobString(forAge: age))
            XCTAssertEqual(p.yellowAgeGroup, "12U", "age \(age) should bucket to 12U")
        }
    }

    func testTwelveAndThirteenBucketsTo14U() {
        for age in [12, 13] {
            let p = makeYellowProfile(dobString: dobString(forAge: age))
            XCTAssertEqual(p.yellowAgeGroup, "14U", "age \(age) should bucket to 14U")
        }
    }

    func testFourteenAndFifteenBucketsTo16U() {
        for age in [14, 15] {
            let p = makeYellowProfile(dobString: dobString(forAge: age))
            XCTAssertEqual(p.yellowAgeGroup, "16U", "age \(age) should bucket to 16U")
        }
    }

    func testSixteenAndSeventeenBucketsTo18U() {
        for age in [16, 17] {
            let p = makeYellowProfile(dobString: dobString(forAge: age))
            XCTAssertEqual(p.yellowAgeGroup, "18U", "age \(age) should bucket to 18U")
        }
    }

    func testEighteenPlusReturnsNil() {
        for age in [18, 25, 40] {
            let p = makeYellowProfile(dobString: dobString(forAge: age))
            XCTAssertNil(p.yellowAgeGroup,
                         "age \(age) is adult - no junior bucket. If this fails, an adult tier-5 row would land on a junior ladder.")
        }
    }

    func testNonYellowTierReturnsNil() {
        // A T3 (green) player with a kid DOB still gets nil - age-group
        // is a yellow-only concept.
        let p = makeYellowProfile(dobString: dobString(forAge: 10), tier: 3)
        XCTAssertNil(p.yellowAgeGroup,
                     "Only T5/T6 carry an age-group bucket. T3 players don't.")
    }

    func testMissingDOBReturnsNil() {
        let p = makeYellowProfile(dobString: nil)
        XCTAssertNil(p.yellowAgeGroup)
    }

    func testEmptyDOBReturnsNil() {
        let p = makeYellowProfile(dobString: "")
        XCTAssertNil(p.yellowAgeGroup)
    }

    func testBadDOBStringReturnsNil() {
        // Junk string shouldn't crash - should just return nil.
        let p = makeYellowProfile(dobString: "not-a-date")
        XCTAssertNil(p.yellowAgeGroup)
    }

    // MARK: sharesYellowAgeBucket

    func testSharesYellowAgeBucketSameGroup() {
        let a = makeYellowProfile(dobString: dobString(forAge: 12)) // 14U
        let b = makeYellowProfile(dobString: dobString(forAge: 13)) // 14U
        XCTAssertTrue(a.sharesYellowAgeBucket(b))
    }

    func testSharesYellowAgeBucketDifferentGroup() {
        let a = makeYellowProfile(dobString: dobString(forAge: 12)) // 14U
        let b = makeYellowProfile(dobString: dobString(forAge: 15)) // 16U
        XCTAssertFalse(a.sharesYellowAgeBucket(b),
                       "14U and 16U are different ladders - cross-age challenges allowed only via friend gate.")
    }

    func testSharesYellowAgeBucketTrueForNonYellow() {
        // T3 green players share regardless of DOB - age-group isn't part
        // of their bucket.
        let a = makeYellowProfile(dobString: dobString(forAge: 8), tier: 3)
        let b = makeYellowProfile(dobString: dobString(forAge: 16), tier: 3)
        XCTAssertTrue(a.sharesYellowAgeBucket(b))
    }

    /// NULL-safe: two yellow players both missing DOB bucket together
    /// (matches the SQL's `IS NOT DISTINCT FROM` semantic so they sort
    /// onto an "Unknown" sub-ladder rather than being mutually invisible).
    func testSharesYellowAgeBucketBothMissingDOB() {
        let a = makeYellowProfile(dobString: nil)
        let b = makeYellowProfile(dobString: nil)
        XCTAssertTrue(a.sharesYellowAgeBucket(b))
    }
}

// MARK: - Plan pricing (Tara 2026-05-13 v2)
//
// Pins:
//   - Individual = $6.99 / mo (was $5.99 before, was per-year before that)
//   - Family floor (≤2 playing) = $10.99 / mo
//   - Family @ 3 playing = $14.99 / mo
//   - Family @ 4+ playing = $18.99 / mo
//   - .student case is GONE from the enum (no student discount anymore)
//
// If a future refactor accidentally flattens or rescales pricing, these
// tests should slam the brakes before the change ships.

final class PlanPricingTests: XCTestCase {

    func testIndividualIsSixNinetyNine() {
        XCTAssertEqual(FamilyPlanTier.individual.displayPrice, "$6.99 / mo")
    }

    func testFamilyFloorAtTwoPlayingMembers() {
        // 0, 1, and 2 all clamp to $10.99 - signup minimum is 2 (parent
        // + 1 kid OR managing parent + 1 kid OR 1 parent + 1 kid).
        XCTAssertEqual(FamilyPlanTier.familyPrice(memberCount: 0), "$10.99 / mo")
        XCTAssertEqual(FamilyPlanTier.familyPrice(memberCount: 1), "$10.99 / mo")
        XCTAssertEqual(FamilyPlanTier.familyPrice(memberCount: 2), "$10.99 / mo")
    }

    func testFamilyAtThreePlayingMembers() {
        XCTAssertEqual(FamilyPlanTier.familyPrice(memberCount: 3), "$14.99 / mo")
    }

    func testFamilyAtFourPlayingMembers() {
        XCTAssertEqual(FamilyPlanTier.familyPrice(memberCount: 4), "$18.99 / mo")
    }

    /// memberCount 5 is the family cap (2 parents + 3 kids or 1 parent
    /// + 4 kids). Pricing extends one more step in the +$4/player
    /// pattern → $22.99. Anything above 5 clamps to that top tier -
    /// server-side max enforcement keeps it from ever happening in
    /// practice but the label should still be sane.
    func testFamilyAtFivePlayingMembers() {
        XCTAssertEqual(FamilyPlanTier.familyPrice(memberCount: 5), "$22.99 / mo")
        XCTAssertEqual(FamilyPlanTier.familyPrice(memberCount: 99), "$22.99 / mo")
    }

    /// .student was removed from the enum. CaseIterable shouldn't list
    /// it anywhere. Compile-time check via the case list, runtime check
    /// via the raw value.
    func testStudentTierIsGone() {
        let cases = FamilyPlanTier.allCases
        XCTAssertFalse(cases.contains(where: { $0.rawValue == "student" }),
                       "Student tier should be removed from FamilyPlanTier.")
        XCTAssertNil(FamilyPlanTier(rawValue: "student"),
                     "Decoding plan_tier='student' from the DB should now fail rather than silently land on a phantom case.")
    }
}

// MARK: - Pending NTRP cancel (regression for the 2026-05-18 silent-no-op bug)
//
// Tester reported the "Cancel pending change" button in Settings did
// nothing. Root cause: synthesized Encodable for an Optional<Double>
// property OMITS the key when the value is nil, so the PATCH body sent
// to PostgREST was `{}` and the column never cleared. The repository
// now uses an explicit encodeNil to emit JSON null. This test mirrors
// the encoder logic so the same shape can't silently regress.

final class PendingNTRPEncodingTests: XCTestCase {

    /// Same shape as the inner Update struct in
    /// ProfileRepository.setPendingNTRP. Kept in sync by eyeball - if
    /// you change the encoder there, mirror the change here.
    private struct PendingNTRPUpdate: Encodable {
        let pending_ntrp: Double?
        enum CodingKeys: String, CodingKey { case pending_ntrp }
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            if let v = pending_ntrp { try c.encode(v, forKey: .pending_ntrp) }
            else                    { try c.encodeNil(forKey: .pending_ntrp) }
        }
    }

    /// A nil pending value must produce `{"pending_ntrp":null}`, NOT
    /// `{}`. The empty-body case is what made the cancel button
    /// silently no-op against PostgREST.
    func testCancelEncodesAsExplicitNull() throws {
        let data = try JSONEncoder().encode(PendingNTRPUpdate(pending_ntrp: nil))
        let json = String(data: data, encoding: .utf8) ?? ""
        XCTAssertEqual(json, #"{"pending_ntrp":null}"#,
                       "Cancel must emit JSON null so PostgREST clears the column.")
    }

    /// A set value still encodes as a number, no regression on the
    /// happy path.
    func testSetValueEncodesAsNumber() throws {
        let data = try JSONEncoder().encode(PendingNTRPUpdate(pending_ntrp: 4.0))
        let json = String(data: data, encoding: .utf8) ?? ""
        XCTAssertEqual(json, #"{"pending_ntrp":4}"#,
                       "Set must emit the numeric value as the column update.")
    }

    /// The bug-shape: the synthesized Encodable on `let x: Double?`
    /// silently drops the key. This test exists to pin the failure
    /// mode itself, so future readers can SEE the problem instead of
    /// guessing why we wrote a custom encoder.
    func testSynthesizedEncoderDropsTheKeyAndIsTheBug() throws {
        struct Buggy: Encodable { let pending_ntrp: Double? }
        let data = try JSONEncoder().encode(Buggy(pending_ntrp: nil))
        let json = String(data: data, encoding: .utf8) ?? ""
        XCTAssertEqual(json, "{}",
                       "If this ever produces 'pending_ntrp:null', the Swift behavior changed and we can simplify setPendingNTRP.")
    }
}

// MARK: - Doubles auto-confirm copy (PRD F7, 2026-09-09)

final class DoublesAutoConfirmCopyTests: XCTestCase {
    func testCountsDownFromReportedAt() {
        let now = Date()
        let reported = now.addingTimeInterval(-3 * 3600)
        XCTAssertEqual(DoublesChallengeCard.autoConfirmLine(reportedAt: reported, mine: true, now: now),
                       "Confirms automatically in 21 hours.")
        XCTAssertEqual(DoublesChallengeCard.autoConfirmLine(reportedAt: reported, mine: false, now: now),
                       "Confirms automatically in 21 hours if you don't respond.")
    }

    func testPastDeadlineAndMissingTimestamp() {
        let now = Date()
        XCTAssertEqual(DoublesChallengeCard.autoConfirmLine(reportedAt: now.addingTimeInterval(-25 * 3600), mine: true, now: now),
                       "Confirms automatically any minute now.")
        XCTAssertEqual(DoublesChallengeCard.autoConfirmLine(reportedAt: nil, mine: false, now: now),
                       "Confirms automatically after 24 hours if you don't respond.")
    }
}

// MARK: - Doubles score rules (REQ-M1/M3, 2026-09-09) — mirrors doubles_report_score

final class DoublesScoreRuleTests: XCTestCase {
    private func problem(_ g: (Int, Int), tb: (Int, Int)? = nil, mtb: Bool = false, index: Int = 0) -> String? {
        DoublesReportScoreView.setProblem(index: index, games: g, tiebreak: tb, isMatchTiebreak: mtb)
    }

    func testOrdinarySets() {
        XCTAssertNil(problem((6, 4)))
        XCTAssertNil(problem((4, 6)))
        XCTAssertNil(problem((7, 5)))
        XCTAssertNil(problem((6, 0)))
        XCTAssertNotNil(problem((6, 5)))
        XCTAssertNotNil(problem((60, 4)))
        XCTAssertNotNil(problem((6, 6)))
        XCTAssertNotNil(problem((8, 6)))
    }

    func testTiebreakSets() {
        XCTAssertNotNil(problem((7, 6)), "7-6 needs points")
        XCTAssertNil(problem((7, 6), tb: (7, 5)))
        XCTAssertNil(problem((6, 7), tb: (5, 7)))
        XCTAssertNotNil(problem((7, 6), tb: (7, 6)), "not two clear")
        XCTAssertNotNil(problem((7, 6), tb: (5, 7)), "wrong side won the tiebreak")
        XCTAssertNil(problem((7, 6), tb: (12, 10)))
    }

    func testMatchTiebreak() {
        XCTAssertNil(problem((10, 8), mtb: true, index: 2))
        XCTAssertNil(problem((13, 11), mtb: true, index: 2))
        XCTAssertNotNil(problem((9, 7), mtb: true, index: 2))
        XCTAssertNotNil(problem((10, 9), mtb: true, index: 2))
    }
}
