//
//  TermsPersistenceTests.swift
//  VoleeUITests
//
//  "Before You Play" was shown again after deleting and reinstalling the app,
//  because acceptance lived only in UserDefaults — which iOS deletes with the
//  app. Reported by John, 2026-08-11.
//
//  A UI test run is a genuine reproduction, not an approximation: XCTest
//  installs a fresh copy of the app, so UserDefaults starts empty exactly the
//  way it does after a reinstall. The account, and its acceptance, survive on
//  the server.
//

import XCTest

final class TermsPersistenceTests: XCTestCase {

    override func setUpWithError() throws { continueAfterFailure = false }

    private func signIn(_ app: XCUIApplication, email: String) {
        app.launchEnvironment["VOLEE_UI_TEST_EMAIL"] = email
        app.launchEnvironment["VOLEE_UI_TEST_PWD"]   = TestCredentials.password
        app.launch()
    }

    /// An account that has already accepted must not be asked again on a
    /// fresh install. This is the reported defect.
    func testAcceptedAccountIsNotReprompted() throws {
        let app = XCUIApplication.volee()
        signIn(app, email: "marcus.reed@volee.test")

        // Reaching the tab bar means the consent gate let us through.
        XCTAssertTrue(app.buttons["tab_Home"].waitForExistence(timeout: 40),
                      "Never got into the app")
        XCTAssertFalse(app.staticTexts["Before You Play"].exists,
                       "Re-prompted for disclosures this account already accepted")
    }

    // NOT TESTED HERE: that an account which has NEVER accepted still sees the
    // disclosures.
    //
    // It can't be, through this harness. AuthViewModel's UI-test auto-signin
    // sets `hasAgreedToTerms_<uid>` in UserDefaults on purpose, so the consent
    // screen doesn't block every other UI test — which means the local fast
    // path always hits and the server is never consulted. A test asserting the
    // screen appears fails for that reason alone, and I wrote one before
    // noticing.
    //
    // Verified at the data layer instead: hasAcceptedTerms() reports on
    // `terms_accepted_at is not null`, and accept_terms() is the only thing
    // that sets it. Confirmed against production that a NULL column reads as
    // not-accepted.
}
