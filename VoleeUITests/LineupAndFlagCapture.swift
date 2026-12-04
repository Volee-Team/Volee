//
//  LineupAndFlagCapture.swift
//  VoleeUITests
//
//  Screenshots for the 2026-09-09 doubles work: the lineup line + Change on
//  a 4-player team's challenge card (REQ-C3) and the sandbagger section on
//  the Rate sheet (REQ-SB1). Two sign-ins, spaced for the auth rate limit.
//

import XCTest

final class LineupAndFlagCapture: XCTestCase {

    override func setUpWithError() throws { continueAfterFailure = true }

    private func shot(_ app: XCUIApplication, _ n: Int, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = String(format: "%02d-%@", n, name)
        a.lifetime = .keepAlways
        add(a)
    }

    private func launch(as email: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["VOLEE_UI_TEST_EMAIL"] = email
        app.launchEnvironment["VOLEE_UI_TEST_PWD"]   = TestCredentials.password
        app.launch()
        XCTAssertTrue(app.buttons["tab_Home"].waitForExistence(timeout: 30),
                      "Never signed in — check the auth rate limit before blaming the seed")
        return app
    }

    private func tab(_ app: XCUIApplication, _ id: String) {
        let b = app.buttons[id]
        if b.waitForExistence(timeout: 10), b.isHittable { b.tap() }
        Thread.sleep(forTimeInterval: 3.0)
    }

    func testCaptureLineupAndFlag() throws {
        // Jonah is on The goats (4 players) and sent a challenge with a lineup.
        var app = launch(as: "jonah.frye@volee.test")
        tab(app, "tab_Challenges")
        shot(app, 1, "lineup-challenges")
        let change = app.buttons["Change"].firstMatch
        if change.waitForExistence(timeout: 5), change.isHittable {
            change.tap()
            Thread.sleep(forTimeInterval: 2.0)
            shot(app, 2, "lineup-sheet")
        }
        let past = app.buttons["Past"]
        if past.waitForExistence(timeout: 5) { past.tap(); Thread.sleep(forTimeInterval: 2.5) }
        shot(app, 4, "lineup-past")
        app.terminate()

        // Marcus has a confirmed match to rate.
        if ProcessInfo.processInfo.environment["VOLEE_CAPTURE_SKIP_RATE"] != nil { return }
        Thread.sleep(forTimeInterval: 150)
        app = launch(as: "marcus.reed@volee.test")
        Thread.sleep(forTimeInterval: 3.0)
        let rate = app.buttons["Rate"].firstMatch
        if rate.waitForExistence(timeout: 15) {
            for _ in 0..<8 where !rate.isHittable { app.swipeUp(); Thread.sleep(forTimeInterval: 0.4) }
            if rate.isHittable { rate.tap() }
            Thread.sleep(forTimeInterval: 3.0)
            for _ in 0..<4 { app.swipeUp(); Thread.sleep(forTimeInterval: 0.4) }
            shot(app, 3, "rate-flag-section")
        }
    }
}
