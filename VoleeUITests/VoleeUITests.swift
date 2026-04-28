//
//  VoleeUITests.swift
//  VoleeUITests
//
//  XCUITest target — drives the actual app UI on a real simulator.
//  These tests are SLOW (each one boots the app, navigates, asserts) — use
//  unit tests in VoleeTests/ for anything that doesn't need to exercise
//  the UI layer.
//
//  Running:
//    xcodebuild -project Volee.xcodeproj \
//               -scheme Volee \
//               -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
//               -only-testing:VoleeUITests \
//               test
//
//  These tests exercise the LOGGED-OUT flow only — they don't sign in,
//  don't talk to Supabase, and don't touch live data. Tests that need a
//  signed-in state require either:
//    1. A test account with launch-arg auto-signin (TODO), or
//    2. A separate seeded test environment (out of scope for this round).
//

import XCTest

final class VoleeUITests: XCTestCase {

    override func setUpWithError() throws {
        // Stop the test on the first failure so we don't keep firing
        // assertions against a broken UI state.
        continueAfterFailure = false
    }

    /// Bedrock — if this fails, the test target itself is broken.
    func testAppLaunchesWithoutCrashing() throws {
        let app = XCUIApplication()
        app.launch()
        // Existence of the app's main window is the cheapest "did it
        // crash" signal.
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10),
                      "App did not reach foreground state within 10s")
    }

    /// After cold launch, the user lands on either the auth screen (signed
    /// out) or the main tab bar (signed in). Anything else means the boot
    /// flow is stuck.
    func testReachesUsableScreenAfterLaunch() throws {
        let app = XCUIApplication()
        app.launch()

        // Look for either the signed-OUT signal (a Sign In or Continue
        // button on AuthView) or the signed-IN signal (the bottom tab bar
        // labels). Either is fine; both being absent means we're stuck.
        let authButton = app.buttons["Sign In"].firstMatch
        let tabHome = app.buttons["Home"].firstMatch
        let tabLadder = app.buttons["Ladder"].firstMatch

        let predicate = NSPredicate(format: "exists == true")
        let signedOut = expectation(for: predicate, evaluatedWith: authButton, handler: nil)
        let signedIn = expectation(for: predicate, evaluatedWith: tabHome, handler: nil)
        let signedInAlt = expectation(for: predicate, evaluatedWith: tabLadder, handler: nil)

        let outcome = XCTWaiter().wait(for: [signedOut, signedIn, signedInAlt],
                                       timeout: 8,
                                       enforceOrder: false)
        // .completed means at least one expectation fired (we don't care
        // which). Anything else is a stuck or crashed boot.
        XCTAssert(outcome == .completed || outcome == .timedOut && (authButton.exists || tabHome.exists || tabLadder.exists),
                  "Did not reach a recognizable screen after launch")
    }
}
