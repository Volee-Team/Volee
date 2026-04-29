//
//  SmokeTests.swift
//  VoleeTests
//
//  Smoke tests + regression coverage for bugs that hit production.
//  Every entry here corresponds to a real failure mode — when a tester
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
// The Postgres column is DATE, which PostgREST emits as `"yyyy-MM-dd"` —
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
          "username": null
        }
        """.data(using: .utf8)!

        let profile = try decoder.decode(Profile.self, from: json)
        XCTAssertEqual(profile.display_name, "Sarah Bella")
        XCTAssertEqual(profile.date_of_birth, "2007-02-14")
        XCTAssertEqual(profile.age_group, "18U")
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
          "date_of_birth": null, "age_group": null, "username": null
        }
        """.data(using: .utf8)!

        let profile = try decoder.decode(Profile.self, from: json)
        XCTAssertNil(profile.date_of_birth)
    }
}

// MARK: - Ladder ordering (regression for the rank-delta bug)
//
// The original report_match_result RPC used Olympic-style ranking
// (COUNT(rating > X) + 1 — ties share a rank), but the Swift UI uses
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
            date_of_birth: nil, age_group: nil, username: nil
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
        // Casual matches are open-ended — the accepter locks in a single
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

    /// Days more than a day out should render as "EEE, MMM d" — and the
    /// string must NEVER contain a 4-digit year. This is the regression
    /// guard for the "April 29 2026" cluttered-output bug.
    func testVoleeDateNeverIncludesYear() {
        let cal = Calendar.current
        // Pick a date a couple weeks out so it's neither Today/Tomorrow
        // nor Yesterday — we hit the EEE, MMM d branch.
        let future = cal.date(byAdding: .day, value: 14, to: Date())!
        let s = VoleeDate.day(future, calendar: cal, now: Date())
        // Comma between weekday and month, e.g. "Mon, Apr 29".
        XCTAssertTrue(s.contains(","),
                      "Expected weekday-comma format, got '\(s)'")
        // No 4-digit year sequence anywhere in the output.
        let yearRegex = try! NSRegularExpression(pattern: "\\b(19|20)\\d{2}\\b")
        let range = NSRange(s.startIndex..<s.endIndex, in: s)
        XCTAssertEqual(yearRegex.numberOfMatches(in: s, range: range), 0,
                       "Date string '\(s)' must not contain a year — VoleeDate rules.")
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
