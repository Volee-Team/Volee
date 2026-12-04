//
//  AdminCapture.swift
//  VoleeUITests
//
//  Screenshot of Settings → Admin (2026-09-10). The signed-in account must
//  be in app_admins, or the row simply isn't there — which is the point.
//

import XCTest

final class AdminCapture: XCTestCase {

    override func setUpWithError() throws { continueAfterFailure = true }

    private func shot(_ app: XCUIApplication, _ n: Int, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = String(format: "%02d-%@", n, name)
        a.lifetime = .keepAlways
        add(a)
    }

    func testCaptureAdmin() throws {
        let app = XCUIApplication()
        app.launchEnvironment["VOLEE_UI_TEST_EMAIL"] = ProcessInfo.processInfo.environment["VOLEE_ADMIN_EMAIL"] ?? "admin@volee.test"
        app.launchEnvironment["VOLEE_UI_TEST_PWD"]   = TestCredentials.password
        app.launch()
        XCTAssertTrue(app.buttons["tab_Home"].waitForExistence(timeout: 30),
                      "Never signed in — check the auth rate limit before blaming the seed")
        Thread.sleep(forTimeInterval: 3.0)

        let gear = app.buttons["settings_button"]
        if gear.waitForExistence(timeout: 10), gear.isHittable { gear.tap() }
        Thread.sleep(forTimeInterval: 3.0)

        let admin = app.buttons["settings_admin"]
        XCTAssertTrue(admin.waitForExistence(timeout: 10), "Admin row missing — is this account in app_admins?")
        for _ in 0..<10 where !admin.isHittable { app.swipeUp(); Thread.sleep(forTimeInterval: 0.4) }
        shot(app, 1, "settings-admin-row")
        if admin.isHittable { admin.tap() }
        Thread.sleep(forTimeInterval: 4.0)
        shot(app, 2, "admin-console")
    }
}
