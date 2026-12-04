//
//  StoreScreenshotCapture.swift
//  VoleeUITests
//
//  Raw screens for the App Store page. Signed in as sam.ellis: the Asheville
//  Men's 3.5 ladder and every doubles team are test accounts only, so no
//  real player's name ends up on the store. No junior screens, ever.
//  The Flex shot is the post sheet (the feed holds a real player's request).
//
//  Captures whatever is on screen if a step misses; it's a harness, not a test.
//

import XCTest

final class StoreScreenshotCapture: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = true }

    private func shot(_ app: XCUIApplication, _ n: Int, _ name: String) {
        Thread.sleep(forTimeInterval: 1.2)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = String(format: "%02d-%@", n, name); a.lifetime = .keepAlways; add(a)
    }

    private func tab(_ app: XCUIApplication, _ id: String) {
        let b = app.buttons[id]
        if b.waitForExistence(timeout: 8) { b.tap() }
        Thread.sleep(forTimeInterval: 2)
    }

    private func dismissSheet(_ app: XCUIApplication) {
        for label in ["Back", "Cancel", "Close"] {
            let b = app.buttons[label].firstMatch
            if b.exists && b.isHittable { b.tap(); Thread.sleep(forTimeInterval: 1.5); return }
        }
        app.swipeDown(velocity: .fast); Thread.sleep(forTimeInterval: 1)
    }

    func testCaptureStoreScreens() throws {
        addUIInterruptionMonitor(withDescription: "permissions") { alert in
            for b in ["Allow", "Allow While Using App", "OK"] where alert.buttons[b].exists {
                alert.buttons[b].tap(); return true
            }
            return false
        }
        let app = XCUIApplication()
        app.launchEnvironment["VOLEE_UI_TEST_EMAIL"] = "sam.ellis@volee.test"
        app.launchEnvironment["VOLEE_UI_TEST_PWD"] = TestCredentials.password
        app.launch()
        XCTAssertTrue(app.buttons["tab_Home"].waitForExistence(timeout: 40), "Never signed in")
        Thread.sleep(forTimeInterval: 5)
        shot(app, 1, "home")

        // Score entry, from Home's "Enter Your Score"
        let enter = app.buttons["Enter"].firstMatch
        if enter.waitForExistence(timeout: 5) {
            enter.tap()
            shot(app, 8, "report")
            dismissSheet(app)
        }

        // Singles ladder
        tab(app, "tab_Ladder")
        let singles = app.buttons["ladder_mode_singles"]
        if singles.exists { singles.tap(); Thread.sleep(forTimeInterval: 2) }
        shot(app, 2, "ladder")

        // Challenge a player from the ladder
        let challenge = app.buttons["Challenge"].firstMatch
        if challenge.waitForExistence(timeout: 5) {
            challenge.tap()
            shot(app, 3, "challenge")
            dismissSheet(app)
        }

        // Doubles standings
        let toDoubles = app.buttons["ladder_mode_doubles"]
        if toDoubles.waitForExistence(timeout: 5) { toDoubles.tap(); Thread.sleep(forTimeInterval: 3) }
        shot(app, 4, "doubles")

        // Challenges tab
        tab(app, "tab_Challenges")
        shot(app, 5, "challenges")

        // Flex: lives under the Open sub-tab
        let openTab = app.buttons["challengeTab_Open"]
        if openTab.waitForExistence(timeout: 5) { openTab.tap(); Thread.sleep(forTimeInterval: 2) }
        let flex = app.buttons["challenges_flex_play"]
        for _ in 0..<5 where !(flex.exists && flex.isHittable) { app.swipeUp() }
        if flex.exists {
            flex.tap(); Thread.sleep(forTimeInterval: 2)
            shot(app, 6, "flex")
            let post = app.buttons["Post a match request"]
            if post.waitForExistence(timeout: 5) {
                post.tap()
                shot(app, 7, "flex-post")
            }
        }
    }
}
