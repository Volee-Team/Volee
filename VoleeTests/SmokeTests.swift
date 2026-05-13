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
            ball_type: nil, is_managing_parent: nil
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

// MARK: - Card tint (regression for the color-coding spec)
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

    func testPendingTintIsTerracotta() {
        XCTAssertEqual(challenge(status: "pending").cardTint.fill, Theme.terracotta.opacity(0.07))
    }

    func testAcceptedTintIsTeal() {
        XCTAssertEqual(challenge(status: "accepted").cardTint.fill, Theme.teal.opacity(0.07))
    }

    func testCompletedTintIsSage() {
        XCTAssertEqual(challenge(status: "completed").cardTint.fill, Theme.sage.opacity(0.07))
    }

    func testCounterOfferedTintIsGold() {
        XCTAssertEqual(challenge(status: "counter_offered").cardTint.fill, Theme.gold.opacity(0.07))
    }

    func testScorePendingTintIsOchre() {
        XCTAssertEqual(challenge(status: "score_pending").cardTint.fill, Theme.ochre.opacity(0.07))
    }

    func testScoreDisputedBeatsCompleted() {
        let c = challenge(status: "completed", scoreDisputedAt: Date())
        XCTAssertEqual(c.cardTint.fill, Theme.terracotta.opacity(0.07),
                       "Disputed status must visually beat completed")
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

    func testAllowsKidsOnlyOnFamilyTiers() {
        XCTAssertFalse(FamilyPlanTier.individual.allowsKids)
        XCTAssertTrue(FamilyPlanTier.family.allowsKids)
        XCTAssertTrue(FamilyPlanTier.familyPlusOne.allowsKids)
    }

    func testDisplayPricesMatchTaraSpec() {
        // Tara 2026-05-13 v2: Individual $6.99/mo. Family floor is
        // $10.99/mo for ≤2 playing members - tier.displayPrice surfaces
        // that floor; FamilySignupView re-calls familyPrice(memberCount:)
        // with the live count so the headerCard rolls up to $14.99 / $18.99
        // as kids are added. The exhaustive count→price mapping is pinned
        // in PlanPricingTests above. Student tier was removed entirely.
        XCTAssertEqual(FamilyPlanTier.individual.displayPrice,    "$6.99 / mo")
        XCTAssertEqual(FamilyPlanTier.family.displayPrice,        "$10.99 / mo")
        XCTAssertEqual(FamilyPlanTier.familyPlusOne.displayPrice, "$10.99 / mo")
    }

    func testStoreKitProductIDsMatchAppStoreConnectExpectations() {
        // These IDs are what App Store Connect expects to be configured.
        // Don't change without coordinating with the App Store Connect
        // configuration AND the local .storekit file.
        XCTAssertEqual(FamilyPlanTier.individual.storeKitProductID,    "com.volee.individual")
        XCTAssertEqual(FamilyPlanTier.family.storeKitProductID,        "com.volee.family")
        XCTAssertEqual(FamilyPlanTier.familyPlusOne.storeKitProductID, "com.volee.family.plus1")
    }

    func testRawValuesMatchDBPlanTierCheck() {
        // The CHECK on family_groups.plan_tier accepts exactly these strings.
        // If you rename one, update the migration too. Note: 'student' is
        // no longer in the Swift enum even though the DB CHECK may still
        // accept it - PlanPricingTests.testStudentTierIsGone pins that.
        XCTAssertEqual(FamilyPlanTier.individual.rawValue,    "individual")
        XCTAssertEqual(FamilyPlanTier.family.rawValue,        "family")
        XCTAssertEqual(FamilyPlanTier.familyPlusOne.rawValue, "family_plus_one")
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

    /// The implied end (start + duration) must stay inside the poster's
    /// window for any start the picker is allowed to surface. The picker
    /// constrains its upper bound to `windowEnd - duration` for this exact
    /// reason; this test pins that math.
    func testImpliedEndStaysInsideWindow() {
        let cal = Calendar.current
        let windowStart = cal.date(from: DateComponents(year: 2026, month: 5, day: 1, hour: 14))!
        let windowEnd   = cal.date(from: DateComponents(year: 2026, month: 5, day: 1, hour: 16))!
        // Fast4 (45m) inside a 2-hour window:
        let duration = MatchFormat.fast4.estimatedDuration!
        let latestStart = windowEnd.addingTimeInterval(-duration)
        let impliedEnd = latestStart.addingTimeInterval(duration)
        XCTAssertEqual(impliedEnd, windowEnd,
                       "Picking the very latest allowed start should imply an end exactly at the poster's window end.")
        // Best of 3 (90m) inside the same 2-hour window: latest start is
        // windowStart + 30m. Anything later would push end past windowEnd.
        let bo3 = MatchFormat.bestOf3.estimatedDuration!
        XCTAssertEqual(windowEnd.addingTimeInterval(-bo3),
                       windowStart.addingTimeInterval(30 * 60))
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

    /// Anything beyond the spec'd max collapses to the top tier rather
    /// than blowing up. Cap is enforced server-side; this is belt-and-
    /// suspenders for the price label.
    func testFamilyAboveFourPlayingMembersClampsToTopTier() {
        XCTAssertEqual(FamilyPlanTier.familyPrice(memberCount: 5), "$18.99 / mo")
        XCTAssertEqual(FamilyPlanTier.familyPrice(memberCount: 99), "$18.99 / mo")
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
