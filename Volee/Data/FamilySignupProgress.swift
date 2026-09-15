//
//  FamilySignupProgress.swift
//  Volee
//
//  Lets an interrupted family signup pick up where it left off.
//
//  Reported 2026-08-26: set up a family as manager + 1 child, close the app
//  right after typing the kid's name, and the kid is gone for good.
//
//  Two separate things went wrong there. The kid was never written — addKid
//  only fires once that kid's onboarding COMPLETES — and the app had no memory
//  a carousel had been running, because `familySignupDrafts` and
//  `kidsCompleted` are @State. The parent's own profile was already finished,
//  so the relaunch routed straight to MainView and left the family sitting at
//  zero kids. Six families were in that state on prod, four of them real
//  users, the oldest since 2026-07-05.
//
//  Restoring the Add Kid button gave those people a way out. This closes the
//  hole that put them there.
//
//  ── Why the saved kid count is NOT the resume position ─────────────────────
//
//  This stores only what the parent ASKED FOR: their name, how many members,
//  and whether they're playing. How far they actually got is read back from
//  the database at resume time, because a counter written on this device can
//  disagree with reality in both directions — a kid that committed a moment
//  before the app died would be re-created, and a kid added from another
//  device would be missed. The rows are the truth; this is just the intent.
//
//  That also makes the whole thing self-healing: if the family is already
//  complete by the time we look, there is nothing to resume and the record
//  deletes itself.
//
//  ── Why UserDefaults ───────────────────────────────────────────────────────
//
//  Same call as OnboardingDraft, for the same reason: this describes a wizard
//  in progress on one device, not a fact about the account. The server already
//  knows the durable half — the family row and every kid in it.
//

import Foundation

/// What the parent asked for on FamilySignupView, kept until the family
/// actually has that many members.
struct FamilySignupProgress: Codable, Equatable {
    var parentName: String = ""
    var kidCount: Int = 0
    var parentIsPlaying: Bool = true

    var savedAt: Date = Date()
    /// "Save and continue later" (Kat 2026-09-15): the record survives, but
    /// the resume prompt stays quiet until this passes so it doesn't nag on
    /// every launch. Settings → Family → Add a kid works meanwhile.
    var snoozedUntil: Date? = nil

    /// After a month, a half-built family is better restarted than resumed —
    /// and Add Kid in Settings → Family covers anyone who still wants to
    /// finish it.
    static let maxAge: TimeInterval = 60 * 60 * 24 * 30

    var isStale: Bool { Date().timeIntervalSince(savedAt) > Self.maxAge }

    /// Nothing to resume into.
    var isEmpty: Bool { kidCount <= 0 }

    // Hand-written so a missing key takes the property's default instead of
    // throwing. Swift's synthesised decoder does NOT fall back to defaults
    // for non-optional properties -- it throws keyNotFound and the whole
    // record is lost, which here means re-stranding the family this file
    // exists to rescue. Worth the boilerplate: adding a field later must not
    // invalidate every record already on disk.
    enum CodingKeys: String, CodingKey {
        case parentName, kidCount, parentIsPlaying, savedAt, snoozedUntil
    }

    init(parentName: String = "", kidCount: Int = 0,
         parentIsPlaying: Bool = true, savedAt: Date = Date()) {
        self.parentName = parentName
        self.kidCount = kidCount
        self.parentIsPlaying = parentIsPlaying
        self.savedAt = savedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        parentName      = try c.decodeIfPresent(String.self, forKey: .parentName) ?? ""
        kidCount        = try c.decodeIfPresent(Int.self,    forKey: .kidCount) ?? 0
        parentIsPlaying = try c.decodeIfPresent(Bool.self,   forKey: .parentIsPlaying) ?? true
        savedAt         = try c.decodeIfPresent(Date.self,   forKey: .savedAt) ?? Date()
        snoozedUntil    = try c.decodeIfPresent(Date.self,   forKey: .snoozedUntil)
    }

    var isSnoozed: Bool { snoozedUntil.map { $0 > Date() } ?? false }
}

enum FamilySignupProgressStore {

    static func key(userId: UUID?) -> String {
        "familySignupProgress_\(userId?.uuidString ?? "anon")"
    }

    static func load(userId: UUID?) -> FamilySignupProgress? {
        guard let data = UserDefaults.standard.data(forKey: key(userId: userId)),
              let progress = try? JSONDecoder().decode(FamilySignupProgress.self, from: data)
        else { return nil }

        if progress.isStale || progress.isEmpty {
            clear(userId: userId)
            return nil
        }
        if progress.isSnoozed { return nil }
        return progress
    }

    static func save(_ progress: FamilySignupProgress, userId: UUID?) {
        var p = progress
        p.savedAt = Date()
        guard !p.isEmpty, let data = try? JSONEncoder().encode(p) else { return }
        UserDefaults.standard.set(data, forKey: key(userId: userId))
    }

    /// Keep the record, stop prompting for `hours`. Reads the raw record
    /// rather than `load`, which hides a snoozed one.
    static func snooze(userId: UUID?, hours: Double = 24) {
        guard let data = UserDefaults.standard.data(forKey: key(userId: userId)),
              var p = try? JSONDecoder().decode(FamilySignupProgress.self, from: data)
        else { return }
        p.snoozedUntil = Date().addingTimeInterval(hours * 3600)
        if let encoded = try? JSONEncoder().encode(p) {
            UserDefaults.standard.set(encoded, forKey: key(userId: userId))
        }
    }

    /// Called when the carousel finishes, when the parent backs out of the
    /// signup flow, and when a resume finds the family already complete.
    static func clear(userId: UUID?) {
        UserDefaults.standard.removeObject(forKey: key(userId: userId))
    }
}
