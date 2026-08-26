//
//  FamilySignupProgressTests.swift
//  VoleeTests
//
//  The record that lets an interrupted family signup resume. What can go
//  wrong here is the store, not the routing: a record surviving when it
//  shouldn't drops a parent into a wizard they didn't open.
//

import XCTest
@testable import Volee

final class FamilySignupProgressTests: XCTestCase {

    private let userA = UUID()
    private let userB = UUID()

    override func tearDown() {
        FamilySignupProgressStore.clear(userId: userA)
        FamilySignupProgressStore.clear(userId: userB)
        FamilySignupProgressStore.clear(userId: nil)
        super.tearDown()
    }

    // MARK: - Round trip

    func testSavesAndRestoresWhatTheParentAskedFor() {
        let p = FamilySignupProgress(parentName: "Kat Judge",
                                     kidCount: 3,
                                     parentIsPlaying: false)
        FamilySignupProgressStore.save(p, userId: userA)

        let back = FamilySignupProgressStore.load(userId: userA)
        XCTAssertEqual(back?.parentName, "Kat Judge")
        XCTAssertEqual(back?.kidCount, 3)
        XCTAssertEqual(back?.parentIsPlaying, false)
    }

    func testNothingSavedMeansNothingToResume() {
        XCTAssertNil(FamilySignupProgressStore.load(userId: userA))
    }

    // MARK: - Separation

    /// Two family owners on one device (sign out, sign in as someone else)
    /// must not inherit each other's half-built family.
    func testRecordsAreSeparatePerUser() {
        FamilySignupProgressStore.save(
            FamilySignupProgress(parentName: "Kat", kidCount: 3, parentIsPlaying: false),
            userId: userA)
        FamilySignupProgressStore.save(
            FamilySignupProgress(parentName: "Sam", kidCount: 1, parentIsPlaying: true),
            userId: userB)

        XCTAssertEqual(FamilySignupProgressStore.load(userId: userA)?.parentName, "Kat")
        XCTAssertEqual(FamilySignupProgressStore.load(userId: userB)?.parentName, "Sam")
        XCTAssertEqual(FamilySignupProgressStore.load(userId: userB)?.kidCount, 1)
    }

    // MARK: - Refusals

    /// kidCount 0 is an individual signup wearing a family hat. Resuming into
    /// a carousel with nothing to collect would be a dead end.
    func testZeroKidsIsNeverSaved() {
        FamilySignupProgressStore.save(
            FamilySignupProgress(parentName: "Kat", kidCount: 0, parentIsPlaying: true),
            userId: userA)
        XCTAssertNil(FamilySignupProgressStore.load(userId: userA))
    }

    func testStaleRecordIsDiscardedRatherThanResumed() {
        var p = FamilySignupProgress(parentName: "Kat", kidCount: 2, parentIsPlaying: true)
        FamilySignupProgressStore.save(p, userId: userA)

        // save() stamps savedAt, so age it by hand and write it back.
        p.savedAt = Date().addingTimeInterval(-(FamilySignupProgress.maxAge + 60))
        let data = try! JSONEncoder().encode(p)
        UserDefaults.standard.set(data, forKey: FamilySignupProgressStore.key(userId: userA))

        XCTAssertNil(FamilySignupProgressStore.load(userId: userA),
                     "A month-old half-built family should start over, not resume")
    }

    /// And discarding it should actually delete it, not just hide it.
    func testLoadingAStaleRecordClearsIt() {
        var p = FamilySignupProgress(parentName: "Kat", kidCount: 2, parentIsPlaying: true)
        p.savedAt = Date().addingTimeInterval(-(FamilySignupProgress.maxAge + 60))
        let data = try! JSONEncoder().encode(p)
        UserDefaults.standard.set(data, forKey: FamilySignupProgressStore.key(userId: userA))

        _ = FamilySignupProgressStore.load(userId: userA)
        XCTAssertNil(UserDefaults.standard.data(forKey: FamilySignupProgressStore.key(userId: userA)))
    }

    // MARK: - Clearing

    func testClearRemovesTheRecord() {
        FamilySignupProgressStore.save(
            FamilySignupProgress(parentName: "Kat", kidCount: 2, parentIsPlaying: true),
            userId: userA)
        FamilySignupProgressStore.clear(userId: userA)
        XCTAssertNil(FamilySignupProgressStore.load(userId: userA))
    }

    // MARK: - Forward compatibility

    /// A record written by an older build must still decode. Throwing the
    /// whole thing away on an unknown shape would re-strand the family.
    func testRecordMissingNewerFieldsStillDecodes() {
        let legacy = #"{"parentName":"Kat","kidCount":2}"#.data(using: .utf8)!
        UserDefaults.standard.set(legacy, forKey: FamilySignupProgressStore.key(userId: userA))

        let back = FamilySignupProgressStore.load(userId: userA)
        XCTAssertEqual(back?.parentName, "Kat")
        XCTAssertEqual(back?.kidCount, 2)
        XCTAssertEqual(back?.parentIsPlaying, true, "missing field should take the default")
    }
}
