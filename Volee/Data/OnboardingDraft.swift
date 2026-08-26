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
/// A draft written by an older build still decodes: a missing key takes the
/// property's default rather than throwing away the whole draft.
///
/// That needs the hand-written `init(from:)` at the bottom. Swift's
/// synthesised decoder does NOT fall back to default values for non-optional
/// properties -- it throws keyNotFound. This header claimed otherwise from
/// 2026-08-19 until 2026-08-26, and the test that was supposed to prove it
/// quietly included every non-optional field, so it only ever exercised the
/// optional ones.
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

    // See the type doc: hand-written so a missing key is a default, not a
    // thrown error. The optional fields decode the same either way; the
    // non-optional ones (step, dobConfirmed, yearsPlaying, ntrpInput,
    // utrText, savedAt) are the reason this exists.
    enum CodingKeys: String, CodingKey {
        case step, dateOfBirth, dobConfirmed, ballType, playIntent, yearsPlaying
        case tournaments, matchExperience, genderLadder, adultGender
        case ntrpInput, pickedNTRP, pickedNTRPSource, utrText, savedAt
    }

    /// Declaring `init(from:)` suppresses the synthesised memberwise init,
    /// and OnboardingView builds a draft field-by-field, so it comes back
    /// by hand. Every parameter keeps the property's default.
    init(step: Int = 0,
         dateOfBirth: Date? = nil,
         dobConfirmed: Bool = false,
         ballType: String? = nil,
         playIntent: String? = nil,
         yearsPlaying: Int = 0,
         tournaments: String? = nil,
         matchExperience: String? = nil,
         genderLadder: String? = nil,
         adultGender: String? = nil,
         ntrpInput: String = "",
         pickedNTRP: Double? = nil,
         pickedNTRPSource: String? = nil,
         utrText: String = "",
         savedAt: Date = Date()) {
        self.step = step
        self.dateOfBirth = dateOfBirth
        self.dobConfirmed = dobConfirmed
        self.ballType = ballType
        self.playIntent = playIntent
        self.yearsPlaying = yearsPlaying
        self.tournaments = tournaments
        self.matchExperience = matchExperience
        self.genderLadder = genderLadder
        self.adultGender = adultGender
        self.ntrpInput = ntrpInput
        self.pickedNTRP = pickedNTRP
        self.pickedNTRPSource = pickedNTRPSource
        self.utrText = utrText
        self.savedAt = savedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        step             = try c.decodeIfPresent(Int.self,    forKey: .step) ?? 0
        dateOfBirth      = try c.decodeIfPresent(Date.self,   forKey: .dateOfBirth)
        dobConfirmed     = try c.decodeIfPresent(Bool.self,   forKey: .dobConfirmed) ?? false
        ballType         = try c.decodeIfPresent(String.self, forKey: .ballType)
        playIntent       = try c.decodeIfPresent(String.self, forKey: .playIntent)
        yearsPlaying     = try c.decodeIfPresent(Int.self,    forKey: .yearsPlaying) ?? 0
        tournaments      = try c.decodeIfPresent(String.self, forKey: .tournaments)
        matchExperience  = try c.decodeIfPresent(String.self, forKey: .matchExperience)
        genderLadder     = try c.decodeIfPresent(String.self, forKey: .genderLadder)
        adultGender      = try c.decodeIfPresent(String.self, forKey: .adultGender)
        ntrpInput        = try c.decodeIfPresent(String.self, forKey: .ntrpInput) ?? ""
        pickedNTRP       = try c.decodeIfPresent(Double.self, forKey: .pickedNTRP)
        pickedNTRPSource = try c.decodeIfPresent(String.self, forKey: .pickedNTRPSource)
        utrText          = try c.decodeIfPresent(String.self, forKey: .utrText) ?? ""
        savedAt          = try c.decodeIfPresent(Date.self,   forKey: .savedAt) ?? Date()
    }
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
