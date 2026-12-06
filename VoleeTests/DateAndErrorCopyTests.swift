//
//  DateAndErrorCopyTests.swift
//  VoleeTests
//
//  Layer 3 of the testing plan: pure logic the player reads.
//
//  1. VoleeDate: "Today" / "Tomorrow" / "Yesterday" mean the same calendar
//     day as `now` in the calendar's time zone, and times print in that
//     zone. Written from the rule, with time-zone and DST boundaries, so the
//     answers don't depend on the machine running the tests.
//  2. Server errors become the server's own sentence: edge functions answer
//     { "error": "..." }, RPCs raise player-facing messages. Anything else
//     falls back, never to an empty string.
//

import XCTest
import Supabase
@testable import Volee

final class VoleeDateTests: XCTestCase {

    private var ny: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func utc(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    // now: Sat 2026-03-07 12:00 in New York (17:00Z). DST starts Sun 03-08.
    private var now: Date { utc("2026-03-07T17:00:00Z") }

    func testTodayIsTheSameDayAsNowInTheCalendarsZone() {
        // 23:30 New York on the 7th is already the 8th in UTC.
        XCTAssertEqual(VoleeDate.day(utc("2026-03-08T04:30:00Z"), calendar: ny, now: now), "Today")
    }

    func testTomorrowAcrossTheSpringForwardNight() {
        // Sun 03-08 23:30 New York (EDT, UTC-4) = 03-09 03:30Z.
        XCTAssertEqual(VoleeDate.day(utc("2026-03-09T03:30:00Z"), calendar: ny, now: now), "Tomorrow")
    }

    func testYesterdayAtMidnight() {
        // Fri 03-06 00:00 New York (EST, UTC-5) = 05:00Z.
        XCTAssertEqual(VoleeDate.day(utc("2026-03-06T05:00:00Z"), calendar: ny, now: now), "Yesterday")
    }

    func testTwoDaysOutIsADateNotAWord() {
        // Mon 03-09 12:00 New York.
        let s = VoleeDate.day(utc("2026-03-09T16:00:00Z"), calendar: ny, now: now)
        XCTAssertFalse(["Today", "Tomorrow", "Yesterday"].contains(s), s)
        XCTAssertTrue(s.contains("9"), s)
        XCTAssertFalse(s.contains("2026"), "never shows the year: \(s)")
    }

    func testNowIsUsedNotTheMachineClock() {
        // A year from now on the machine clock, "now" says it's today.
        let later = utc("2027-06-01T16:00:00Z")
        XCTAssertEqual(VoleeDate.day(later, calendar: ny, now: later), "Today")
    }

    func testTimePrintsInTheCalendarsZone() {
        // 22:00Z on 07-01 is 6:00 PM in New York, not 10:00 PM.
        let s = VoleeDate.dayAndTime(utc("2026-07-01T22:00:00Z"), calendar: ny, now: utc("2026-07-01T12:00:00Z"))
        XCTAssertTrue(s.hasPrefix("Today at "), s)
        XCTAssertFalse(s.contains("10:00") || s.contains("22:00"), "printed in the wrong zone: \(s)")
        XCTAssertTrue(s.contains("6:00") || s.contains("18:00"), s)
    }

    func testRangePrintsBothEndsInTheCalendarsZone() {
        let s = VoleeDate.dayAndRange(start: utc("2026-07-01T22:00:00Z"), end: utc("2026-07-01T23:30:00Z"),
                                      calendar: ny, now: utc("2026-07-01T12:00:00Z"))
        XCTAssertTrue(s.hasPrefix("Today, "), s)
        XCTAssertTrue(s.contains("7:30") || s.contains("19:30"), s)
        XCTAssertFalse(s.contains("11:30") || s.contains("23:30"), "printed in the wrong zone: \(s)")
    }

    func testOrdinals() {
        let cases: [(Int, String)] = [(1, "1st"), (2, "2nd"), (3, "3rd"), (4, "4th"), (11, "11th"),
                                      (12, "12th"), (13, "13th"), (21, "21st"), (22, "22nd"),
                                      (101, "101st"), (111, "111th"), (112, "112th")]
        for (n, want) in cases { XCTAssertEqual(ordinal(n), want, "\(n)") }
    }
}

@MainActor
final class ServerErrorMessageTests: XCTestCase {

    private func http(_ code: Int, _ body: String) -> Error {
        FunctionsError.httpError(code: code, data: Data(body.utf8))
    }

    func testEdgeFunctionErrorBodyIsShownAsIs() {
        XCTAssertEqual(AuthViewModel.functionErrorMessage(
            http(429, #"{"error":"Too many sign-in attempts. Wait a few minutes."}"#)),
            "Too many sign-in attempts. Wait a few minutes.")
    }

    func testEdgeFunctionWithoutAUsableErrorFallsBack() {
        XCTAssertNil(AuthViewModel.functionErrorMessage(http(500, "Internal Server Error")), "not JSON")
        XCTAssertNil(AuthViewModel.functionErrorMessage(http(400, #"{"error":""}"#)), "empty message")
        XCTAssertNil(AuthViewModel.functionErrorMessage(http(400, #"{"message":"x"}"#)), "no error key")
        XCTAssertNil(AuthViewModel.functionErrorMessage(http(400, #"{"error":42}"#)), "not a string")
        XCTAssertNil(AuthViewModel.functionErrorMessage(FunctionsError.relayError))
        XCTAssertNil(AuthViewModel.functionErrorMessage(URLError(.notConnectedToInternet)))
    }

    func testRPCRaiseIsShownAsIs() {
        let e = PostgrestError(code: "P0001", message: "Your partner already joined another team.")
        XCTAssertEqual(DoublesEnrollmentViewModel.message(from: e), "Your partner already joined another team.")
    }

    func testEmptyRPCMessageFallsBackToSomethingReadable() {
        let s = DoublesEnrollmentViewModel.message(from: PostgrestError(code: "P0001", message: ""))
        XCTAssertFalse(s.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    func testOtherErrorsUseTheirDescription() {
        struct Friendly: LocalizedError { var errorDescription: String? { "Check your connection." } }
        XCTAssertEqual(DoublesEnrollmentViewModel.message(from: Friendly()), "Check your connection.")
        XCTAssertFalse(DoublesEnrollmentViewModel.message(from: URLError(.timedOut)).isEmpty)
    }
}
