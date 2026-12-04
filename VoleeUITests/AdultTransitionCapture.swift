//
//  AdultTransitionCapture.swift
//  VoleeUITests
//
//  A junior whose season ended after they turned 18 lands on the adult
//  onboarding first. Needs owen.pike set up as a due junior beforehand.
//

import XCTest

final class AdultTransitionCapture: XCTestCase {
    private func shot(_ app: XCUIApplication, _ n: Int, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = String(format: "%02d-%@", n, name); a.lifetime = .keepAlways; add(a)
    }

    func testMoveUp() throws {
        let app = XCUIApplication()
        app.launchEnvironment["VOLEE_UI_TEST_EMAIL"] = "owen.pike@volee.test"
        app.launchEnvironment["VOLEE_UI_TEST_PWD"]   = TestCredentials.password
        app.launch()
        let title = app.staticTexts["Welcome to the adult ladders"]
        XCTAssertTrue(title.waitForExistence(timeout: 40), "No adult transition screen")
        shot(app, 1, "transition")
        let finish = app.buttons["adult_transition_finish"]
        print("FINISH_ENABLED_BEFORE=\(finish.isEnabled)")
        let level = app.buttons.matching(NSPredicate(format: "label CONTAINS '3.5'")).firstMatch
        if level.exists { level.tap() }
        for _ in 0..<4 where !finish.isHittable { app.swipeUp() }
        shot(app, 2, "picked")
        finish.tap()
        XCTAssertTrue(app.buttons["tab_Home"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 3)
        print("TRANSITION_GONE=\(!title.exists)")
        shot(app, 3, "after")
    }
}
