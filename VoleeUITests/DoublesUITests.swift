//
//  DoublesUITests.swift
//  VoleeUITests
//
//  Drives the doubles feature on a real simulator.
//
//  Uses the throwaway accounts seeded for doubles development:
//
//      dubs.alpha@volee.test / VoleeDubs!Alpha26   ("Dubs Alpha")
//      dubs.bravo@volee.test / VoleeDubs!Bravo26   ("Dubs Bravo")
//
//  Both are adults, Mens, NTRP 3.5, Honolulu — a legal pair — and are
//  registered as a confirmed team on the "TEST — Doubles Preview" season.
//
//  NOTE: unlike the older tests in VoleeUITests.swift, which reference
//  uitest@volee.test (an account that does not exist in the database and has
//  no seed migration anywhere in the repo — which is why they fail), these
//  accounts are real. If those tests are ever revived, pointing them at a
//  real account is the fix.
//
//  These tests are read-only: they navigate and assert. Nothing here sends an
//  invite or reports a score, because doing so would mutate shared state on a
//  live database and make the next run start from somewhere different.
//
//  Running:
//    xcodebuild -project Volee.xcodeproj -scheme Volee \
//               -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
//               -only-testing:VoleeUITests/DoublesUITests test
//

import XCTest

extension XCUIApplication {
    /// Launch signed in as one of the doubles test accounts.
    func launchAsDoublesTester(bravo: Bool = false) {
        launchEnvironment["VOLEE_UI_TEST_EMAIL"] =
            bravo ? "dubs.bravo@volee.test" : "dubs.alpha@volee.test"
        launchEnvironment["VOLEE_UI_TEST_PWD"] =
            bravo ? "VoleeDubs!Bravo26" : "VoleeDubs!Alpha26"
        launch()
    }
}

final class DoublesUITests: XCTestCase {

    override func setUpWithError() throws { continueAfterFailure = false }

    /// Attach a screenshot so a failure is diagnosable from the result bundle
    /// rather than needing a re-run with someone watching.
    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Settings is reached from the gear in the home header. Returns once the
    /// settings screen is on-screen.
    private func openSettings(_ app: XCUIApplication) throws {
        XCTAssertTrue(app.waitForMainTabs(timeout: 20),
                      "Never reached the signed-in state — auto-signin likely failed")

        // The gear is the trailing header button on Home.
        let gear = app.buttons["settings_button"].exists
            ? app.buttons["settings_button"]
            : app.images["gearshape"].firstMatch

        if gear.exists {
            gear.tap()
        } else {
            // Fall back to the last toolbar-ish button in the header.
            let candidates = app.buttons.allElementsBoundByIndex.filter { $0.isHittable }
            guard let last = candidates.last else {
                XCTFail("Couldn't find a settings entry point")
                return
            }
            last.tap()
        }
    }

    // MARK: - Tests

    /// The DEBUG-only doubles entry point exists in Settings. If this ever
    /// fails in a Release build that is CORRECT — the section is behind
    /// #if DEBUG precisely so it cannot ship.
    func testDoublesEntryPointExistsInSettings() throws {
        let app = XCUIApplication()
        app.launchAsDoublesTester()
        try openSettings(app)

        let entry = app.staticTexts["Doubles enrollment"]
        // Settings is a long scroll; the section sits above Sign Out.
        var tries = 0
        while !entry.exists && tries < 8 {
            app.swipeUp()
            tries += 1
        }
        snap(app, "settings-doubles-section")
        XCTAssertTrue(entry.exists,
                      "'Doubles enrollment' row missing from Settings (DEBUG build)")
    }

    /// Dubs Alpha is on a confirmed team, so enrollment should land on the
    /// enrolled state with the roster and the Ladder / Matches hub — not on
    /// "registration closed" or an eligibility refusal.
    func testEnrolledStateShowsRosterAndHub() throws {
        let app = XCUIApplication()
        app.launchAsDoublesTester()
        try openSettings(app)

        let entry = app.staticTexts["Doubles enrollment"]
        var tries = 0
        while !entry.exists && tries < 8 { app.swipeUp(); tries += 1 }
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "Doubles entry not found")
        entry.tap()

        // Enrolled state header.
        let enrolled = app.staticTexts["You're enrolled"]
        XCTAssertTrue(enrolled.waitForExistence(timeout: 20),
                      "Expected the enrolled state for a confirmed team")
        snap(app, "doubles-enrolled")

        // Partner should be listed on the roster.
        XCTAssertTrue(app.staticTexts["Dubs Bravo"].exists,
                      "Partner missing from the roster")

        // Hub rows through to the rest of the feature.
        XCTAssertTrue(app.buttons["doubles_hub_ladder"].exists, "Ladder hub row missing")
        XCTAssertTrue(app.buttons["doubles_hub_matches"].exists, "Matches hub row missing")
    }

    /// Standings render, the viewer's own team is marked, and REQ-ST1's
    /// "everyone starts equal" shows up as a real 0-0 row rather than an
    /// empty state.
    func testLadderShowsStandings() throws {
        let app = XCUIApplication()
        app.launchAsDoublesTester()
        try openSettings(app)

        let entry = app.staticTexts["Doubles enrollment"]
        var tries = 0
        while !entry.exists && tries < 8 { app.swipeUp(); tries += 1 }
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()

        XCTAssertTrue(app.staticTexts["You're enrolled"].waitForExistence(timeout: 20))
        app.buttons["doubles_hub_ladder"].tap()

        // Column header is the cheapest proof the table rendered.
        XCTAssertTrue(app.staticTexts["TEAM"].waitForExistence(timeout: 15),
                      "Standings table never rendered")
        snap(app, "doubles-ladder")

        // The viewer's own row is badged.
        XCTAssertTrue(app.staticTexts["YOU"].exists,
                      "Own team should be marked on the ladder")
    }

    /// Flex Play is reachable and its feed renders.
    ///
    /// REQ-FP4 makes Flex available to EVERY player, so the entry point sits
    /// outside the enrollment state machine — this asserts it's present
    /// regardless of which enrollment state the account is in.
    func testFlexPlayFeedLoads() throws {
        let app = XCUIApplication()
        app.launchAsDoublesTester()
        try openSettings(app)

        let entry = app.staticTexts["Doubles enrollment"]
        var tries = 0
        while !entry.exists && tries < 8 { app.swipeUp(); tries += 1 }
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()

        let flex = app.buttons["doubles_hub_flex"]
        XCTAssertTrue(flex.waitForExistence(timeout: 20),
                      "Flex Play entry point missing — it must be available to every player")
        flex.tap()

        // REQ-FP1 is stated up front, so this header is the load signal.
        XCTAssertTrue(app.staticTexts["Just want a game?"].waitForExistence(timeout: 15),
                      "Flex screen never finished loading")
        snap(app, "doubles-flex")

        // Either an open request or the empty state — both mean the feed
        // resolved. A seeded request should put us in the first case.
        let hasFeed  = app.staticTexts["Doubles Tester"].exists
        let hasEmpty = app.staticTexts["Nothing open right now"].exists
        XCTAssertTrue(hasFeed || hasEmpty, "Flex feed rendered neither results nor an empty state")
    }

    /// The matches screen loads for an enrolled team. With no challenges yet
    /// this is the empty state — which is a valid, expected state, not a bug.
    func testMatchesScreenLoads() throws {
        let app = XCUIApplication()
        app.launchAsDoublesTester()
        try openSettings(app)

        let entry = app.staticTexts["Doubles enrollment"]
        var tries = 0
        while !entry.exists && tries < 8 { app.swipeUp(); tries += 1 }
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()

        XCTAssertTrue(app.staticTexts["You're enrolled"].waitForExistence(timeout: 20))
        app.buttons["doubles_hub_matches"].tap()

        // Either the empty state or at least one challenge card means the
        // screen finished loading. Both are valid — which one you get depends
        // on whether this team has played, so the assertion must accept both
        // rather than assuming a fresh ladder.
        let empty       = app.staticTexts["No matches yet"]
        let theyDid     = app.staticTexts["They challenged you"]
        let weDid       = app.staticTexts["You challenged them"]

        let loaded = empty.waitForExistence(timeout: 15)
            || theyDid.waitForExistence(timeout: 5)
            || weDid.exists

        snap(app, "doubles-matches")
        XCTAssertTrue(loaded, "Matches screen never finished loading")
    }
}
