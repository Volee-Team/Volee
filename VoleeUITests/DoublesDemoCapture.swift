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

    /// Home → the doubles team card. Until 2026-08-26 this went through
    /// Settings → "Doubles (beta)", a holding place while REQ-X2 waited on
    /// where doubles should live. It lives in the tabs now; the card on Home
    /// is the way into everything team-shaped.
    private func openDoubles(_ app: XCUIApplication) {
        _ = app.buttons["tab_Home"].waitForExistence(timeout: 25)
        let card = app.buttons["home_doubles_card"]
        // Loads after the singles data on purpose, so give it room.
        _ = card.waitForExistence(timeout: 25)
        _ = scrollTo(app, card)
        if card.isHittable { card.tap() }
        Thread.sleep(forTimeInterval: 2.5)
    }

    private func tab(_ app: XCUIApplication, _ id: String) {
        let b = app.buttons[id]
        if b.waitForExistence(timeout: 10), b.isHittable { b.tap() }
        Thread.sleep(forTimeInterval: 2.0)
    }

    /// Doubles screens draw their own VoleeHeader (like every singles screen)
    /// since 2026-09-03, so the back control is a labelled button, not a
    /// system navigation bar item.
    private func back(_ app: XCUIApplication) {
        let b = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Back'")).firstMatch
        if b.waitForExistence(timeout: 3), b.isHittable { b.tap() } else { app.swipeRight() }
        Thread.sleep(forTimeInterval: 1.5)
    }

    // MARK: - Capture 1 — signup flow (shots 1–3)

    func testCaptureSignupFlow() throws {
        let app = XCUIApplication()
        signIn(app, email: "jonah.frye@volee.test", password: TestCredentials.password)
        openDoubles(app)

        // 1 — enrollment card: Winter 2027, ladder already selected
        shot(app, 1, "signup-enrollment-card")

        // 2 — recommended partners, before typing anything
        let choose = app.buttons["Register for doubles"].exists
            ? app.buttons["Register for doubles"] : app.staticTexts["Register for doubles"]
        if scrollTo(app, choose) { choose.tap() }
        Thread.sleep(forTimeInterval: 3.0)
        shot(app, 2, "signup-recommended-partners")

        // 3 — the ±0.5 guardrail, via search for the 5.0 account
        let field = app.textFields["Search your friends"]
        if field.waitForExistence(timeout: 5) {
            field.tap()
            field.typeText("Chris Nolan")
            Thread.sleep(forTimeInterval: 3.0)
            let delta = app.staticTexts["Chris Nolan"]
            if delta.waitForExistence(timeout: 5), delta.isHittable { delta.tap() }
            Thread.sleep(forTimeInterval: 3.0)
        }
        shot(app, 3, "signup-rating-guardrail")
    }

    // MARK: - Capture 1b — building a 2-4 player team (REQ-T1)

    /// Unlike the rest of this file this one DOES assert, because it's the
    /// only automated check that the picker actually builds a four-player
    /// roster rather than just rendering one.
    ///
    /// Runs as Juliet, who never joins a team in doubles_demo_stage.sql, so
    /// the picker always has five free friends to choose from. It DOES send
    /// the invites — that's the half worth proving — which leaves Juliet on a
    /// pending team. Clear it afterwards, or Juliet stops being a fresh
    /// registrant:
    ///
    ///   delete from public.doubles_teams t
    ///    using public.doubles_team_members m, public.profiles p
    ///    where m.team_id = t.id and p.id = m.player_id
    ///      and p.display_name = 'Jonah Frye' and t.state = 'pending';
    ///
    func testCaptureTeamBuilding() throws {
        let app = XCUIApplication()
        signIn(app, email: "jonah.frye@volee.test", password: TestCredentials.password)
        openDoubles(app)

        shot(app, 20, "team-enrollment-card")

        let open = app.buttons["Register for doubles"].exists
            ? app.buttons["Register for doubles"] : app.staticTexts["Register for doubles"]
        if scrollTo(app, open) { open.tap() }
        Thread.sleep(forTimeInterval: 3.0)
        shot(app, 21, "team-friends-list")

        // REQ-T4 — a friend who's already on a team stays findable (so the
        // search doesn't look broken) but can't be added.
        let field = app.textFields["Search your friends"]
        if field.waitForExistence(timeout: 5) {
            field.tap()
            field.typeText("Ravi")
            Thread.sleep(forTimeInterval: 2.5)
            XCTAssertTrue(app.staticTexts["Ravi Shah"].waitForExistence(timeout: 6),
                          "A taken friend should still be findable by search")
            XCTAssertTrue(app.staticTexts["ON A TEAM"].exists,
                          "Taken friend isn't flagged")
            app.staticTexts["Ravi Shah"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 2.5)
            XCTAssertFalse(app.staticTexts["2 of 4"].exists,
                           "Tapping a player already on a team added them anyway")
            shot(app, 26, "team-taken-friend-blocked")

            // Clear the field so the friends list comes back.
            if app.buttons["Clear text"].exists { app.buttons["Clear text"].tap() }
            else { field.tap(); field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 9)) }
            Thread.sleep(forTimeInterval: 2.0)
        }

        // Each tap probes the new pick against you AND everyone already on the
        // roster, so give the round trips room.
        for (i, name) in ["Danny Cole", "Theo Vance", "Owen Pike"].enumerated() {
            let row = app.staticTexts[name].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 8), "\(name) missing from the friends list")
            _ = scrollTo(app, row)
            row.tap()
            Thread.sleep(forTimeInterval: 3.0)
            shot(app, 22 + i, "team-roster-\(i + 2)-players")
        }

        // 4 of 4 — you plus three.
        XCTAssertTrue(app.staticTexts["4 of 4"].exists,
                      "Roster count didn't reach 4 of 4")
        // First pick is the second primary (REQ-K4); the rest are alternates.
        XCTAssertEqual(app.staticTexts.matching(identifier: "MAIN").count, 2,
                       "Expected exactly two MAIN badges — you and your first pick")
        XCTAssertEqual(app.staticTexts.matching(identifier: "ALT").count, 2,
                       "Expected two ALT badges")

        // By identifier, not label — the label counts invites. Guard the tap:
        // scrolling the roster card can put the button under the keyboard-less
        // safe area, and a miss here would otherwise read as a product bug.
        let send = app.buttons["doubles_send_invites"]
        XCTAssertTrue(send.exists, "Send button missing")
        XCTAssertEqual(send.label, "Send 3 invites", "Send button didn't pluralise")
        _ = scrollTo(app, send)
        if send.exists && send.isHittable { send.tap() }
        Thread.sleep(forTimeInterval: 5.0)
        shot(app, 25, "team-awaiting-three-partners")

        XCTAssertTrue(app.staticTexts["Waiting on 3 partners"].waitForExistence(timeout: 10),
                      "Enrollment didn't land on the multi-invite waiting state")
    }

    // MARK: - Capture 1d — editing a team during late registration (REQ-R2)

    /// Lives here rather than in its own class because `openDoubles` is the
    /// only navigation into this feature that reliably works — a fresh copy of
    /// the gear tap sat on the Home screen every time.
    ///
    /// Marcus is on a confirmed team in a season whose late window is still
    /// open, so the roster is NOT locked yet and Edit team should be offered.
    func testCaptureEditTeam() throws {
        let app = XCUIApplication()
        signIn(app, email: "marcus.reed@volee.test", password: TestCredentials.password)
        openDoubles(app)

        let edit = app.buttons["doubles_edit_team"]
        XCTAssertTrue(edit.waitForExistence(timeout: 15),
                      "No Edit team button — late registration should still be open")
        _ = scrollTo(app, edit)
        shot(app, 40, "edit-entry-point")

        edit.tap()
        Thread.sleep(forTimeInterval: 4.0)
        shot(app, 41, "edit-team-sheet")

        XCTAssertTrue(app.staticTexts["TEAM NAME"].waitForExistence(timeout: 10),
                      "Edit sheet didn't open")
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'ROSTER'")).firstMatch.exists,
                      "No roster section")
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'until'")).firstMatch.exists,
                      "The edit window deadline isn't shown")
    }

    // MARK: - Capture 1c — Rate My Match (REQ-F1)

    /// Alpha's team has played and confirmed matches, so the hub prompt should
    /// be waiting. Asserts, because this is the only automated check that the
    /// prompt appears, submits, and then stops asking.
    ///
    /// Writes real ratings. They're private to the rater and invisible to
    /// every other player, so this doesn't disturb the demo — and re-running
    /// upserts rather than duplicating.
    func testCaptureRateMyMatch() throws {
        let app = XCUIApplication()
        signIn(app, email: "marcus.reed@volee.test", password: TestCredentials.password)
        openDoubles(app)

        // Assert on the card's own header rather than an identifier: the
        // prompt is a plain VStack, and SwiftUI doesn't expose a container as
        // an accessibility element unless it's told to, so `otherElements`
        // never matches it however the identifier is spelled.
        let header = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'How w'")).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 20),
                      "No rating prompt, but Alpha has confirmed matches")
        _ = scrollTo(app, header)
        shot(app, 30, "rate-hub-prompt")

        let rate = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Rate'")).firstMatch
        XCTAssertTrue(rate.waitForExistence(timeout: 5), "No rateable match listed")
        // Count from the header, not from the rows. Two matches against the
        // same opponents produce IDENTICAL row labels — Alpha has exactly
        // that — so "is this row gone?" gives a false failure. The card also
        // only ever lists three, so the visible row count doesn't move either.
        let before = pendingCount(app)
        XCTAssertGreaterThan(before, 0, "Header didn't report anything to rate")
        rate.tap()
        Thread.sleep(forTimeInterval: 2.5)
        shot(app, 31, "rate-sheet-empty")

        // Stars are required; everything else is optional.
        let submit = app.buttons["doubles_submit_rating"]
        XCTAssertTrue(submit.waitForExistence(timeout: 5), "Rating sheet didn't open")
        XCTAssertFalse(submit.isEnabled, "Submit should be disabled until a star is picked")

        app.buttons["doubles_star_4"].tap()
        Thread.sleep(forTimeInterval: 1.0)
        // Chips are Buttons whose label is the tag text, not StaticTexts.
        app.buttons["Close match"].firstMatch.tap()
        app.buttons["Well matched"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.0)
        shot(app, 32, "rate-sheet-filled")

        XCTAssertTrue(submit.isEnabled, "Submit still disabled after picking a rating")
        submit.tap()
        Thread.sleep(forTimeInterval: 5.0)
        shot(app, 33, "rate-after-submit")

        XCTAssertEqual(pendingCount(app), before - 1,
                       "Rating didn't remove that match from the prompt")
    }

    /// How many occasions the hub says are still unrated, read off the card's
    /// own header. 0 when the prompt is gone entirely, which is the correct
    /// answer once everything has been rated.
    private func pendingCount(_ app: XCUIApplication) -> Int {
        let one = app.staticTexts["How was your match?"]
        if one.exists { return 1 }
        let many = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'How were your last '")).firstMatch
        guard many.exists,
              let n = many.label.split(separator: " ").compactMap({ Int($0) }).first
        else { return 0 }
        return n
    }

    // MARK: - Capture 2 — ladder, play, flex (shots 4–11)

    /// Notifications (old shot 12) no longer have a screen of their own —
    /// they go through the same tab badges and banner as singles.
    func testCaptureLadderAndPlay() throws {
        let app = XCUIApplication()
        signIn(app, email: "marcus.reed@volee.test", password: TestCredentials.password)
        openDoubles(app)

        shot(app, 40, "team-screen")
        back(app)

        // 4 — standings, on the Ladder tab behind the Singles/Doubles switch
        tab(app, "tab_Ladder")
        let toDoubles = app.buttons["ladder_mode_doubles"]
        if toDoubles.waitForExistence(timeout: 15), toDoubles.isHittable { toDoubles.tap() }
        Thread.sleep(forTimeInterval: 3.0)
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

        // 6 — matches: doubles rows sit badged in the Challenges tab
        tab(app, "tab_Challenges")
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

        // 9 + 10 — flex feed, reached from the Open tab where "find someone
        // to play" already lives; and the derived Mixed Doubles tag
        let open = app.buttons["challengeTab_Open"]
        if open.waitForExistence(timeout: 5), open.isHittable { open.tap() }
        Thread.sleep(forTimeInterval: 1.5)
        let flex = app.buttons["challenges_flex_play"]
        if scrollTo(app, flex) { flex.tap() }
        Thread.sleep(forTimeInterval: 2.5)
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
    }
}
