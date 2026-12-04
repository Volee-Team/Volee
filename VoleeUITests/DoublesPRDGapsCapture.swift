//
//  DoublesPRDGapsCapture.swift
//  VoleeUITests
//
//  Screens from 2026_09_29_doubles_prd_gaps: the track choice on Home and
//  Flex alert settings (elena.ruiz, no team, no prefs), self-rating for a
//  "not sure yet" player (chris.nolan, set to pending beforehand), and a
//  Flex challenge from the doubles ladder (owen.pike, on a team).
//  Run one at a time; sign-ins are rate limited.
//

import XCTest

final class DoublesPRDGapsCapture: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = true }

    private func shot(_ app: XCUIApplication, _ n: Int, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = String(format: "%02d-%@", n, name); a.lifetime = .keepAlways; add(a)
    }

    private func launch(_ email: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["VOLEE_UI_TEST_EMAIL"] = email
        app.launchEnvironment["VOLEE_UI_TEST_PWD"] = TestCredentials.password
        app.launch()
        XCTAssertTrue(app.buttons["tab_Home"].waitForExistence(timeout: 40), "Never signed in")
        return app
    }

    private func scrollTo(_ app: XCUIApplication, _ el: XCUIElement, max: Int = 8) {
        for _ in 0..<max where !(el.exists && el.isHittable) { app.swipeUp(); Thread.sleep(forTimeInterval: 0.4) }
    }

    func testTrackAndFlexPrefs() throws {
        let app = launch("elena.ruiz@volee.test")
        let card = app.otherElements["doubles_track_card"].firstMatch
        let flex = app.buttons["doubles_track_flex"].firstMatch
        _ = flex.waitForExistence(timeout: 15)
        scrollTo(app, flex)
        print("TRACK_CARD=\(flex.exists) CARD=\(card.exists)")
        shot(app, 1, "track-card")
        flex.tap()
        let save = app.buttons["flex_prefs_save"].firstMatch
        print("PREFS_OPEN=\(save.waitForExistence(timeout: 10))")
        Thread.sleep(forTimeInterval: 1.5)
        shot(app, 2, "flex-prefs")
        app.buttons["Evening"].firstMatch.tap()
        scrollTo(app, save)
        shot(app, 3, "flex-prefs-evening")
        save.tap()
        let bell = app.buttons["flex_prefs_button"].firstMatch
        print("FLEX_VIEW=\(bell.waitForExistence(timeout: 10))")
        Thread.sleep(forTimeInterval: 1.5)
        shot(app, 4, "flex-view")
    }

    func testSelfRate() throws {
        let app = launch("chris.nolan@volee.test")
        let comp = app.buttons["doubles_track_competitive"].firstMatch
        _ = comp.waitForExistence(timeout: 15)
        scrollTo(app, comp)
        comp.tap()
        let save = app.buttons["doubles_self_rate_save"].firstMatch
        print("SELF_RATE=\(save.waitForExistence(timeout: 15))")
        Thread.sleep(forTimeInterval: 1)
        shot(app, 1, "self-rate")
        let level = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '4.5'")).firstMatch
        scrollTo(app, level)
        level.tap()
        scrollTo(app, save)
        save.tap()
        Thread.sleep(forTimeInterval: 3)
        print("SELF_RATE_GONE=\(!save.exists)")
        shot(app, 2, "after-rating")
        let past = app.buttons["doubles_past_seasons"].firstMatch
        scrollTo(app, past)
        if past.exists { past.tap() }
        Thread.sleep(forTimeInterval: 2)
        shot(app, 3, "past-seasons")
    }

    func testLadderFlex() throws {
        let app = launch("owen.pike@volee.test")
        app.buttons["tab_Ladder"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 2)
        let doubles = app.buttons["Doubles"].firstMatch
        if doubles.waitForExistence(timeout: 5) { doubles.tap() }
        Thread.sleep(forTimeInterval: 3)
        let flex = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'ladder_flex_'")).firstMatch
        scrollTo(app, flex)
        print("LADDER_FLEX=\(flex.exists)")
        shot(app, 1, "ladder")
        flex.tap()
        Thread.sleep(forTimeInterval: 1)
        shot(app, 2, "pick-player")
        let sheetButtons = app.sheets.buttons.allElementsBoundByIndex.filter { $0.label != "Cancel" }
        if let first = sheetButtons.first { first.tap() }
        else { app.buttons.matching(NSPredicate(format: "label != 'Cancel'")).element(boundBy: 0).tap() }
        Thread.sleep(forTimeInterval: 2.5)
        print("CHALLENGE_SHEET=\(app.staticTexts["Challenge a Player"].exists)")
        shot(app, 3, "flex-challenge")
    }
}
