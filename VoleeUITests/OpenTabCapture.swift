//
//  OpenTabCapture.swift
//  VoleeUITests
//
//  The Open tab after the 2026-10-22 declutter: one header row with (i),
//  Filter and bell. Shoots the resting state, the (i) open, and the menu.
//

import XCTest

final class OpenTabCapture: XCTestCase {
    private func shot(_ app: XCUIApplication, _ n: Int, _ name: String) {
        Thread.sleep(forTimeInterval: 1.2)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = String(format: "%02d-%@", n, name); a.lifetime = .keepAlways; add(a)
    }

    func testOpenTab() throws {
        let app = XCUIApplication()
        app.launchEnvironment["VOLEE_UI_TEST_EMAIL"] = "sam.ellis@volee.test"
        app.launchEnvironment["VOLEE_UI_TEST_PWD"] = TestCredentials.password
        app.launch()
        XCTAssertTrue(app.buttons["tab_Home"].waitForExistence(timeout: 40))
        app.buttons["tab_Challenges"].tap()
        let open = app.buttons["challengeTab_Open"]
        if open.waitForExistence(timeout: 8) { open.tap() }
        Thread.sleep(forTimeInterval: 2)
        shot(app, 1, "open")
        print("FILTER=\(app.buttons["open_filter"].exists) INFO=\(app.buttons["open_info"].exists)")
        app.buttons["open_info"].tap()
        shot(app, 2, "info")
        app.buttons["open_filter"].tap()
        shot(app, 3, "filter-menu")
    }
}
