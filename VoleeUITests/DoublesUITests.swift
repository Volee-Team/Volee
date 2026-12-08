//
//  DoublesUITests.swift
//  VoleeUITests
//
//  Drives the doubles feature on a real simulator.
//
//  Uses the throwaway accounts seeded for doubles development:
//
//      marcus.reed@volee.test / <shared test password: tests/.test_password>   ("Marcus Reed")
//      danny.cole@volee.test / <shared test password: tests/.test_password>   ("Danny Cole")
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
            bravo ? TestCredentials.password : TestCredentials.password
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

    /// Home → the doubles team card → team screen. Every test below starts
    /// here, so it lives in one place rather than being copy-pasted.
    ///
    /// Until 2026-08-26 this went Settings → "Doubles (beta)". That row was a
    /// holding place while REQ-X2 waited on where doubles should live; it now
    /// lives in the tabs, and the card on Home is the way in.
    private func openDoublesTeam(_ app: XCUIApplication) throws {
        XCTAssertTrue(app.buttons["tab_Home"].waitForExistence(timeout: 25),
                      "Never signed in — check the auth rate limit before blaming the app")
        let card = app.buttons["home_doubles_card"]
        // The card loads AFTER the singles data on purpose, so give it room.
        XCTAssertTrue(card.waitForExistence(timeout: 25),
                      "Doubles card never appeared on Home — is the tester an adult with a rating and an open season?")
        _ = scrollTo(app, card)
        card.tap()
    }

    private func tab(_ app: XCUIApplication, _ id: String) {
        let b = app.buttons[id]
        XCTAssertTrue(b.waitForExistence(timeout: 10), "Tab \(id) missing")
        b.tap()
        Thread.sleep(forTimeInterval: 1.5)
    }

    // MARK: - Tests
    //
    // ⚠️ RUN THESE INDIVIDUALLY, not as a suite.
    //
    // Every test method launches the app and signs in against LIVE Supabase
    // auth. Back-to-back sign-ins get rate limited, and when that happens
    // `auth.userId` is nil — nothing doubles-shaped renders and the failure
    // points at the wrong thing entirely.
    //
    //   xcodebuild ... -only-testing:VoleeUITests/DoublesUITests/testCompetitiveDoublesJourney test
    //   xcodebuild ... -only-testing:VoleeUITests/DoublesUITests/testSocialDoublesJourney test

    /// Competitive path: Home card → team screen → Ladder tab (doubles) →
    /// Challenges tab.
    func testCompetitiveDoublesJourney() throws {
        let app = XCUIApplication.volee()
        app.launchAsDoublesTester()

        try openDoublesTeam(app)
        XCTAssertTrue(app.staticTexts["You're enrolled"].waitForExistence(timeout: 20),
                      "Expected the enrolled state for a confirmed team")
        XCTAssertTrue(app.staticTexts["Danny Cole"].exists, "Partner missing from the roster")
        snap(app, "doubles-team")

        // REQ-ST1..ST6 — the standings, now behind the Singles/Doubles
        // switch on the Ladder tab.
        tab(app, "tab_Ladder")
        let toDoubles = app.buttons["ladder_mode_doubles"]
        XCTAssertTrue(toDoubles.waitForExistence(timeout: 15),
                      "Singles/Doubles switch missing — the tester should be an adult")
        toDoubles.tap()
        XCTAssertTrue(app.staticTexts["TEAM"].waitForExistence(timeout: 20),
                      "Standings table never rendered")
        XCTAssertTrue(app.staticTexts["YOU"].exists, "Own team should be marked")
        snap(app, "doubles-ladder")

        // REQ-C4 / REQ-C5 — doubles rows sit in the Challenges tab, badged.
        tab(app, "tab_Challenges")
        // "Loaded" is the tab's own segmented control, not a guess at its
        // content: a tester with only singles rows on screen matches none of
        // the doubles copy, and the old content check failed on exactly that.
        XCTAssertTrue(app.buttons["challengeTab_Upcoming"].waitForExistence(timeout: 20),
                      "Challenges tab never finished loading")
        XCTAssertTrue(app.buttons["challengeTab_Open"].exists, "Open segment missing")
        snap(app, "doubles-challenges")
    }

    /// Social path: Flex Play, reached from the Open challenges tab where
    /// "find someone to play" already lives.
    ///
    /// Notifications no longer have a screen of their own — they go through
    /// the same tab badges and banner as singles — so there's nothing to
    /// navigate to for them here.
    func testSocialDoublesJourney() throws {
        let app = XCUIApplication.volee()
        app.launchAsDoublesTester()
        XCTAssertTrue(app.buttons["tab_Home"].waitForExistence(timeout: 25),
                      "Never signed in — check the auth rate limit before blaming the app")

        tab(app, "tab_Challenges")
        let open = app.buttons["challengeTab_Open"]
        XCTAssertTrue(open.waitForExistence(timeout: 10), "Open segment missing")
        open.tap()

        let flex = app.buttons["challenges_flex_play"]
        XCTAssertTrue(flex.waitForExistence(timeout: 15),
                      "Flex Play entry missing from the Open tab (REQ-FP4)")
        flex.tap()

        // REQ-FP1 is stated up front, so this header is the load signal.
        // ("Just want a match?" since Kat D2 — it said "game".)
        XCTAssertTrue(app.staticTexts["Just want a match?"].waitForExistence(timeout: 20),
                      "Flex screen never finished loading")
        // Assert on STRUCTURE, not on a particular poster's name — who posted
        // changes every time the demo data is re-staged.
        XCTAssertTrue(app.staticTexts["OPEN NEAR YOU"].exists,
                      "Flex feed section never rendered")
        // REQ-FC1/FC2: the direct route must be reachable alongside the board.
        XCTAssertTrue(app.buttons["flex_challenge_player"].exists,
                      "Direct Flex challenge entry point missing (REQ-FC2)")
        snap(app, "doubles-flex")
    }
}
