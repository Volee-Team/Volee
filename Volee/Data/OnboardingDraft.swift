//
//  OnboardingDraft.swift
//  Volee
//
//  "Save for later" for onboarding. Reported by a tester, 2026-08-11: quit
//  part-way through and you start again from the beginning next time.
//
//  Onboarding is seven steps for a junior, and every answer lived in @State —
//  so backgrounding the app long enough for iOS to reclaim it, force-quitting,
//  or a crash all sent the user back to step 0 with nothing kept.
//
//  ── Why UserDefaults and not the server ────────────────────────────────────
//
//  This is scratch work, not a record: half-finished answers that are about to
//  be replaced by a real profile row. It's worth surviving a quit, a crash and
//  a sign-out; it isn't worth a table, a sync story, or a draft that outlives
//  the account it belongs to.
//
//  That IS a different call from the one made for the "Before You Play"
//  disclosures, which moved to the server the same day. The difference is what
//  losing it costs: a re-prompted legal acceptance annoys someone who already
//  agreed, whereas a lost draft costs a couple of minutes of tapping. If we
//  later want progress to follow someone to a new phone, this struct is the
//  thing to move — it's already Codable and already keyed by user.
//
//  ── Keyed by subject, not just by user ─────────────────────────────────────
//
//  The family flow runs this same screen once per kid. Keying only on the
//  signed-in user would restore kid one's answers into kid two's setup, which
//  is worse than not saving at all — silently wrong beats obviously empty.
//

import Foundation

/// Everything the onboarding screens collect, in one Codable box.
///
/// Every field is optional or defaulted so an older draft written by a
/// previous build still decodes: a missing key becomes a default rather than
/// throwing away the whole draft.
struct OnboardingDraft: Codable, Equatable {
    var step: Int = 0

    var dateOfBirth: Date?
    var dobConfirmed: Bool = false

    // Junior branch
    var ballType: String?
    var playIntent: String?
    var yearsPlaying: Int = 0
    var tournaments: String?
    var matchExperience: String?
    var genderLadder: String?

    // Adult branch
    var adultGender: String?
    var ntrpInput: String = ""
    var pickedNTRP: Double?
    var pickedNTRPSource: String?
    var utrText: String = ""

    /// When this draft was last touched. Old drafts are discarded rather than
    /// restored — coming back to half-answered questions weeks later is more
    /// confusing than starting fresh, and the answers may no longer be true
    /// (a junior's ball colour, say).
    var savedAt: Date = Date()

    static let maxAge: TimeInterval = 60 * 60 * 24 * 30   // 30 days

    var isStale: Bool { Date().timeIntervalSince(savedAt) > Self.maxAge }

    /// Nothing worth restoring — the user never got past the first screen.
    var isEmpty: Bool { step <= 1 && dateOfBirth == nil }
}

enum OnboardingDraftStore {

    /// One draft per user per SUBJECT. `subject` distinguishes each kid in the
    /// family carousel from the parent and from each other; nil is the
    /// person's own onboarding.
    static func key(userId: UUID?, subject: String?) -> String {
        let who = userId?.uuidString ?? "anon"
        let s = (subject ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        return s.isEmpty ? "onboardingDraft_\(who)" : "onboardingDraft_\(who)_\(s)"
    }

    static func load(userId: UUID?, subject: String?) -> OnboardingDraft? {
        guard let data = UserDefaults.standard.data(forKey: key(userId: userId, subject: subject)),
              let draft = try? JSONDecoder().decode(OnboardingDraft.self, from: data)
        else { return nil }

        if draft.isStale || draft.isEmpty {
            clear(userId: userId, subject: subject)
            return nil
        }
        return draft
    }

    static func save(_ draft: OnboardingDraft, userId: UUID?, subject: String?) {
        var d = draft
        d.savedAt = Date()
        guard !d.isEmpty, let data = try? JSONEncoder().encode(d) else { return }
        UserDefaults.standard.set(data, forKey: key(userId: userId, subject: subject))
    }

    /// Called once onboarding completes. The answers are in a real profile row
    /// by then, so keeping the draft would only risk restoring it over a
    /// finished setup.
    static func clear(userId: UUID?, subject: String?) {
        UserDefaults.standard.removeObject(forKey: key(userId: userId, subject: subject))
    }
}
