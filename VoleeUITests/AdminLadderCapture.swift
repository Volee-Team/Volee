//
//  AdminLadderCapture.swift
//  VoleeUITests
//
//  Admin browsing the under-18 ladders from the Ladder tab (2026-09-10).
//

import XCTest

final class AdminLadderCapture: XCTestCase {

    override func setUpWithError() throws { continueAfterFailure = true }

    private func shot(_ app: XCUIApplication, _ n: Int, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = String(format: "%02d-%@", n, name)
        a.lifetime = .keepAlways
        add(a)
    }

    func testCaptureAdminLadder() throws {
        let app = XCUIApplication()
        app.launchEnvironment["VOLEE_UI_TEST_EMAIL"] = "admin@volee.test"
        app.launchEnvironment["VOLEE_UI_TEST_PWD"]   = TestCredentials.password
        app.launch()
        XCTAssertTrue(app.buttons["tab_Home"].waitForExistence(timeout: 30),
                      "Never signed in — check the auth rate limit before blaming the seed")
        Thread.sleep(forTimeInterval: 3.0)
        let ladder = app.buttons["tab_Ladder"]
        if ladder.waitForExistence(timeout: 10) { ladder.tap() }
        Thread.sleep(forTimeInterval: 4.0)
        shot(app, 1, "admin-ladder-adult")

        // Open Browse (the filter control) — match on label text.
        let browse = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Browse' OR label CONTAINS[c] 'Filter'")).firstMatch
        if browse.waitForExistence(timeout: 8), browse.isHittable { browse.tap() }
        Thread.sleep(forTimeInterval: 2.0)
        shot(app, 2, "admin-browse-sheet")

        let under18 = app.buttons["Under 18"]
        if under18.waitForExistence(timeout: 5), under18.isHittable { under18.tap() }
        Thread.sleep(forTimeInterval: 1.0)
        let apply = app.buttons["Apply Filters"]
        if apply.waitForExistence(timeout: 5), apply.isHittable { apply.tap() }
        Thread.sleep(forTimeInterval: 4.0)
        shot(app, 3, "admin-ladder-under18")
    }
}
