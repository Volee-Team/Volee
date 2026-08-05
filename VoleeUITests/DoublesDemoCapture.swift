//
//  DoublesDemoCapture.swift
//  VoleeUITests
//
//  NOT a test suite — a screenshot harness. It drives the demo walkthrough
//  (docs/doubles-demo-walkthrough.md) and attaches every shot to the result
//  bundle, so the images can be exported with `xcresulttool export
//  attachments`.
//
//  It asserts almost nothing on purpose. A failed assertion aborts the run and
//  loses the remaining shots, which is the opposite of what this is for. Where
//  a screen doesn't appear, it captures whatever IS on screen and moves on —
//  the image shows you what went wrong.
//
//  ⚠️ RUN THE TWO CAPTURES INDIVIDUALLY. Each signs in against live Supabase
//  auth, and back-to-back sign-ins get rate limited (auth.userId goes nil and
//  the DEBUG doubles row never renders).
//
//    xcodebuild ... -only-testing:VoleeUITests/DoublesDemoCapture/testCaptureSignupFlow test
//    xcodebuild ... -only-testing:VoleeUITests/DoublesDemoCapture/testCaptureLadderAndPlay test
//
//  ⚠️ The second capture CONSUMES demo state — it accepts the pending
//  challenge to reach the score-entry screen. Re-run supabase/seed/
//  doubles_demo_reset.sql plus the staging steps afterwards.
//

import XCTest

final class DoublesDemoCapture: XCTestCase {

    override func setUpWithError() throws {
        // Keep going after a miss so one bad screen doesn't cost the rest.
        continueAfterFailure = true
    }

    // MARK: - Helpers

    private func shot(_ app: XCUIApplication, _ number: Int, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = String(format: "%02d-%@", number, name)
        a.lifetime = .keepAlways
        add(a)
    }

    private func signIn(_ app: XCUIApplication, email: String, password: String) {
        app.launchEnvironment["VOLEE_UI_TEST_EMAIL"] = email
        app.launchEnvironment["VOLEE_UI_TEST_PWD"]   = password
        app.launch()
    }

    @discardableResult
    private func scrollTo(_ app: XCUIApplication, _ e: XCUIElement, max: Int = 12) -> Bool {
        for _ in 0..<max {
            if e.isHittable { return true }
            app.swipeUp()
            Thread.sleep(forTimeInterval: 0.45)
        }
        return e.isHittable
    }

    private func openDoubles(_ app: XCUIApplication) {
        _ = app.buttons["tab_Home"].waitForExistence(timeout: 25)

        // The gear carries no accessibility identifier, so the identifier and
        // image lookups both miss. Falling back to the last hittable button in
        // the header is what actually works — omitting this fallback left the
        // capture sitting on the Home screen for every shot.
        let gear = app.buttons["settings_button"].exists
            ? app.buttons["settings_button"]
            : app.images["gearshape"].firstMatch

        if gear.exists && gear.isHittable {
            gear.tap()
        } else if let last = app.buttons.allElementsBoundByIndex.filter({ $0.isHittable }).last {
            last.tap()
        }
        Thread.sleep(forTimeInterval: 2.0)

        let entry = app.staticTexts["Doubles enrollment"]
        _ = scrollTo(app, entry)
        if entry.isHittable { entry.tap() }
        Thread.sleep(forTimeInterval: 2.5)
    }

    private func tapHub(_ app: XCUIApplication, _ id: String) {
        let row = app.buttons[id]
        for _ in 0..<3 { app.swipeUp(); Thread.sleep(forTimeInterval: 0.4) }
        _ = scrollTo(app, row)
        if row.isHittable { row.tap() }
        Thread.sleep(forTimeInterval: 2.0)
    }

    private func back(_ app: XCUIApplication) {
        let b = app.navigationBars.buttons.element(boundBy: 0)
        if b.exists && b.isHittable { b.tap() } else { app.swipeRight() }
        Thread.sleep(forTimeInterval: 1.5)
    }

    // MARK: - Capture 1 — signup flow (shots 1–3)

    func testCaptureSignupFlow() throws {
        let app = XCUIApplication()
        signIn(app, email: "dubs.charlie@volee.test", password: "VoleeDubs!Charlie26")
        openDoubles(app)

        // 1 — enrollment card: Winter 2027, ladder already selected
        shot(app, 1, "signup-enrollment-card")

        // 2 — recommended partners, before typing anything
        let choose = app.buttons["Choose your partner"].exists
            ? app.buttons["Choose your partner"] : app.staticTexts["Choose your partner"]
        if scrollTo(app, choose) { choose.tap() }
        Thread.sleep(forTimeInterval: 3.0)
        shot(app, 2, "signup-recommended-partners")

        // 3 — the ±0.5 guardrail, via search for the 5.0 account
        let field = app.textFields["Search by name or username"]
        if field.waitForExistence(timeout: 5) {
            field.tap()
            field.typeText("Dubs Delta")
            Thread.sleep(forTimeInterval: 3.0)
            let delta = app.staticTexts["Dubs Delta"]
            if delta.waitForExistence(timeout: 5), delta.isHittable { delta.tap() }
            Thread.sleep(forTimeInterval: 3.0)
        }
        shot(app, 3, "signup-rating-guardrail")
    }

    // MARK: - Capture 2 — ladder, play, flex, notifications (shots 4–12)

    func testCaptureLadderAndPlay() throws {
        let app = XCUIApplication()
        signIn(app, email: "dubs.alpha@volee.test", password: "VoleeDubs!Alpha26")
        openDoubles(app)

        shot(app, 40, "enrolled-hub")

        // 4 — standings
        tapHub(app, "doubles_hub_ladder")
        shot(app, 4, "ladder-standings")

        // 5 — challenge sheet (opened against the team with no live challenge)
        let challenge = app.buttons["Challenge"].firstMatch
        if scrollTo(app, challenge) {
            challenge.tap()
            Thread.sleep(forTimeInterval: 2.5)
            shot(app, 5, "challenge-sheet")
            let cancel = app.buttons["Cancel"]
            if cancel.exists { cancel.tap() }
            Thread.sleep(forTimeInterval: 1.5)
        }
        back(app)

        // 6 — matches list: one to accept, one to confirm
        tapHub(app, "doubles_hub_matches")
        shot(app, 6, "matches-list")

        // 7 — the confirmation prompt (screenshot only; not tapped)
        let confirmPrompt = app.staticTexts["They reported a result. Does it look right?"]
        if scrollTo(app, confirmPrompt) { shot(app, 7, "score-confirmation") }

        // 8 — score entry with the tiebreak row appearing.
        // NOTE: accepting here CONSUMES the pending challenge.
        let accept = app.buttons["Accept"].firstMatch
        if accept.exists && accept.isHittable {
            accept.tap()
            Thread.sleep(forTimeInterval: 3.0)
        }
        let report = app.buttons["Report score"].firstMatch
        if scrollTo(app, report) {
            report.tap()
            Thread.sleep(forTimeInterval: 2.5)

            // Split sets so the 10-point match tiebreak row appears (REQ-M1).
            let fields = app.textFields
            if fields.count >= 4 {
                let entries = ["6", "4", "3", "6"]
                for (i, v) in entries.enumerated() where i < fields.count {
                    let f = fields.element(boundBy: i)
                    if f.isHittable { f.tap(); f.typeText(v) }
                }
                Thread.sleep(forTimeInterval: 1.5)
            }
            // Dismiss the number pad so the shot shows the whole form,
            // including the validation line and the submit button.
            app.staticTexts["Match against"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 1.0)
            shot(app, 8, "score-entry-tiebreak")
            let cancel = app.buttons["Cancel"]
            if cancel.exists { cancel.tap() }
            Thread.sleep(forTimeInterval: 1.5)
        }
        back(app)

        // 9 + 10 — flex feed, and the derived Mixed Doubles tag
        tapHub(app, "doubles_hub_flex")
        shot(app, 9, "flex-feed")
        let mixed = app.staticTexts["MIXED DOUBLES"].firstMatch
        if mixed.exists { shot(app, 10, "flex-mixed-label") }

        // 11 — posting a request, with the notification filters
        let post = app.buttons["Post a match request"]
        if scrollTo(app, post) {
            post.tap()
            Thread.sleep(forTimeInterval: 2.5)
            app.swipeUp()
            Thread.sleep(forTimeInterval: 0.8)
            shot(app, 11, "flex-post-filters")
            let cancel = app.buttons["Cancel"]
            if cancel.exists { cancel.tap() }
            Thread.sleep(forTimeInterval: 1.5)
        }
        back(app)

        // 12 — notifications
        tapHub(app, "doubles_hub_notifications")
        shot(app, 12, "notifications")
    }
}
