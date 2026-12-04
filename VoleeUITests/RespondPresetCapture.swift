//
//  RespondPresetCapture.swift
//  VoleeUITests
//
//  Reproduces John's 2026-09-25 report: in the Respond sheet, the canned
//  responses ("quick notes") can't be selected. Opens Ravi's pending challenge
//  to Marcus, taps a preset, and records what happened.
//

import XCTest

final class RespondPresetCapture: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = true }

    private func shot(_ app: XCUIApplication, _ n: Int, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = String(format: "%02d-%@", n, name); a.lifetime = .keepAlways; add(a)
    }

    func testTapCannedResponse() throws {
        let app = XCUIApplication()
        app.launchEnvironment["VOLEE_UI_TEST_EMAIL"] = "marcus.reed@volee.test"
        app.launchEnvironment["VOLEE_UI_TEST_PWD"]   = TestCredentials.password
        app.launch()
        XCTAssertTrue(app.buttons["tab_Home"].waitForExistence(timeout: 30), "Never signed in")
        let challenges = app.buttons["tab_Challenges"]
        if challenges.waitForExistence(timeout: 10) { challenges.tap() }
        Thread.sleep(forTimeInterval: 3)
        let respond = app.buttons["Respond"].firstMatch
        XCTAssertTrue(respond.waitForExistence(timeout: 10), "No Respond button")
        respond.tap()
        Thread.sleep(forTimeInterval: 2)
        // The card opens Challenge Details; the sheet is behind "Respond to Challenge".
        let open = app.buttons["Respond to Challenge"].firstMatch
        for _ in 0..<8 where !(open.exists && open.isHittable) { app.swipeUp(); Thread.sleep(forTimeInterval: 0.4) }
        if open.exists { open.tap() }
        Thread.sleep(forTimeInterval: 2)
        shot(app, 1, "respond-sheet")

        let preset = app.buttons["Sounds great, game on!"].firstMatch
        let found = preset.waitForExistence(timeout: 5)
        print("PRESET_EXISTS=\(found) HITTABLE=\(found && preset.isHittable)")
        if found { preset.tap() }
        Thread.sleep(forTimeInterval: 1)
        shot(app, 2, "after-tap-preset")
        print("PRESET_SELECTED=\(preset.isSelected) VALUE=\(String(describing: preset.value))")

        // Try the other controls on the page too.
        let custom = app.textFields.firstMatch
        if custom.exists { custom.tap(); custom.typeText("See you there") }
        Thread.sleep(forTimeInterval: 1)
        shot(app, 3, "after-typing")
        // With the keyboard still up, tap a preset (what a person does after changing their mind).
        let p2 = app.buttons["Excited to play, looking forward to it!"].firstMatch
        if p2.exists { p2.tap() }
        Thread.sleep(forTimeInterval: 1)
        shot(app, 4, "tap-preset-with-keyboard")
        print("P2_SELECTED=\(p2.isSelected)")
        // A finger press that drifts a few points, like a real tap.
        let p1 = app.buttons["Let's do it! See you on the court."].firstMatch
        if p1.exists {
            let s = p1.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            s.press(forDuration: 0.08, thenDragTo: s.withOffset(CGVector(dx: 3, dy: 4)))
        }
        Thread.sleep(forTimeInterval: 1)
        shot(app, 5, "drift-tap")
        print("P1_SELECTED=\(p1.isSelected)")
        // Decline mode presets.
        app.buttons["Decline"].firstMatch.tap(); Thread.sleep(forTimeInterval: 1)
        let d = app.buttons["Thanks, but I can't make that time work."].firstMatch
        if d.exists { d.tap() }
        Thread.sleep(forTimeInterval: 1)
        shot(app, 6, "decline-preset")
        print("D_SELECTED=\(d.exists && d.isSelected)")
        print(app.debugDescription.split(separator: "\n").filter { $0.contains("Button") || $0.contains("TextField") }.prefix(40).joined(separator: "\n"))
    }
}
