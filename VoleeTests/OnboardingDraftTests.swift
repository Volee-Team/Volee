//
//  OnboardingDraftTests.swift
//  VoleeTests
//
//  "Save for later" for onboarding (tester report, 2026-08-11): quitting
//  part-way through used to lose everything.
//
//  Unit tests rather than a UI test on purpose. What can actually go wrong
//  here is the STORE — keys colliding between kids, a stale draft coming back
//  to life, an empty one being restored over a fresh start. Driving seven
//  onboarding screens in the simulator would exercise none of that any better
//  and would be far slower.
//

import XCTest
@testable import Volee

final class OnboardingDraftTests: XCTestCase {

    private let userA = UUID()
    private let userB = UUID()

    override func tearDown() {
        for subject in [nil, "Alex", "Sam"] as [String?] {
            for u in [userA, userB] {
                OnboardingDraftStore.clear(userId: u, subject: subject)
            }
        }
        super.tearDown()
    }

    private func draft(step: Int, dob: Date = Date(timeIntervalSince1970: 1_000_000)) -> OnboardingDraft {
        var d = OnboardingDraft()
        d.step = step
        d.dateOfBirth = dob
        d.dobConfirmed = true
        return d
    }

    func testRoundTripsEveryAnswer() {
        var d = draft(step: 4)
        d.ballType = "Green"
        d.genderLadder = "Girls"
        d.yearsPlaying = 3
        d.ntrpInput = "3.5"
        d.pickedNTRP = 3.5
        d.utrText = "7.2"
        OnboardingDraftStore.save(d, userId: userA, subject: nil)

        let back = OnboardingDraftStore.load(userId: userA, subject: nil)
        XCTAssertEqual(back?.step, 4)
        XCTAssertEqual(back?.ballType, "Green")
        XCTAssertEqual(back?.genderLadder, "Girls")
        XCTAssertEqual(back?.yearsPlaying, 3)
        XCTAssertEqual(back?.pickedNTRP, 3.5)
        XCTAssertEqual(back?.utrText, "7.2")
    }

    /// The one that would be worst in practice: the family carousel runs the
    /// same screen per kid, so a shared key would restore one kid's answers
    /// into another's setup — silently wrong, which beats obviously empty.
    func testDraftsAreSeparatePerSubject() {
        var alex = draft(step: 3); alex.genderLadder = "Boys"
        var sam  = draft(step: 6); sam.genderLadder  = "Girls"
        OnboardingDraftStore.save(alex, userId: userA, subject: "Alex")
        OnboardingDraftStore.save(sam,  userId: userA, subject: "Sam")

        XCTAssertEqual(OnboardingDraftStore.load(userId: userA, subject: "Alex")?.genderLadder, "Boys")
        XCTAssertEqual(OnboardingDraftStore.load(userId: userA, subject: "Sam")?.genderLadder, "Girls")
        // The parent's own onboarding is a third, separate slot.
        XCTAssertNil(OnboardingDraftStore.load(userId: userA, subject: nil))
    }

    func testDraftsAreSeparatePerUser() {
        OnboardingDraftStore.save(draft(step: 5), userId: userA, subject: nil)
        XCTAssertNil(OnboardingDraftStore.load(userId: userB, subject: nil),
                     "One account restored another's onboarding progress")
    }

    /// Coming back to half-answered questions weeks later is more confusing
    /// than starting fresh, and a junior's answers may no longer even be true.
    func testStaleDraftIsDiscarded() {
        var d = draft(step: 5)
        d.savedAt = Date().addingTimeInterval(-(OnboardingDraft.maxAge + 60))
        // Write directly: save() re-stamps savedAt, which is what we're aging.
        let key = OnboardingDraftStore.key(userId: userA, subject: nil)
        UserDefaults.standard.set(try! JSONEncoder().encode(d), forKey: key)

        XCTAssertNil(OnboardingDraftStore.load(userId: userA, subject: nil))
        XCTAssertNil(UserDefaults.standard.data(forKey: key),
                     "A stale draft should be cleared, not left to be re-read")
    }

    /// Someone who opened onboarding and immediately backed out has nothing
    /// worth restoring — and a saved empty draft would make step 1 look like
    /// resumed progress.
    func testEmptyDraftIsNeverSaved() {
        OnboardingDraftStore.save(OnboardingDraft(), userId: userA, subject: nil)
        XCTAssertNil(OnboardingDraftStore.load(userId: userA, subject: nil))
    }

    /// Once onboarding finishes the answers are in a real profile row, so a
    /// surviving draft could only ever be restored over a completed setup.
    func testClearRemovesIt() {
        OnboardingDraftStore.save(draft(step: 5), userId: userA, subject: nil)
        OnboardingDraftStore.clear(userId: userA, subject: nil)
        XCTAssertNil(OnboardingDraftStore.load(userId: userA, subject: nil))
    }

    /// A draft written by an older build must not throw away everything just
    /// because it lacks a field added later.
    ///
    /// This version listed every non-optional field, so it only ever proved
    /// the OPTIONAL ones tolerated absence -- which they do for free. The
    /// interesting case is below.
    func testOlderDraftMissingOptionalFieldsStillDecodes() {
        let partial = #"{"step":3,"dobConfirmed":true,"yearsPlaying":0,"ntrpInput":"","utrText":"","savedAt":\#(Date().timeIntervalSinceReferenceDate)}"#
        let key = OnboardingDraftStore.key(userId: userA, subject: nil)
        UserDefaults.standard.set(Data(partial.utf8), forKey: key)

        let back = OnboardingDraftStore.load(userId: userA, subject: nil)
        XCTAssertEqual(back?.step, 3, "An older draft should still restore what it does have")
    }

    /// The case that actually bites: a NON-optional field missing.
    ///
    /// Swift's synthesised decoder throws keyNotFound rather than taking the
    /// property's default, so before the hand-written init(from:) this lost
    /// the entire draft. Only `step` is present here -- everything else,
    /// including the non-optional dobConfirmed / yearsPlaying / ntrpInput /
    /// utrText / savedAt, is absent.
    func testDraftMissingNonOptionalFieldsStillDecodes() {
        let key = OnboardingDraftStore.key(userId: userA, subject: nil)
        UserDefaults.standard.set(Data(#"{"step":4}"#.utf8), forKey: key)

        let back = OnboardingDraftStore.load(userId: userA, subject: nil)
        XCTAssertNotNil(back, "A draft missing later-added fields must survive, not vanish")
        XCTAssertEqual(back?.step, 4)
        XCTAssertEqual(back?.yearsPlaying, 0, "missing non-optional should take its default")
        XCTAssertEqual(back?.ntrpInput, "")
        XCTAssertEqual(back?.dobConfirmed, false)
    }
}
