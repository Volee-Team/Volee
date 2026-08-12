//
//  DoublesUITests.swift
//  VoleeUITests
//
//  Drives the doubles feature on a real simulator.
//
//  Uses the throwaway accounts seeded for doubles development:
//
//      marcus.reed@volee.test / VoleeTest2026!   ("Marcus Reed")
//      danny.cole@volee.test / VoleeTest2026!   ("Danny Cole")
//
//  Both are adults, Mens, NTRP 3.5, Honolulu — a legal pair — and are
//  registered as a confirmed team on the "TEST — Doubles Preview" season.
//
//  NOTE: unlike the older tests in VoleeUITests.swift, which reference
//  uitest@volee.test (an account that does not exist in the database and has
//  no seed migration anywhere in the repo — which is why they fail), these
//  accounts are real. If those tests are ever revived, pointing them at a real
//  account is the fix.
//
//  These tests are READ-ONLY: they navigate and assert. Nothing here sends an
//  invite or reports a score, because that would mutate shared state on a live
//  database and make the next run start from somewhere different.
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
            bravo ? "danny.cole@volee.test" : "marcus.reed@volee.test"
        launchEnvironment["VOLEE_UI_TEST_PWD"] =
            bravo ? "VoleeTest2026!" : "VoleeTest2026!"
        launch()
    }
}

final class DoublesUITests: XCTestCase {

    override func setUpWithError() throws { continueAfterFailure = false }

    // MARK: - Helpers

    /// Attach a screenshot so a failure is diagnosable from the result bundle
    /// rather than needing a re-run with someone watching.
    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Scroll until `element` is actually HITTABLE.
    ///
    /// Two XCUITest traps this avoids, both of which caused real failures here:
    ///
    ///   1. SwiftUI does NOT instantiate off-screen rows, so `exists` is false
    ///      until the row scrolls into view. `waitForExistence` therefore
    ///      cannot find it and never scrolls on your behalf — you have to
    ///      swipe while re-checking.
    ///   2. Once it does exist it may still not be `isHittable`, so
    ///      "assert exists, then tap" silently taps nothing.
    ///
    /// Hence: swipe while neither condition holds, checking both each time.
    ///   3. `swipeUp()` returns once the app reports idle, but SwiftUI's
    ///      scroll DECELERATION outlasts that — so `isHittable` gets sampled
    ///      mid-glide and reads false for a row that is about to be perfectly
    ///      tappable. That produced failures that moved between tests run to
    ///      run. Hence the explicit settle after each swipe.
    @discardableResult
    private func scrollTo(_ app: XCUIApplication,
                          _ element: XCUIElement,
                          maxSwipes: Int = 12) -> Bool {
        for _ in 0..<maxSwipes {
            if element.isHittable { return true }
            app.swipeUp()
            // Let the scroll settle AND let SwiftUI instantiate newly-visible
            // rows before re-checking.
            Thread.sleep(forTimeInterval: 0.45)
        }
        return element.isHittable
    }

    /// Home → Settings.
    private func openSettings(_ app: XCUIApplication) throws {
        XCTAssertTrue(app.waitForMainTabs(timeout: 20),
                      "Never reached the signed-in state — auto-signin likely failed")

        let gear = app.buttons["settings_button"].exists
            ? app.buttons["settings_button"]
            : app.images["gearshape"].firstMatch

        if gear.exists {
            gear.tap()
        } else {
            let candidates = app.buttons.allElementsBoundByIndex.filter { $0.isHittable }
            guard let last = candidates.last else {
                XCTFail("Couldn't find a settings entry point")
                return
            }
            last.tap()
        }
    }

    /// Home → Settings → Doubles. Every test below starts here, so
    /// it lives in one place rather than being copy-pasted six times.
    private func openDoublesEnrollment(_ app: XCUIApplication) throws {
        try openSettings(app)
        let entry = app.staticTexts["Doubles"].exists
            ? app.staticTexts["Doubles"]
            : app.staticTexts["Doubles enrollment"]
        // Scroll FIRST — the row doesn't exist in the hierarchy until it's
        // been rendered, so asserting existence before scrolling always fails.
        XCTAssertTrue(scrollTo(app, entry),
                      "The Doubles row never became reachable in Settings")
        entry.tap()
    }

    /// Tap a hub row by identifier.
    ///
    /// `isHittable` is TRUE for a row that is only partially visible — e.g. one
    /// clipped by the floating tab bar. `scrollTo` therefore returns
    /// immediately without scrolling, and the tap lands on the tab bar instead
    /// of the row. So scroll the hub to its end first, then tap.
    private func tapHubRow(_ app: XCUIApplication, _ identifier: String) {
        let row = app.buttons[identifier]
        // Drive to the bottom of the hub; extra swipes at the end are no-ops.
        for _ in 0..<3 {
            app.swipeUp()
            Thread.sleep(forTimeInterval: 0.4)
        }
        XCTAssertTrue(scrollTo(app, row), "Couldn't reach \(identifier)")
        row.tap()
    }


    /// Pop back to the doubles hub and WAIT until we're actually there.
    ///
    /// Tapping the next hub row without confirming the pop had landed meant
    /// the tap sometimes went to the previous screen, and the failure then
    /// surfaced as "the next screen never loaded" — pointing at the wrong
    /// place entirely.
    private func goBackToHub(_ app: XCUIApplication) {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.exists && back.isHittable { back.tap() } else { app.swipeRight() }

        // The hub is identifiable by the enrolled header; give it a beat.
        let hub = app.staticTexts["You're enrolled"]
        if !hub.waitForExistence(timeout: 8) {
            // Second attempt — a swipe-back can be swallowed mid-animation.
            app.swipeRight()
            _ = hub.waitForExistence(timeout: 5)
        }
    }

    // MARK: - Tests
    //
    // ⚠️ RUN THESE INDIVIDUALLY, not as a suite.
    //
    // Every test method launches the app and signs in against LIVE Supabase
    // auth. Back-to-back sign-ins get rate limited, and when that happens
    // `auth.userId` is nil — so the DEBUG doubles row, gated on
    // `if let uid = auth.userId`, never renders and the test fails with
    // "The Doubles row never became reachable in Settings", which points
    // at the wrong thing entirely.
    //
    // Both tests below pass in isolation. Running them together is what fails.
    // A proper fix is a seeded local session rather than a live sign-in per
    // test; that's a harness change, not an app one.
    //
    //   xcodebuild ... -only-testing:VoleeUITests/DoublesUITests/testCompetitiveDoublesJourney test
    //   xcodebuild ... -only-testing:VoleeUITests/DoublesUITests/testSocialDoublesJourney test

    /// Competitive path: Settings entry → enrolled state → ladder → matches.
    func testCompetitiveDoublesJourney() throws {
        let app = XCUIApplication()
        app.launchAsDoublesTester()

        // If this fails in a Release build that is CORRECT — the section is
        // behind #if DEBUG precisely so it cannot ship.
        try openSettings(app)
        let entry = app.staticTexts["Doubles"].exists
            ? app.staticTexts["Doubles"]
            : app.staticTexts["Doubles enrollment"]
        XCTAssertTrue(scrollTo(app, entry),
                      "Doubles row missing from Settings — it is no longer DEBUG-gated, so it should be there in every build")
        snap(app, "settings-doubles-section")
        entry.tap()

        XCTAssertTrue(app.staticTexts["You're enrolled"].waitForExistence(timeout: 20),
                      "Expected the enrolled state for a confirmed team")
        XCTAssertTrue(app.staticTexts["Danny Cole"].exists, "Partner missing from the roster")
        snap(app, "doubles-enrolled")

        // REQ-ST1..ST6
        tapHubRow(app, "doubles_hub_ladder")
        XCTAssertTrue(app.staticTexts["TEAM"].waitForExistence(timeout: 15),
                      "Standings table never rendered")
        XCTAssertTrue(app.staticTexts["YOU"].exists, "Own team should be marked")
        snap(app, "doubles-ladder")
        goBackToHub(app)

        // REQ-C4 / REQ-C5
        tapHubRow(app, "doubles_hub_matches")
        let loaded = app.staticTexts["No matches yet"].waitForExistence(timeout: 15)
            || app.staticTexts["They challenged you"].waitForExistence(timeout: 5)
            || app.staticTexts["You challenged them"].exists
        snap(app, "doubles-matches")
        XCTAssertTrue(loaded, "Matches screen never finished loading")
    }

    /// Social path: Flex Play and notifications.
    ///
    /// Both sit OUTSIDE the enrollment state machine — REQ-FP4 makes Flex
    /// available to every player, and someone who can't register still gets
    /// broadcasts and season reminders, so both must be reachable in any
    /// enrollment state.
    func testSocialDoublesJourney() throws {
        let app = XCUIApplication()
        app.launchAsDoublesTester()
        try openDoublesEnrollment(app)

        // REQ-FP1 is stated up front, so this header is the load signal.
        tapHubRow(app, "doubles_hub_flex")
        XCTAssertTrue(app.staticTexts["Just want a game?"].waitForExistence(timeout: 20),
                      "Flex screen never finished loading")
        // Assert on STRUCTURE, not on a particular poster's name — who posted
        // changes every time the demo data is re-staged, and a stale name
        // reads as an app failure when it's just different fixture data.
        XCTAssertTrue(app.staticTexts["OPEN NEAR YOU"].exists,
                      "Flex feed section never rendered")

        // REQ-FC1/FC2: the direct route must be reachable alongside the board.
        XCTAssertTrue(app.buttons["flex_challenge_player"].exists,
                      "Direct Flex challenge entry point missing (REQ-FC2)")
        snap(app, "doubles-flex")
        goBackToHub(app)

        // The outbox read path: pg_net is unavailable so triggers can't call
        // send-push, but because the queue is a table the client reads,
        // invites / broadcasts / drips surface in-app with no deployment.
        tapHubRow(app, "doubles_hub_notifications")
        let ok = app.staticTexts["Doubles match"].waitForExistence(timeout: 20)
            || app.staticTexts["Nothing yet"].exists
        snap(app, "doubles-notifications")
        XCTAssertTrue(ok, "Notifications screen never finished loading")
    }
}
