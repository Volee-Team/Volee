//
//  CoreAppDemoCapture.swift
//  VoleeUITests
//
//  Screenshot harness for the MAIN app — the one a coworker on TestFlight
//  actually sees. Doubles is behind `#if DEBUG`, so none of it exists in a
//  release build; this walks the tabs that do.
//
//  Assumes supabase/seed/demo_core_app.sql has been run.
//
//    xcodebuild ... -only-testing:VoleeUITests/CoreAppDemoCapture/testCaptureCoreApp test
//
//  Asserts almost nothing on purpose — a failed assertion aborts the run and
//  loses the remaining shots, which is the opposite of what a harness is for.
//  Where a screen doesn't appear it captures whatever IS on screen and moves
//  on, because the image shows you what went wrong.
//

import XCTest

final class CoreAppDemoCapture: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func shot(_ app: XCUIApplication, _ n: Int, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = String(format: "%02d-%@", n, name)
        a.lifetime = .keepAlways
        add(a)
    }

    private func tab(_ app: XCUIApplication, _ id: String, _ pause: TimeInterval = 3.0) {
        let b = app.buttons[id]
        if b.waitForExistence(timeout: 10), b.isHittable { b.tap() }
        Thread.sleep(forTimeInterval: pause)
    }

    func testCaptureCoreApp() throws {
        let app = XCUIApplication()
        app.launchEnvironment["VOLEE_UI_TEST_EMAIL"] = "marcus.reed@volee.test"
        app.launchEnvironment["VOLEE_UI_TEST_PWD"]   = TestCredentials.password
        app.launch()

        XCTAssertTrue(app.buttons["tab_Home"].waitForExistence(timeout: 30),
                      "Never signed in — check the auth rate limit before blaming the seed")
        Thread.sleep(forTimeInterval: 3.0)
        shot(app, 1, "core-home")

        tab(app, "tab_Ladder")
        shot(app, 2, "core-ladder")

        tab(app, "tab_Challenges")
        shot(app, 3, "core-challenges")

        // Past tab: completed singles (score + ladder move) and doubles rows.
        let past = app.buttons["Past"]
        if past.waitForExistence(timeout: 5) { past.tap(); Thread.sleep(forTimeInterval: 3.0) }
        shot(app, 5, "core-challenges-past")

        tab(app, "tab_Friends")
        shot(app, 4, "core-friends")

        // The ladder is the one that proves the seed worked: a dozen players
        // in one city, ordered by rating.
        tab(app, "tab_Ladder")
        XCTAssertTrue(app.staticTexts["Marcus Reed"].waitForExistence(timeout: 10)
                      || app.staticTexts["Danny Cole"].exists,
                      "Ladder has no demo players on it")
    }
}
