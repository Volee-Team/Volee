//
//  InviteCapture.swift
//  VoleeUITests
//
//  Screenshots for the invite flow (2026-09-11): the invite-code field on
//  sign-up, the Invite Friends screen from the Friends tab, and the system
//  contact picker it opens.
//

import XCTest

final class InviteCapture: XCTestCase {

    override func setUpWithError() throws { continueAfterFailure = true }

    private func shot(_ app: XCUIApplication, _ n: Int, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = String(format: "%02d-%@", n, name)
        a.lifetime = .keepAlways
        add(a)
    }

    func testCaptureInvite() throws {
        // 1. Sign-up form, no account.
        var app = XCUIApplication()
        app.launch()
        let signUp = app.buttons["Sign Up"].firstMatch
        if signUp.waitForExistence(timeout: 20), signUp.isHittable { signUp.tap() }
        Thread.sleep(forTimeInterval: 1.5)
        let code = app.textFields["auth_invite_code"]
        for _ in 0..<6 where !code.isHittable { app.swipeUp(); Thread.sleep(forTimeInterval: 0.4) }
        shot(app, 1, "signup-invite-code")
        app.terminate()

        // 2. Friends → Invite as a signed-in tester.
        app = XCUIApplication()
        app.launchEnvironment["VOLEE_UI_TEST_EMAIL"] = "marcus.reed@volee.test"
        app.launchEnvironment["VOLEE_UI_TEST_PWD"]   = TestCredentials.password
        app.launch()
        XCTAssertTrue(app.buttons["tab_Home"].waitForExistence(timeout: 30),
                      "Never signed in — check the auth rate limit before blaming the seed")
        let friends = app.buttons["tab_Friends"]
        if friends.waitForExistence(timeout: 10) { friends.tap() }
        Thread.sleep(forTimeInterval: 3.0)
        let invite = app.buttons["friends_invite"]
        if invite.waitForExistence(timeout: 10), invite.isHittable { invite.tap() }
        Thread.sleep(forTimeInterval: 3.0)
        shot(app, 2, "invite-friends")

        let pick = app.buttons["invite_pick_contacts"]
        if pick.waitForExistence(timeout: 5), pick.isHittable { pick.tap() }
        Thread.sleep(forTimeInterval: 3.0)
        shot(app, 3, "contact-picker")
    }
}
