//
//  DefectRoundCapture.swift
//  VoleeUITests
//
//  2026-09-15 defect round: contacts-invite in an empty player search (D10)
//  and the Flex post sheet without the approval toggle (D7).
//

import XCTest

final class DefectRoundCapture: XCTestCase {

    override func setUpWithError() throws { continueAfterFailure = true }

    private func shot(_ app: XCUIApplication, _ n: Int, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = String(format: "%02d-%@", n, name)
        a.lifetime = .keepAlways
        add(a)
    }

    func testCaptureDefectRound() throws {
        let app = XCUIApplication()
        app.launchEnvironment["VOLEE_UI_TEST_EMAIL"] = "marcus.reed@volee.test"
        app.launchEnvironment["VOLEE_UI_TEST_PWD"]   = TestCredentials.password
        app.launch()
        XCTAssertTrue(app.buttons["tab_Home"].waitForExistence(timeout: 30),
                      "Never signed in — check the auth rate limit before blaming the seed")

        let friends = app.buttons["tab_Friends"]
        if friends.waitForExistence(timeout: 10) { friends.tap() }
        Thread.sleep(forTimeInterval: 3.0)
        let search = app.textFields["Search players..."]
        if search.waitForExistence(timeout: 8), search.isHittable {
            search.tap(); search.typeText("zzqx")
        }
        Thread.sleep(forTimeInterval: 3.0)
        shot(app, 1, "friends-search-empty")

        let challenges = app.buttons["tab_Challenges"]
        if challenges.waitForExistence(timeout: 10) { challenges.tap() }
        Thread.sleep(forTimeInterval: 2.5)
        let flex = app.buttons["challenges_flex_play"]
        if flex.waitForExistence(timeout: 8) {
            for _ in 0..<6 where !flex.isHittable { app.swipeUp(); Thread.sleep(forTimeInterval: 0.4) }
            if flex.isHittable { flex.tap() }
        }
        Thread.sleep(forTimeInterval: 3.0)
        let post = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Post'")).firstMatch
        if post.waitForExistence(timeout: 8), post.isHittable { post.tap() }
        Thread.sleep(forTimeInterval: 2.5)
        for _ in 0..<3 { app.swipeUp(); Thread.sleep(forTimeInterval: 0.4) }
        shot(app, 2, "flex-post-no-approval")
    }
}
