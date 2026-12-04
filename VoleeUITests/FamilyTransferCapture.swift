//
//  FamilyTransferCapture.swift
//  VoleeUITests
//
//  Defect 03b screenshots. Needs the probe family in place:
//  tests/flows/family_transfer_setup.sql, family_transfer_probe.py, then
//  family_transfer_age_up.sql. Does NOT tap Accept.
//

import XCTest

final class FamilyTransferCapture: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = true }

    private func shot(_ app: XCUIApplication, _ n: Int, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = String(format: "%02d-%@", n, name); a.lifetime = .keepAlways; add(a)
    }

    func testCaptureTransfer() throws {
        let app = XCUIApplication()
        app.launchEnvironment["VOLEE_UI_TEST_EMAIL"] = "xferprobe@volee.test"
        app.launchEnvironment["VOLEE_UI_TEST_PWD"]   = TestCredentials.password
        app.launch()
        let accept = app.buttons["transfer_accept"]
        XCTAssertTrue(accept.waitForExistence(timeout: 40), "Accept screen never appeared")
        Thread.sleep(forTimeInterval: 1.5)
        shot(app, 1, "transfer-accept")
    }
}
