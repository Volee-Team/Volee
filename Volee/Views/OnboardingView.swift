//
//  OnboardingView.swift
//  Volee
//
//  Created by Alex Epstein on 3/9/26.
//

import SwiftUI

// MARK: - Supporting Types

enum BallType: String, CaseIterable {
    case orange = "Orange"
    case green  = "Green"
    case yellow = "Yellow"

    var emoji: String {
        switch self {
        case .orange: return "🟠"
        case .green:  return "🟢"
        case .yellow: return "🎾"
        }
    }


    var subtitle: String {
        switch self {
        case .orange: return "Recommended up to age 10"
        case .green:  return "Recommended ages 10–12"
        case .yellow: return "Recommended ages 12 and up"
        }
    }

    var ageRecommendation: String {
        switch self {
        case .orange: return "Recommended up to age 10"
        case .green:  return "Recommended ages 10–12"
        case .yellow: return "Recommended ages 12 and up"
        }
    }

    var color: Color {
        switch self {
        case .orange: return Color(red: 166/255, green:  80/255, blue:  45/255)
        case .green:  return Color(red: 122/255, green: 140/255, blue:  90/255)
        case .yellow: return Color(red: 161/255, green: 106/255, blue:  46/255)
        }
    }

    /// Ladder name
    var ladder: String { "\(rawValue) Ladder" }
}

enum PlayIntent: String, CaseIterable {
    case recreational = "Recreational"
    case competitive  = "Competitive"

    var icon: String {
        switch self {
        case .recreational: return "figure.play"
        case .competitive:  return "trophy.fill"
        }
    }

    var detail: String {
        switch self {
        case .recreational: return "I play to have fun, exercise, and meet new players."
        case .competitive:  return "I compete to improve my level and prepare for tournament play."
        }
    }
}

enum TournamentFrequency: String, CaseIterable {
    case never     = "Never"
    case fewTimes  = "Sometimes"
    case regularly = "Regularly"
}

enum MatchExperience: String, CaseIterable {
    case none = "None"
    case some = "Some"
    case alot = "A lot"

    var detail: String {
        switch self {
        case .none: return "This is my first real experience playing matches"
        case .some: return "I play matches once in a while with my friends and family"
        case .alot: return "I play on my club/school team or play matches during my weekly clinics"
        }
    }

    var icon: String {
        switch self {
        case .none: return "leaf.fill"
        case .some: return "flame.fill"
        case .alot: return "star.fill"
        }
    }

    /// Rating multiplier within the tier's 100-point range - mirrors old SkillLevel
    var ratingFraction: Double {
        switch self {
        case .none: return 0.15
        case .some: return 0.50
        case .alot: return 0.85
        }
    }
}

enum AgeRange: String, CaseIterable {
    case under18 = "Under 18"
    case age18to25 = "18–25"
    case age26to35 = "26–35"
    case age36to50 = "36–50"
    case age50plus = "50+"

    var icon: String {
        switch self {
        case .under18:   return "person.crop.circle"
        case .age18to25: return "bolt.fill"
        case .age26to35: return "flame.fill"
        case .age36to50: return "star.fill"
        case .age50plus: return "crown.fill"
        }
    }
}

// MARK: - Tier Result

struct TierResult {
    let tier: Int
    let tierName: String
    let vRating: Int
    let ball: BallType
    let description: String

    var tierRatingRange: ClosedRange<Double> {
        let base = Double((tier - 1) * 100 + 100)
        return base...(base + 99)
    }
}

// MARK: - Tier Calculation

func calculateTier(ball: BallType, intent: PlayIntent, years: Int, tournaments: TournamentFrequency) -> TierResult {
    let isCompetitive  = intent == .competitive
    let hasTournaments = tournaments != .never
    let regularPlay    = tournaments == .regularly
    let experienced    = years >= 3
    let veteran        = years >= 6

    // Tier is determined purely by ball + primary goal (intent).
    // Years & tournament frequency only influence the vRating within the tier's range.
    let (tier, tierName, description, baseRating, maxRating): (Int, String, String, Int, Int) = {
        switch (ball, isCompetitive) {
        case (.orange, false): return (1, "Orange Recreational", "Recreational", 100, 199)
        case (.orange, true):  return (2, "Orange Competitive",  "Competitive",  200, 299)
        case (.green,  false): return (3, "Green Recreational",  "Recreational", 300, 399)
        case (.green,  true):  return (4, "Green Competitive",   "Competitive",  400, 499)
        case (.yellow, false): return (5, "Yellow Recreational", "Recreational", 500, 599)
        case (.yellow, true):  return (6, "Yellow Competitive",  "Competitive",  600, 700)
        }
    }()

    // Within-tier vRating bonus based on experience & tournament play.
    var bonus = 0
    if hasTournaments { bonus += 30 }
    if regularPlay    { bonus += 20 }
    if experienced    { bonus += 20 }
    if veteran        { bonus += 20 }

    return TierResult(tier: tier,
                      tierName: tierName,
                      vRating: min(maxRating, baseRating + bonus),
                      ball: ball,
                      description: description)
}

// MARK: - Skill Level Label

func skillLevelLabel(for rating: Int) -> String {
    switch rating {
    case 100...199: return "Beginner"
    case 200...299: return "Beginner–Intermediate"
    case 300...399: return "Intermediate"
    case 400...499: return "Intermediate–Advanced"
    case 500...599: return "Advanced"
    case 600...700: return "Elite"
    default:        return "Unrated"
    }
}

// MARK: - Main Onboarding Container

struct OnboardingView: View {
    @ObservedObject var auth: AuthViewModel

    /// Optional first name of the SUBJECT (the person whose profile is
    /// being set up). When nil → DOB prompt says "When were you born?"
    /// (default self-signup). When set → prompts swap to "When was
    /// [name] born?" so a parent setting up a kid's account knows whose
    /// data they're entering. Tara 2026-05-15: "it should be very clear
    /// which person you are entering the DOB for not just 'your'".
    var subjectName: String? = nil

    /// Optional small chip rendered above each step's content (e.g.
    /// "PARENT 1 OF 1" or "KID 1 OF 2") so the parent setting up
    /// multiple family members always knows where they are in the
    /// sequence. Tara 2026-05-16: "set up thir profile (with parent 1
    /// at the top)".
    var memberLabel: String? = nil

    /// When true, the DOB step blocks any date that puts the subject
    /// under 18 - the Continue button stays disabled and an explainer
    /// shows that an adult is required. Used for the family-plan
    /// SUBMITTER's own onboarding: the paying parent must be an adult
    /// (Tara 2026-05-16). Kid setups + solo Individual signups leave
    /// this false so juniors can still go through.
    var requireAdult: Bool = false

    /// The mirror of `requireAdult`, for anyone being added AS a family
    /// member. A subordinate seat is for a minor: an 18-year-old needs their
    /// own account, not a seat under someone else's. When true and the picked
    /// DOB puts the subject at 18+, Continue stays disabled and the step says
    /// so by name.
    ///
    /// Only the kid-setup call site sets this. The family owner's own
    /// onboarding uses `requireAdult`, and a solo signup uses neither, so
    /// juniors can still sign up alone.
    var requireMinor: Bool = false

    /// Called when onboarding is complete with the answers we need to seed
    /// the profile.
    ///
    /// Junior path: tier non-nil (1–6), vRating set, ageGroup non-nil for
    /// yellow players, ntrp/ntrpSource nil.
    /// Adult  path: tier nil, vRating derived from picked NTRP, gender is
    /// "Mens"/"Womens", ntrp + ntrpSource non-nil. Option B ("get USTA
    /// later") never reaches onComplete - the user has no rating yet, so we
    /// don't write a profile row until they come back and pick A or C.
    var onComplete: (_ tier: Int?, _ vRating: Int, _ gender: String,
                     _ dateOfBirth: Date, _ ageGroup: String?,
                     _ utrFromOnboarding: Double?,
                     _ ntrp: Double?, _ ntrpSource: String?) -> Void

    @State private var step = 0

    /// "Save for later". Onboarding is up to seven steps and every answer used
    /// to live only in @State, so a force-quit or an iOS memory reclaim sent
    /// the user back to step 0 with nothing kept. Progress is written on every
    /// change and restored on the way in.
    ///
    /// Keyed by subject as well as user: the family flow runs this same screen
    /// once per kid, and restoring kid one's answers into kid two's setup
    /// would be worse than not saving at all.
    private var draftSubject: String? { subjectName }

    /// True once the restore has run, so the autosave doesn't fire on the
    /// empty initial state and wipe the very draft it's about to load.
    @State private var draftLoaded = false

    private var currentDraft: OnboardingDraft {
        OnboardingDraft(
            step: step,
            dateOfBirth: dobConfirmed ? dateOfBirth : nil,
            dobConfirmed: dobConfirmed,
            ballType: ballType.rawValue,
            playIntent: playIntent.rawValue,
            yearsPlaying: yearsPlaying,
            tournaments: tournaments.rawValue,
            matchExperience: matchExperience.rawValue,
            genderLadder: genderLadder,
            adultGender: adultGender,
            ntrpInput: ntrpInput,
            pickedNTRP: pickedNTRP,
            pickedNTRPSource: pickedNTRPSource,
            utrText: utrText
        )
    }

    private func restoreDraft() {
        defer { draftLoaded = true }
        guard let d = OnboardingDraftStore.load(userId: auth.userId, subject: draftSubject) else { return }

        if let dob = d.dateOfBirth { dateOfBirth = dob; dobConfirmed = d.dobConfirmed }
        if let v = d.ballType.flatMap(BallType.init(rawValue:))              { ballType = v }
        if let v = d.playIntent.flatMap(PlayIntent.init(rawValue:))          { playIntent = v }
        if let v = d.tournaments.flatMap(TournamentFrequency.init(rawValue:)) { tournaments = v }
        if let v = d.matchExperience.flatMap(MatchExperience.init(rawValue:)) { matchExperience = v }
        yearsPlaying     = d.yearsPlaying
        genderLadder     = d.genderLadder
        adultGender      = d.adultGender
        ntrpInput        = d.ntrpInput
        pickedNTRP       = d.pickedNTRP
        pickedNTRPSource = d.pickedNTRPSource
        utrText          = d.utrText
        // Last, so the step restore isn't undone by skipWelcomeIfKidSetup.
        step = max(d.step, 1)
    }

    private func saveDraft() {
        guard draftLoaded else { return }
        OnboardingDraftStore.save(currentDraft, userId: auth.userId, subject: draftSubject)
    }

    private func clearDraft() {
        OnboardingDraftStore.clear(userId: auth.userId, subject: draftSubject)
    }

    /// When subjectName is set (kid-setup-by-parent path), skip the
    /// "Welcome to Volee" splash since the parent has already seen it
    /// for their own onboarding. Tara 2026-05-15: kids run the same
    /// onboarding screens but the welcome would be redundant.
    private func skipWelcomeIfKidSetup() {
        if subjectName?.trimmingCharacters(in: .whitespaces).isEmpty == false, step == 0 {
            step = 1
        }
    }

    // Junior answers
    @State private var ballType: BallType              = .orange
    @State private var playIntent: PlayIntent           = .recreational
    @State private var yearsPlaying: Int                = 0
    @State private var tournaments: TournamentFrequency = .never
    @State private var matchExperience: MatchExperience = .some
    // nil until the user explicitly picks. Was defaulted to "Boys", which
    // meant tapping straight through the gender step silently wrote that
    // value — and gender decides which ladder you land on, so a wrong guess
    // puts a player on the wrong ladder entirely. Doubles makes it worse:
    // team eligibility is gender-scoped (REQ-T5), so a silent default would
    // block or mis-place competitive registration. Required now: Continue
    // stays disabled until a choice is made.
    @State private var genderLadder: String?            = nil
    // Default DOB: January 1 of the current year (Tara 2026-05-16).
    // Lands the wheel at "top of every column" - January, day 1,
    // current year - so the user scrolls DOWN to find their actual
    // birth date instead of starting in some arbitrary mid-position.
    // Previously seeded to -14 years to mirror a "typical junior"
    // tester DOB; changed because (1) the default felt random and
    // (2) the picker now accepts the default without requiring an
    // interaction (see dobConfirmed below).
    //
    // Jan 1 of the CURRENT year until 2026-08-20 -- an infant, which the
    // new minimum-age rule refuses, so the screen would have opened with
    // Continue disabled and a red warning already on it. Now Jan 1 of the
    // youngest year the rule allows: still not random (it IS the rule's
    // boundary), still no forced interaction, and no error on arrival.
    //
    // Worth an opinion from Kat/Tara: whatever this default is, someone
    // tapping straight through writes it. The boundary is at least a
    // possible age, where the old default never was.
    @State private var dateOfBirth: Date                = {
        let year = Calendar.current.component(.year, from: Date()) - DOBStep.minimumAge
        let comps = DateComponents(year: year, month: 1, day: 1)
        return Calendar.current.date(from: comps) ?? Date()
    }()
    // Default true (Tara 2026-05-16). Was false to force the user to
    // touch the picker before Continue enabled, but the rule blocked
    // anyone whose DOB happened to match the default from advancing
    // without scrolling. Continue is enabled from the start; the
    // user can still scroll to change the date if they want.
    @State private var dobConfirmed: Bool               = true
    @State private var utrText: String                  = ""

    // Adult answers (used only when DOB indicates 18+)
    // nil until explicitly picked — same reasoning as genderLadder above.
    @State private var adultGender: String?             = nil
    @State private var ntrpInput: String                = ""
    /// Set after the user picks (or types) their NTRP. Drives the result
    /// summary screen so we can highlight which bucket they're in.
    @State private var pickedNTRP: Double?              = nil
    @State private var pickedNTRPSource: String?        = nil

    /// Total visible step counts for the progress dots. Juniors walk a 7-step
    /// path; adults take a shorter 4-step branch (DOB → Gender → 3 options →
    /// rating value). The DOB step lives at the top of both - we don't yet
    /// know which side the user is on until Continue is tapped, so we render
    /// it with the junior count (7). One small visual rebalance happens when
    /// an adult routes to step 10; acceptable for an MVP.
    private let juniorTotal = 7
    private let adultTotal  = 4

    var result: TierResult {
        calculateTier(ball: ballType, intent: playIntent, years: yearsPlaying, tournaments: tournaments)
    }

    private var isYellow: Bool { ballType == .yellow }

    /// True once DOB is confirmed and the user is 18+. Drives the post-DOB
    /// fork at step 1.
    private var isAdultUser: Bool {
        dobConfirmed && ageInYears(from: dateOfBirth) >= 18
    }

    var body: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()

            // VStack so the memberLabel chip sits ABOVE the step
            // content (instead of beside the OnboardingHeader's step
            // indicator dots). The chip is short - ~30pt total - so
            // pushing the rest of the page down by that much is
            // imperceptible. Tara 2026-05-16: "make it be on top of
            // the dots".
            VStack(spacing: 0) {
                if let memberLabel, !memberLabel.isEmpty, step > 0 {
                    Text(memberLabel)
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(1.0)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Theme.purple)
                        .clipShape(Capsule())
                        .padding(.top, 10)
                        .padding(.bottom, 2)
                }

                stepContent
            }
        }
        .animation(.easeInOut(duration: 0.35), value: step)
        .onAppear {
            // Restore FIRST: skipWelcomeIfKidSetup only nudges step 0 → 1, so
            // a restored step further in must not be clobbered by it.
            restoreDraft()
            skipWelcomeIfKidSetup()
        }
        // Autosave on every answer rather than only on step changes — someone
        // who quits mid-question keeps what they typed, not just the step they
        // were on.
        .onChange(of: step)             { _, _ in saveDraft() }
        .onChange(of: dateOfBirth)      { _, _ in saveDraft() }
        .onChange(of: dobConfirmed)     { _, _ in saveDraft() }
        .onChange(of: ballType)         { _, _ in saveDraft() }
        .onChange(of: playIntent)       { _, _ in saveDraft() }
        .onChange(of: yearsPlaying)     { _, _ in saveDraft() }
        .onChange(of: tournaments)      { _, _ in saveDraft() }
        .onChange(of: matchExperience)  { _, _ in saveDraft() }
        .onChange(of: genderLadder)     { _, _ in saveDraft() }
        .onChange(of: adultGender)      { _, _ in saveDraft() }
        .onChange(of: ntrpInput)        { _, _ in saveDraft() }
        .onChange(of: pickedNTRP)       { _, _ in saveDraft() }
        .onChange(of: pickedNTRPSource) { _, _ in saveDraft() }
        .onChange(of: utrText)          { _, _ in saveDraft() }
    }

    /// Switch over the current step. Pulled out of `body` so the
    /// memberLabel chip can live above it in the body's VStack without
    /// the switch having to grow a chip case itself.
    @ViewBuilder
    private var stepContent: some View {
        switch step {
            case 0: WelcomeStep { step = 1 }
            // DOB moved to step 1 (was step 2) - we need the age in hand
            // BEFORE asking ball type so adults can skip the junior funnel.
            case 1: DOBStep(total: juniorTotal, subjectName: subjectName,
                            requireAdult: requireAdult,
                            requireMinor: requireMinor,
                            dob: $dateOfBirth, confirmed: $dobConfirmed,
                            onNext: {
                                dobConfirmed = true
                                // Adults take the NTRP branch; juniors fall
                                // through to ball type as before.
                                step = isAdultUser ? 10 : 2
                            },
                            onBack: { step = 0 })
            case 2: BallTypeStep(total: juniorTotal, subjectName: subjectName, selection: $ballType,
                                 onNext: { step = 3 }, onBack: { step = 1 })
            case 3: PlayIntentStep(total: juniorTotal, subjectName: subjectName, selection: $playIntent,
                                   onNext: { step = 4 }, onBack: { step = 2 })
            case 4: YearsStep(total: juniorTotal, subjectName: subjectName, years: $yearsPlaying,
                              onNext: { step = 5 }, onBack: { step = 3 })
            case 5: TournamentStep(total: juniorTotal, subjectName: subjectName, selection: $tournaments, onNext: {
                // Yellow players (T5+T6) skip the L/M/H question - their
                // starting position is set by UTR instead.
                step = isYellow ? 7 : 6
            }, onBack: { step = 4 })
            case 6: MatchExperienceStep(total: juniorTotal, subjectName: subjectName, selection: $matchExperience,
                                        onNext: { step = 8 }, onBack: { step = 5 })
            case 7: UTRStep(total: juniorTotal, subjectName: subjectName, utrText: $utrText,
                            onNext: { step = 8 }, onBack: { step = 5 })
            case 8: GenderStep(total: juniorTotal, subjectName: subjectName, selection: $genderLadder,
                               onNext: { step = 9 },
                               onBack: { step = isYellow ? 7 : 6 })
            case 9: TierResultStep(result: result,
                                   yearsPlaying: yearsPlaying,
                                   matchExperience: matchExperience,
                                   utr: parsedUTR,
                                   isYellow: isYellow,
                                   subjectName: subjectName) { finalVRating in
                // Unreachable: step 8 gates Continue on a non-nil selection,
                // and every path into step 9 passes through it. Bounce back
                // rather than writing a guessed gender.
                guard let genderLadder else { step = 8; return }
                let ag: String? = isYellow ? yellowAgeGroup(forDOB: dateOfBirth) : nil
                clearDraft()
                onComplete(result.tier, finalVRating, genderLadder, dateOfBirth, ag, parsedUTR, nil, nil)
            }
                .overlay(alignment: .topLeading) {
                    BackChevron { step = 8 }
                        .padding(.leading, 16)
                        .padding(.top, 8)
                }
            // Adult NTRP path - entered from step 1 when DOB indicates 18+.
            case 10: AdultGenderStep(total: adultTotal, subjectName: subjectName, selection: $adultGender,
                                     onNext: { step = 11 }, onBack: { step = 1 })
            case 11: NTRPSourceStep(total: adultTotal, subjectName: subjectName,
                                    onPickedOfficial: { step = 12 },
                                    onPickedSelfRate: { step = 13 },
                                    onPickedUnrated: {
                                        // REQ-E2c: "not sure yet". Starts at 3.0 so singles
                                        // works; 'pending' keeps them off the competitive
                                        // doubles ladder until they rate themselves (E3).
                                        if let g = adultGender {
                                            finishAdult(ntrp: 3.0, source: "pending", gender: g)
                                        }
                                    },
                                    onBack: { step = 10 })
            case 12: NTRPNumericStep(total: adultTotal, subjectName: subjectName, ntrpText: $ntrpInput,
                                     onConfirm: { value in
                                         pickedNTRP = value
                                         pickedNTRPSource = "usta_official"
                                         step = 14
                                     },
                                     onBack: { step = 11 })
            case 13: NTRPDescriptionsStep(total: adultTotal, subjectName: subjectName,
                                          onPicked: { value in
                                              pickedNTRP = value
                                              pickedNTRPSource = "self_rated"
                                              step = 14
                                          },
                                          onBack: { step = 11 })
            // Adult final summary - visualization of all NTRP buckets with
            // "you are here" highlight. Mirrors the junior TierResultStep
            // (case 9) so adults end on the same kind of confirmation screen
            // before profile setup.
            case 14:
                if let n = pickedNTRP, let src = pickedNTRPSource, let g = adultGender {
                    AdultNTRPResultStep(pickedNTRP: n, gender: g) {
                        finishAdult(ntrp: n, source: src, gender: g)
                    }
                    .overlay(alignment: .topLeading) {
                        BackChevron {
                            // Send them back to whichever picker they came from.
                            step = (src == "usta_official") ? 12 : 13
                        }
                        .padding(.leading, 16)
                        .padding(.top, 8)
                    }
                } else {
                    // Defensive fallback - should never happen. Route to the
                    // step that can actually supply the missing value: gender
                    // (step 10) takes priority, otherwise the rating picker.
                    Color.clear.onAppear { step = (adultGender == nil) ? 10 : 11 }
                }
            default: EmptyView()
        }
    }

    private var parsedUTR: Double? {
        Double(utrText.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// `gender` is passed in rather than read off `adultGender` so the
    /// non-nil unwrap happens once, at the call site in case 14.
    private func finishAdult(ntrp: Double, source: String, gender: String) {
        let vRating = NTRP.startingRating(forNTRP: ntrp)
        clearDraft()
        onComplete(nil, vRating, gender, dateOfBirth, nil, nil, ntrp, source)
    }
}

// MARK: - Subject copy (kid setup)
//
// Kat 07/28: "the language between Member 3 of 3 as the progress and the
// questions... 'how much... do YOU' is inconsistent/confusing."
//
// The DOB step had personalised its title since May; nothing else did. So the
// flow kept changing who it was addressing -- a header saying MEMBER 3 OF 3
// above a question asking the parent about their own tennis. These helpers
// give every step the same two forms, and each step picks the one its
// sentence needs.
//
// `subjectName` is nil on the solo path, which is what keeps the second
// person for everyone signing themselves up.
enum SubjectCopy {

    /// "you" → "Alexis"
    static func subject(_ name: String?) -> String {
        let n = trimmed(name)
        return n.isEmpty ? "you" : n
    }

    /// "your" → "Alexis's".
    ///
    /// Chicago keeps the extra s on a name that already ends in one, so
    /// "Alexis's" rather than "Alexis'" -- which matters more here than it
    /// sounds, since tennis rosters are full of them.
    static func possessive(_ name: String?) -> String {
        let n = trimmed(name)
        return n.isEmpty ? "your" : "\(n)'s"
    }

    /// True when we're talking ABOUT someone rather than TO them. Steps use
    /// this where the whole sentence changes shape, not just a pronoun.
    static func isThirdPerson(_ name: String?) -> Bool { !trimmed(name).isEmpty }

    private static func trimmed(_ name: String?) -> String {
        (name ?? "").trimmingCharacters(in: .whitespaces)
    }
}

extension String {
    /// Uppercases only the first character, leaving the rest alone -- so
    /// "your" becomes "Your" while "Alexis's" stays "Alexis's". `.capitalized`
    /// would turn that into "Alexis'S".
    var capitalizedFirst: String {
        guard let f = first else { return self }
        return f.uppercased() + dropFirst()
    }
}

// MARK: - Age helpers

/// Years between `dob` and now. Floor of full years.
func ageInYears(from dob: Date, asOf now: Date = Date()) -> Int {
    Calendar.current.dateComponents([.year], from: dob, to: now).year ?? 0
}

/// True if `dob` indicates the player is under 18 - drives the
/// parent-guardian-name-required gating in ProfileSetupView.
func isMinor(dob: Date) -> Bool { ageInYears(from: dob) < 18 }

/// USTA-style yellow-ball age bucket. 18U absorbs anyone 18+ since adult
/// open play sits on the same ladder as the top junior bucket for now.
func yellowAgeGroup(forDOB dob: Date) -> String {
    let age = ageInYears(from: dob)
    if age < 12 { return "12U" }
    if age < 14 { return "14U" }
    if age < 16 { return "16U" }
    return "18U"
}

// MARK: - Step 0: Welcome

private struct WelcomeStep: View {
    var onNext: () -> Void

    var body: some View {
        VStack(spacing: 32) {
            Spacer()

            VStack(spacing: 16) {
                // V logo
                Image("VLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 180, height: 180)

                Text("Welcome to\nVolee")
                    .font(.voleeWordmark(size: 38))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.text)

                Text("Answer a few quick questions and we'll\nplace you in your Volee Tier.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.text.opacity(0.9))
                    .multilineTextAlignment(.center)
            }

            Spacer()

            NextButton(label: "Get Started", action: onNext)
                .padding(.horizontal, 32)
                .padding(.bottom, 48)
        }
        .padding()
    }
}

// MARK: - Step 1: Ball Type

private struct BallTypeStep: View {
    let total: Int
    var subjectName: String? = nil

    private var title: String {
        SubjectCopy.isThirdPerson(subjectName)
            ? "What ball does \(SubjectCopy.subject(subjectName)) currently play with?"
            : "What ball do you currently play with?"
    }
    @Binding var selection: BallType
    var onNext: () -> Void
    var onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 2, total: total, title: title, onBack: onBack)

            Spacer()

            VStack(spacing: 14) {
                ForEach(BallType.allCases, id: \.self) { ball in
                    BallCard(ball: ball, isSelected: selection == ball) {
                        selection = ball
                    }
                }
            }
            .padding(.horizontal)

            // Tara 2026-05-22: pick carefully — ladder is locked
            // until season-end. Same expectation-setting as the
            // adult NTRP screen.
            HStack(spacing: 6) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.sub)
                Text("\(SubjectCopy.possessive(subjectName).capitalizedFirst) ladder can't change until next season.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.sub)
            }
            .padding(.top, 8)
            .padding(.horizontal)

            Spacer()

            NextButton(action: onNext)
                .padding(.horizontal)
                .padding(.bottom, 40)
        }
    }
}

private struct BallCard: View {
    let ball: BallType
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 16) {
                // Tennis ball icon
                Image(systemName: "tennisball.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(ball.color)
                    .frame(width: 36, height: 36)
                    .shadow(color: ball.color.opacity(0.4), radius: 4, y: 2)

                VStack(alignment: .leading, spacing: 4) {
                    Text("\(ball.rawValue) Ball")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(isSelected ? .white : Theme.text)
                    Text(ball.subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(isSelected ? .white.opacity(0.9) : Theme.sub)
                }

                Spacer()

                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.white)
                    .opacity(isSelected ? 1 : 0)
            }
            .padding(16)
            .background(isSelected ? ball.color : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isSelected ? ball.color : Theme.gold.opacity(0.4), lineWidth: isSelected ? 0 : 1)
            )
        }
        .buttonStyle(.haptic)
        .animation(.spring(duration: 0.25), value: isSelected)
    }
}

// MARK: - Step 2: Age

private struct AgeStep: View {
    var subjectName: String? = nil
    @Binding var selection: AgeRange
    var onNext: () -> Void
    var onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 2, total: 6, title: "What's \(SubjectCopy.possessive(subjectName)) age range?", onBack: onBack)

            Spacer()

            VStack(spacing: 14) {
                ForEach(AgeRange.allCases, id: \.self) { age in
                    AgeCard(age: age, isSelected: selection == age) {
                        selection = age
                    }
                }
            }
            .padding(.horizontal)

            Spacer()

            NextButton(action: onNext)
                .padding(.horizontal)
                .padding(.bottom, 40)
        }
    }
}

private struct AgeCard: View {
    let age: AgeRange
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 16) {
                Image(systemName: age.icon)
                    .font(.system(size: 24))
                    .foregroundStyle(isSelected ? .white : Theme.purple)
                    .frame(width: 36)

                Text(age.rawValue)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isSelected ? .white : Theme.text)

                Spacer()

                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.white)
                    .opacity(isSelected ? 1 : 0)
            }
            .padding(16)
            .background(isSelected ? Theme.purple : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isSelected ? Theme.purple : Theme.gold.opacity(0.4), lineWidth: isSelected ? 0 : 1)
            )
        }
        .buttonStyle(.haptic)
        .animation(.spring(duration: 0.25), value: isSelected)
    }
}

// MARK: - Step 3: Play Intent

private struct PlayIntentStep: View {
    let total: Int
    var subjectName: String? = nil
    @Binding var selection: PlayIntent
    var onNext: () -> Void
    var onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 3, total: total, title: "What is \(SubjectCopy.possessive(subjectName)) primary goal on Volee?", onBack: onBack)

            Spacer()

            VStack(spacing: 14) {
                ForEach(PlayIntent.allCases, id: \.self) { intent in
                    IntentCard(intent: intent, isSelected: selection == intent) {
                        selection = intent
                    }
                }
            }
            .padding(.horizontal)

            Spacer()

            NextButton(action: onNext)
                .padding(.horizontal)
                .padding(.bottom, 40)
        }
    }
}

private struct IntentCard: View {
    let intent: PlayIntent
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 16) {
                Image(systemName: intent.icon)
                    .font(.system(size: 28))
                    .foregroundStyle(isSelected ? .white : Theme.purple)
                    .frame(width: 44)

                VStack(alignment: .leading, spacing: 4) {
                    Text(intent.rawValue)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(isSelected ? .white : Theme.text)
                    Text(intent.detail)
                        .font(.system(size: 13))
                        .foregroundStyle(isSelected ? .white.opacity(0.9) : Theme.text.opacity(0.82))
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.white)
                    .opacity(isSelected ? 1 : 0)
            }
            .padding(16)
            .background(isSelected ? Theme.purple : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isSelected ? Theme.purple : Theme.gold.opacity(0.4), lineWidth: isSelected ? 0 : 1)
            )
        }
        .buttonStyle(.haptic)
        .animation(.spring(duration: 0.25), value: isSelected)
    }
}

// MARK: - Step 4: Years Playing

private struct YearsStep: View {
    let total: Int
    var subjectName: String? = nil
    @Binding var years: Int
    var onNext: () -> Void
    var onBack: () -> Void

    var label: String { years >= 10 ? "10+ years" : years == 1 ? "1 year" : "\(years) years" }

    private var title: String {
        SubjectCopy.isThirdPerson(subjectName)
            ? "How many years has \(SubjectCopy.subject(subjectName)) been playing consistently?"
            : "How many years have you been playing consistently?"
    }

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 4, total: total, title: title, onBack: onBack)

            Spacer()

            VStack(spacing: 8) {
                Text(label)
                    .font(.system(size: 42, weight: .bold))
                    .foregroundStyle(Theme.purple)
                    .contentTransition(.numericText())
                    .animation(.spring(duration: 0.25), value: years)

                Slider(value: Binding(
                    get: { Double(years) },
                    set: { years = Int($0) }
                ), in: 0...10, step: 1)
                .tint(Theme.purple)
                .padding(.horizontal, 4)

                HStack {
                    Text("0")
                    Spacer()
                    Text("10+")
                }
                .font(.caption)
                .foregroundStyle(Theme.text.opacity(0.8))
            }
            .padding()
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal)

            Spacer()

            NextButton(action: onNext)
                .padding(.horizontal)
                .padding(.bottom, 40)
        }
    }
}

// MARK: - Step 5: Tournament Frequency

private struct TournamentStep: View {
    let total: Int
    var subjectName: String? = nil

    private var title: String {
        SubjectCopy.isThirdPerson(subjectName)
            ? "How often does \(SubjectCopy.subject(subjectName)) play organized, competitive matches?"
            : "How often do you play organized, competitive matches?"
    }
    @Binding var selection: TournamentFrequency
    var onNext: () -> Void
    var onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 5, total: total, title: title, onBack: onBack)

            Spacer()

            VStack(spacing: 14) {
                ForEach(TournamentFrequency.allCases, id: \.self) { freq in
                    FrequencyCard(freq: freq, isSelected: selection == freq) {
                        selection = freq
                    }
                }

                Text("Tournaments, school matches, ladder play, etc.")
                    .font(.caption)
                    .foregroundStyle(Theme.text.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            .padding(.horizontal)

            Spacer()

            NextButton(action: onNext)
                .padding(.horizontal)
                .padding(.bottom, 40)
        }
    }
}

private struct FrequencyCard: View {
    let freq: TournamentFrequency
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack {
                Text(freq.rawValue)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isSelected ? .white : Theme.text)
                Spacer()
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.white)
                    .opacity(isSelected ? 1 : 0)
            }
            .padding(16)
            .background(isSelected ? Theme.gold : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isSelected ? Theme.gold : Theme.gold.opacity(0.4), lineWidth: isSelected ? 0 : 1)
            )
        }
        .buttonStyle(.haptic)
        .animation(.spring(duration: 0.25), value: isSelected)
    }
}

// MARK: - Step 5: Match Experience

private struct MatchExperienceStep: View {
    let total: Int
    var subjectName: String? = nil

    private var title: String {
        SubjectCopy.isThirdPerson(subjectName)
            ? "How much match experience does \(SubjectCopy.subject(subjectName)) have?"
            : "How much match experience do you have?"
    }
    @Binding var selection: MatchExperience
    var onNext: () -> Void
    var onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 6, total: total, title: title, onBack: onBack)

            Spacer()

            VStack(spacing: 14) {
                ForEach(MatchExperience.allCases, id: \.self) { exp in
                    MatchExperienceCard(exp: exp, isSelected: selection == exp) {
                        selection = exp
                    }
                }

                Text("This helps us set \(SubjectCopy.possessive(subjectName)) starting position on the ladder. It adjusts with every match.")
                    .font(.caption)
                    .foregroundStyle(Theme.text.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            .padding(.horizontal)

            Spacer()

            NextButton(action: onNext)
                .padding(.horizontal)
                .padding(.bottom, 40)
        }
    }
}

private struct MatchExperienceCard: View {
    let exp: MatchExperience
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 16) {
                Image(systemName: exp.icon)
                    .font(.system(size: 24))
                    .foregroundStyle(isSelected ? .white : Theme.purple)
                    .frame(width: 36)

                VStack(alignment: .leading, spacing: 4) {
                    Text(exp.rawValue)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(isSelected ? .white : Theme.text)
                    Text(exp.detail)
                        .font(.system(size: 13))
                        .foregroundStyle(isSelected ? .white.opacity(0.9) : Theme.text.opacity(0.82))
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.white)
                    .opacity(isSelected ? 1 : 0)
            }
            .padding(16)
            .background(isSelected ? Theme.purple : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isSelected ? Theme.purple : Theme.gold.opacity(0.4), lineWidth: isSelected ? 0 : 1)
            )
        }
        .buttonStyle(.haptic)
        .animation(.spring(duration: 0.25), value: isSelected)
    }
}

// MARK: - Step: Date of Birth
//
// Inserted between ball type and play intent so we have age in hand before
// any ladder placement. Drives:
//   1. parent-guardian-name-required gating in ProfileSetupView
//   2. yellow-ball age-group bucket (12U/14U/16U/18U) for T5/T6 players
//
// Uses a wheel picker bound to a separate "confirmed" flag so the user has
// to actually touch the dial before Continue enables - otherwise we'd
// silently accept the default 14-years-ago seed.

private struct DOBStep: View {
    let total: Int
    /// Optional name of the subject - swaps the title from "When were
    /// you born?" to "When was [Alex] born?" so a parent setting up a
    /// kid sees whose DOB they're entering.
    let subjectName: String?
    /// True when the subject of this DOB step MUST be 18+ (e.g. the
    /// paying parent on a family plan). When true and the picked date
    /// puts the subject under 18, Continue stays disabled and a small
    /// "must be 18+" callout appears under the picker.
    let requireAdult: Bool
    /// True when the subject must be UNDER 18 — they're being added as a
    /// member of someone else's family. See OnboardingView.requireMinor.
    let requireMinor: Bool
    @Binding var dob: Date
    @Binding var confirmed: Bool
    var onNext: () -> Void
    var onBack: () -> Void

    // Date-range bounds removed 2026-05-16 (Tara) so the wheel doesn't
    // grey out / "white out" any rows. Picker accepts any date past or
    // future. Downstream age-derived logic (Profile.isAdult, yellow age
    // group, etc.) still computes correctly for any real birth date the
    // user actually enters - the freedom here is just visual / picker
    // ergonomics, not a green light to ship matches for unborn users.

    /// True when this step requires 18+ AND the selected DOB is under
    /// 18. Drives the Continue-disabled state + the inline error
    /// callout (the parent of a family plan must be an adult).
    private var subjectIsTooYoung: Bool {
        requireAdult && ageInYears(from: dob) < 18
    }

    /// The other end of the same rule: a family MEMBER can't be an adult.
    /// Someone who's 18 gets their own account rather than a seat under a
    /// parent — they're legally able to agree to the terms themselves, and a
    /// subordinate seat would leave an adult's data under someone else's
    /// control.
    private var subjectIsTooOld: Bool {
        requireMinor && ageInYears(from: dob) >= 18
    }

    /// The youngest age Volee will place on a ladder.
    ///
    /// Tara removed the picker's date range on 2026-05-16 so the wheel
    /// stops greying out rows -- which also removed the only thing that
    /// had been stopping a newborn's birth date. Kat 07/28 registered a
    /// one-year-old and got them a tier and a ladder record.
    ///
    /// Validating instead of re-bounding the wheel keeps both halves:
    /// the wheel still spins freely (Tara's complaint), and Continue
    /// refuses (Kat's). 5 is the bottom of red-ball tennis; the youngest
    /// bracket Volee actually runs is U12.
    /// Kat + Thomas 2026-09-15: 7. ("Could be convinced of 6.")
    static let minimumAge = 7

    /// Also catches a birth date in the future, which reads as a negative
    /// age and is refused by the same rule.
    private var subjectIsUnderMinimumAge: Bool {
        ageInYears(from: dob) < Self.minimumAge
    }

    private var tooYoungToPlayMessage: String {
        let n = (subjectName ?? "").trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else {
            return "You need to be at least \(Self.minimumAge) to play on Volee."
        }
        return "\(n) needs to be at least \(Self.minimumAge) to play on Volee. Come back in a few seasons."
    }

    /// The too-old message, in the right person.
    ///
    /// Two call sites reach this and they're addressing different people: a
    /// parent setting up a named kid ("Looks like Alex is 18…"), and a kid
    /// added earlier now onboarding on their own device, where there IS no
    /// name and "they" would be talking about the reader in the third person.
    private var tooOldMessage: String {
        let n = (subjectName ?? "").trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else {
            return "Looks like you're 18 — you'll need your own account rather than a spot on a family plan. Ask the account owner to remove you and sign up separately."
        }
        return "Looks like \(n) is 18 — they'll need to create their own account. Family members have to be under 18."
    }

    private var title: String {
        if let name = subjectName, !name.trimmingCharacters(in: .whitespaces).isEmpty {
            return "When was \(name) born?"
        }
        return "When were you born?"
    }

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 1, total: total, title: title, onBack: onBack)

            Spacer()

            VStack(spacing: 14) {
                DatePicker(
                    "Date of birth",
                    selection: Binding(
                        get: { dob },
                        set: { dob = $0; confirmed = true }
                    ),
                    displayedComponents: .date
                )
                .datePickerStyle(.wheel)
                .labelsHidden()
                .tint(Theme.purple)
                .padding()
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
                )

                VStack(spacing: 4) {
                    HStack(alignment: .top, spacing: 6) {
                        Text("Under 18")
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.purple)
                        Text("→ U12, U14, etc. We'll ask for a parent or guardian.")
                            .foregroundStyle(Theme.text.opacity(0.8))
                    }
                    HStack(alignment: .top, spacing: 6) {
                        Text("18+")
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.purple)
                        Text("→ USTA NTRP leagues (2.0 – 5.0+).")
                            .foregroundStyle(Theme.text.opacity(0.8))
                    }
                }
                .font(.caption)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)

                // Family-plan parent age gate (Tara 2026-05-16). Only
                // renders when requireAdult is true AND the picked DOB
                // is under 18 - solo Individual signups never see this.
                if subjectIsTooYoung {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.terracotta)
                        Text("The family plan owner must be 18 or older. A parent or guardian should set up the account.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.terracotta.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Theme.terracotta.opacity(0.4), lineWidth: 1)
                    )
                    .padding(.horizontal, 8)
                }

                // The floor, which applies on every path -- solo signup and
                // family member alike. Nobody is too young to be somebody's
                // kid; they're too young to be on a ladder.
                if subjectIsUnderMinimumAge {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.terracotta)
                        Text(tooYoungToPlayMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.terracotta.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Theme.terracotta.opacity(0.4), lineWidth: 1)
                    )
                    .padding(.horizontal, 8)
                    .accessibilityIdentifier("onboarding_below_minimum_age")
                }

                // The mirror case: someone being added to a family who turns
                // out to be an adult.
                if subjectIsTooOld {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.terracotta)
                        Text(tooOldMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.terracotta.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Theme.terracotta.opacity(0.4), lineWidth: 1)
                    )
                    .padding(.horizontal, 8)
                    .accessibilityIdentifier("onboarding_member_too_old")
                }
            }
            .padding(.horizontal)

            Spacer()

            // Disable Continue when not confirmed, when this is the family-plan
            // parent and they entered a junior DOB, or when a family MEMBER
            // turns out to be an adult.
            let canContinue = confirmed
                && !subjectIsTooYoung
                && !subjectIsTooOld
                && !subjectIsUnderMinimumAge
            NextButton(action: onNext)
                .padding(.horizontal)
                .padding(.bottom, 40)
                .disabled(!canContinue)
                .opacity(canContinue ? 1.0 : 0.5)
        }
    }
}

// MARK: - Step: UTR (Yellow ball only)
//
// Replaces the L/M/H "match experience" question for yellow-ball players.
// The user said: "the higher their UTR is, the higher they start on the
// ladder - you don't get the selector to determine placement like low/
// med/high." So for yellow we collect UTR here and let TierResultStep
// translate it into a within-tier rating fraction.
//
// UTR is *optional* - if blank, we fall back to mid-tier placement so the
// player can still complete onboarding. They can always set it later in
// Edit Profile.

private struct UTRStep: View {
    let total: Int
    var subjectName: String? = nil
    @Binding var utrText: String
    var onNext: () -> Void
    var onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 6, total: total, title: "What's \(SubjectCopy.possessive(subjectName)) UTR?", onBack: onBack)

            Spacer()

            VStack(spacing: 18) {
                HStack(spacing: 10) {
                    TextField("e.g. 6.5", text: $utrText)
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(Theme.purple)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.center)
                        .padding(.vertical, 22)
                        .padding(.horizontal, 16)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
                        )
                }
                .padding(.horizontal)

                Text("\(SubjectCopy.possessive(subjectName).capitalizedFirst) UTR sets the starting position on the ladder. Higher UTR = higher start. Leave blank if there isn't one - it can be added later.")
                    .font(.caption)
                    .foregroundStyle(Theme.text.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }

            Spacer()

            NextButton(action: onNext)
                .padding(.horizontal)
                .padding(.bottom, 40)
        }
    }
}

// MARK: - Step 6: Gender (Boys / Girls ladder)

private struct GenderStep: View {
    let total: Int
    var subjectName: String? = nil
    /// Optional and starts nil — the user must pick before Continue enables.
    @Binding var selection: String?
    var onNext: () -> Void
    var onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(
                step: total,
                total: total,
                title: SubjectCopy.isThirdPerson(subjectName)
                    ? "Which ladder does \(SubjectCopy.subject(subjectName)) play in?"
                    : "Which ladder do you play in?",
                onBack: onBack
            )

            Spacer()

            VStack(spacing: 14) {
                ForEach(["Boys", "Girls"], id: \.self) { option in
                    GenderCard(label: option, icon: option == "Boys" ? "figure.tennis" : "figure.tennis",
                               isSelected: selection == option) {
                        selection = option
                    }
                }

                Text("This helps us match \(SubjectCopy.subject(subjectName)) with players in the right ladder.")
                    .font(.caption)
                    .foregroundStyle(Theme.text.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            .padding(.horizontal)

            Spacer()

            NextButton(isEnabled: selection != nil, action: onNext)
                .padding(.horizontal)
                .padding(.bottom, 40)
        }
    }
}

private struct GenderCard: View {
    let label: String
    let icon: String
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 16) {
                Text("\(label) Ladder")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isSelected ? .white : Theme.text)

                Spacer()

                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.white)
                    .opacity(isSelected ? 1 : 0)
            }
            .padding(16)
            .background(isSelected ? Theme.purple : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isSelected ? Theme.purple : Theme.gold.opacity(0.4), lineWidth: isSelected ? 0 : 1)
            )
        }
        .buttonStyle(.haptic)
        .animation(.spring(duration: 0.25), value: isSelected)
    }
}

// MARK: - Step 6: Tier Result

private struct TierResultStep: View {
    let result: TierResult
    let yearsPlaying: Int
    let matchExperience: MatchExperience
    /// Yellow players' starting position is set by UTR rather than match
    /// experience. Nil for non-yellow paths (and yellow players who skipped
    /// the optional UTR field - they fall through to mid-tier).
    let utr: Double?
    let isYellow: Bool
    /// Kat 07/28 (#06): the result screen was the last step still saying
    /// "you" to a parent setting up their kid. Nil on the solo path.
    var subjectName: String? = nil
    var onContinue: (Int) -> Void

    /// Orange Recreational (T1) auto-places by years of experience instead of match experience
    private var isOrangeRec: Bool { result.tier == 1 }

    private struct TierEntry {
        let tier: Int
        let name: String
        let ball: String       // emoji
        let description: String
        let color: Color
    }

    // 2026-05-18 (Tara): collapsed 6 tier rows -> 3 ball-color rows.
    // The `tier` field stores the LOWEST internal tier number that maps to
    // this color (Orange=1, Green=3, Yellow=5). We use it for highlight
    // matching via colorBucket(_:) below; the schema still tracks tiers
    // 1-6 underneath so we can restore the 6-row picker by reverting this
    // file.
    private let allTiers: [TierEntry] = [
        TierEntry(tier: 1, name: "Orange", ball: "🟠", description: "Beginner ball - recommended under age 10",     color: Color(red: 166/255, green:  80/255, blue:  45/255)),
        TierEntry(tier: 3, name: "Green",  ball: "🟢", description: "Intermediate ball - recommended ages 10-12",    color: Color(red: 122/255, green: 140/255, blue:  90/255)),
        TierEntry(tier: 5, name: "Yellow", ball: "🎾", description: "Standard ball - all advanced play", color: Color(red: 161/255, green: 106/255, blue:  46/255)),
    ]

    /// Map any internal tier 1-6 to the 3-row color bucket above.
    /// 1,2 -> 1 (Orange); 3,4 -> 3 (Green); 5,6 -> 5 (Yellow).
    private func colorBucket(_ tier: Int) -> Int {
        switch tier {
        case 5, 6: return 5
        case 3, 4: return 3
        default:   return 1
        }
    }

    private var finalRating: Int {
        let base = Double((result.tier - 1) * 100 + 100)
        if isYellow {
            // Yellow placement: UTR drives within-tier position. Mapping
            // UTR 3 → bottom of tier, UTR 16 → top of tier. Players who
            // skip the optional UTR field land mid-tier.
            if let utr {
                let fraction = max(0.0, min(1.0, (utr - 3.0) / 13.0))
                return Int(base + 99.0 * fraction)
            }
            return Int(base + 99.0 * 0.50)
        }
        if isOrangeRec {
            // Auto-place by years: 0-1 → low, 2-3 → mid, 4+ → high
            let fraction: Double = yearsPlaying <= 1 ? 0.15 : yearsPlaying <= 3 ? 0.50 : 0.85
            return Int(base + 99.0 * fraction)
        }
        return Int(base + 99.0 * matchExperience.ratingFraction)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 8)

                // Header
                VStack(spacing: 6) {
                    Text("Volee Tiers")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(Theme.text)

                    Text(SubjectCopy.isThirdPerson(subjectName)
                         ? "Based on \(SubjectCopy.possessive(subjectName)) answers, here's where \(SubjectCopy.subject(subjectName)) fits."
                         : "Based on your answers, here's where you fit.")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.sub)
                        .multilineTextAlignment(.center)
                }

                // Visual tier bar - 3 ball-color rows
                VStack(spacing: 0) {
                    ForEach(allTiers, id: \.tier) { entry in
                        let isMe = entry.tier == colorBucket(result.tier)
                        HStack(spacing: 12) {
                            // Color bar on left edge
                            RoundedRectangle(cornerRadius: 2)
                                .fill(entry.color)
                                .frame(width: 4)

                            Text(entry.ball)
                                .font(.system(size: 20))
                                .frame(width: 28)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.name)
                                    .font(.system(size: 14, weight: isMe ? .bold : .medium))
                                    .foregroundStyle(isMe ? entry.color : Theme.text)
                                Text(entry.description)
                                    .font(.system(size: 11))
                                    .foregroundStyle(isMe ? entry.color.opacity(0.8) : Theme.sub)
                            }

                            Spacer()

                            if isMe {
                                // First name only: the pill is 10-pt and a
                                // full name would push the tier label off.
                                Text(SubjectCopy.isThirdPerson(subjectName)
                                     ? (SubjectCopy.subject(subjectName).split(separator: " ").first.map(String.init) ?? "YOU").uppercased()
                                     : "YOU")
                                    .font(.system(size: 10, weight: .heavy))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .lineLimit(1)
                                    .background(entry.color)
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(isMe ? entry.color.opacity(0.10) : Color.clear)

                        if entry.tier < 5 {   // last visible row is tier=5 (Yellow)
                            Divider().padding(.leading, 56)
                        }
                    }
                }
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
                )

                // "You are here" callout
                VStack(spacing: 4) {
                    Text(SubjectCopy.isThirdPerson(subjectName)
                         ? "\(SubjectCopy.subject(subjectName)) is here"
                         : "You are here")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                        .tracking(0.8)
                        .textCase(.uppercase)

                    // Show the ball-color label, not the legacy 6-name string.
                    Text(ProfileRepository.tierName(for: result.tier))
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(result.ball.color)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(result.ball.color.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(result.ball.color.opacity(0.3), lineWidth: 1)
                )

                // Matchup eligibility callout
                HStack(spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(Theme.purple)
                        .font(.system(size: 16))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(SubjectCopy.isThirdPerson(subjectName)
                             ? "Who can \(SubjectCopy.subject(subjectName)) challenge?"
                             : "Who can you challenge?")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Theme.text)
                        Text(SubjectCopy.isThirdPerson(subjectName)
                             ? "Any player in \(SubjectCopy.possessive(subjectName)) age group/ladder. To challenge outside of that, \(SubjectCopy.subject(subjectName)) must send them a friend request first."
                             : "Any player in your age group/ladder. To challenge outside of that, you must send them a friend request first.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .background(Theme.purple.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 12))

                // CTA
                NextButton(label: "Looks good · Set up my profile") {
                    onContinue(finalRating)
                }
                .padding(.bottom, 32)
            }
            .padding()
        }
    }
}

// MARK: - Step 7: Ladder Orientation

private struct LadderOrientationStep: View {
    let result: TierResult
    var onContinue: () -> Void

    private struct LadderEntry {
        let emoji: String
        let name: String
        let who: String
        let color: Color
        let isUser: Bool
    }

    // 2026-05-18 (Tara): collapsed 6 ladders -> 3 ball-color ladders.
    // `isCompetitive` is no longer surfaced - we just pick the row that
    // matches the player's ball. Internal tier 1-6 still drives where
    // they actually land on the ladder.
    private var allLadders: [LadderEntry] {
        return [
            LadderEntry(emoji: "🟠", name: "Orange",  who: "Beginner ball - recommended ages under 10",   color: Color(red: 166/255, green:  80/255, blue:  45/255), isUser: result.ball == .orange),
            LadderEntry(emoji: "🟢", name: "Green",   who: "Intermediate ball - recommended ages 10-12", color: Color(red: 122/255, green: 140/255, blue:  90/255), isUser: result.ball == .green),
            LadderEntry(emoji: "🎾", name: "Yellow",  who: "Standard ball - all advanced play",   color: Color(red: 161/255, green: 106/255, blue:  46/255), isUser: result.ball == .yellow),
        ]
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                Spacer(minLength: 12)

                // Header
                VStack(spacing: 8) {
                    Image(systemName: "list.number")
                        .font(.system(size: 44))
                        .foregroundStyle(Theme.gold)

                    Text("Your Ladder")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .multilineTextAlignment(.center)

                    Text("Volee has three ball-color ladders. Here's where you fit in.")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.text.opacity(0.80))
                        .multilineTextAlignment(.center)
                }

                // 6 Ladders grid
                VStack(spacing: 8) {
                    ForEach(allLadders, id: \.name) { ladder in
                        let isMe = ladder.isUser
                        HStack(spacing: 14) {
                            Text(ladder.emoji)
                                .font(.system(size: 22))
                                .frame(width: 36)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(ladder.name)
                                    .font(.system(size: 15, weight: isMe ? .bold : .semibold))
                                    .foregroundStyle(isMe ? ladder.color : Theme.text)
                                Text(ladder.who)
                                    .font(.system(size: 12))
                                    .foregroundStyle(isMe ? ladder.color.opacity(0.8) : Theme.sub)
                            }

                            Spacer()

                            if isMe {
                                Text("YOU")
                                    .font(.system(size: 10, weight: .heavy))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(ladder.color)
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(12)
                        .background(isMe ? ladder.color.opacity(0.12) : Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(isMe ? ladder.color.opacity(0.5) : Theme.gold.opacity(0.25), lineWidth: isMe ? 2 : 1)
                        )
                    }
                }
                .padding(.horizontal)

                // How it works
                VStack(spacing: 10) {
                    OrientationCard(
                        icon: "chart.line.uptrend.xyaxis",
                        title: "Your Ranking",
                        detail: "Your ranking moves up when you win and down when you lose. Challenge players in your city to climb the ladder."
                    )
                    OrientationCard(
                        icon: "mappin.circle.fill",
                        title: "City Rankings",
                        detail: "Your home city is where ranked matches count. You can browse other cities and challenge players there too - those matches are unranked, great for travel."
                    )
                    OrientationCard(
                        icon: "calendar.badge.clock",
                        title: "Seasons",
                        detail: "Ladders run in 4-month seasons. Rankings reset at the end. Your next starting point is based on where you finished."
                    )
                }
                .padding(.horizontal)

                // CTA
                NextButton(label: "Let's Go!") {
                    onContinue()
                }
                .padding(.horizontal)
                .padding(.bottom, 32)
            }
            .padding()
        }
        .background(Theme.bgGradient.ignoresSafeArea())
    }
}

private struct OrientationCard: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 22))
                .foregroundStyle(Theme.purple)
                .frame(width: 36, height: 36)
                .background(Theme.purple.opacity(0.10))
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(detail)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.text.opacity(0.88))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
        )
    }
}

// MARK: - Adult Step 1 of 4: Mens / Womens

private struct AdultGenderStep: View {
    let total: Int
    var subjectName: String? = nil

    private var title: String {
        SubjectCopy.isThirdPerson(subjectName)
            ? "Which ladder does \(SubjectCopy.subject(subjectName)) play in?"
            : "Which ladder do you play in?"
    }
    /// Optional and starts nil — the user must pick before Continue enables.
    @Binding var selection: String?
    var onNext: () -> Void
    var onBack: () -> Void

    private let options: [String] = ["Mens", "Womens"]

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 2, total: total, title: title, onBack: onBack)

            Spacer()

            VStack(spacing: 14) {
                ForEach(options, id: \.self) { option in
                    Button {
                        selection = option
                    } label: {
                        HStack(spacing: 16) {
                            Text("\(option) Ladder")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(selection == option ? .white : Theme.text)
                            Spacer()
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(.white)
                                .opacity(selection == option ? 1 : 0)
                        }
                        .padding(16)
                        .background(selection == option ? Theme.purple : Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(selection == option ? Theme.purple : Theme.gold.opacity(0.4),
                                        lineWidth: selection == option ? 0 : 1)
                        )
                    }
                    .buttonStyle(.haptic)
                    .animation(.spring(duration: 0.25), value: selection)
                }

                Text("Adult ladders are separate from junior ladders. Any 18+ player can challenge any other 18+ player.")
                    .font(.caption)
                    .foregroundStyle(Theme.text.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            .padding(.horizontal)

            Spacer()

            NextButton(isEnabled: selection != nil, action: onNext)
                .padding(.horizontal)
                .padding(.bottom, 40)
        }
    }
}

// MARK: - Adult Step 2 of 4: Pick rating source (3 options)
//
// Order intentionally locked: existing rating → free self-rate → paid USTA
// rating last. The two free paths sit on top so the flow doesn't look like
// it's pushing the $44 option.

private struct NTRPSourceStep: View {
    let total: Int
    var subjectName: String? = nil

    /// "rate yourself" has no clean third-person form ("rate themselves"
    /// reads as the kid doing it), so the sentence changes shape rather
    /// than swapping a word.
    private var title: String {
        SubjectCopy.isThirdPerson(subjectName)
            ? "How should \(SubjectCopy.subject(subjectName)) be rated?"
            : "How do you want to rate yourself?"
    }
    var onPickedOfficial: () -> Void
    var onPickedSelfRate: () -> Void
    var onPickedUnrated: () -> Void = {}
    var onBack: () -> Void

    /// Lands on the USTA membership page. Users who tap "get an official
    /// rating" need to join USTA first; we let them navigate from there.
    private let ustaURL = URL(string: "https://www.usta.com/en/home/membership/all-plans.html")!

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 3, total: total, title: title, onBack: onBack)

            ScrollView {
                VStack(spacing: 14) {
                    // 1) Already have a USTA rating
                    SourceCard(
                        icon: "checkmark.seal.fill",
                        tint: Theme.purple,
                        title: "I have a USTA rating",
                        subtitle: "Enter your existing NTRP (2.0–5.0+).",
                        bullets: []
                    ) { onPickedOfficial() }

                    // 2) Self-rate (free) - second so the cheap path is right under "I already have one".
                    SourceCard(
                        icon: "person.fill.questionmark",
                        // sage: the free, positive path. Was teal, which now
                        // belongs to doubles (Theme.doubles).
                        tint: Theme.sage,
                        title: "Self-rate",
                        subtitle: nil,
                        bullets: [
                            "Self-rate your ability and get an unofficial USTA rating",
                            "Free",
                            "For use in the app",
                            "Can't play in official USTA tournaments",
                            "Can become a USTA member later anytime"
                        ]
                    ) { onPickedSelfRate() }

                    // 3) Not sure yet (REQ-E2c). Plays singles from 3.0 and Flex
                    // doubles right away; rates themselves before a doubles team.
                    SourceCard(
                        icon: "questionmark.circle",
                        tint: Theme.sub,
                        title: "Not sure yet",
                        subtitle: "Start playing now and rate yourself later.",
                        bullets: [
                            "You start at 3.0 and your rating adjusts as you play",
                            "Rate yourself before joining a doubles team"
                        ]
                    ) { onPickedUnrated() }

                    // 4) Paid USTA rating - last so we're not steering users into the cost.
                    Link(destination: ustaURL) {
                        SourceCardBody(
                            icon: "arrow.up.forward.app.fill",
                            tint: Theme.gold,
                            title: "Get an official USTA rating",
                            subtitle: nil,
                            bullets: [
                                "Sends you to the website",
                                "Play in USTA sectional events",
                                "Obtain an official NTRP rating",
                                "Costs $44"
                            ]
                        )
                    }
                    .buttonStyle(.haptic)

                    Text("You'll be placed on a ladder with players at your NTRP level.")
                        .font(.caption)
                        .foregroundStyle(Theme.text.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                        .padding(.horizontal)
                }
                .padding(.horizontal)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
        }
    }
}

private struct SourceCard: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String?
    let bullets: [String]
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            SourceCardBody(icon: icon, tint: tint, title: title, subtitle: subtitle, bullets: bullets)
        }
        .buttonStyle(.haptic)
    }
}

private struct SourceCardBody: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String?
    let bullets: [String]

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 24))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .background(tint.opacity(0.10))
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.text.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !bullets.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(bullets, id: \.self) { bullet in
                            HStack(alignment: .top, spacing: 6) {
                                Text("•")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(tint)
                                Text(bullet)
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.text.opacity(0.85))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.top, 2)
                }
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .padding(.top, 14)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
        )
    }
}

// MARK: - Adult Step 3a: Numeric NTRP entry (Option A)

private struct NTRPNumericStep: View {
    let total: Int
    var subjectName: String? = nil
    @Binding var ntrpText: String
    var onConfirm: (Double) -> Void
    var onBack: () -> Void

    private var parsed: Double? {
        Double(ntrpText.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var isValid: Bool {
        parsed.map { NTRP.isValidBucket($0) } ?? false
    }

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 4, total: total, title: "What's \(SubjectCopy.possessive(subjectName)) USTA NTRP?", onBack: onBack)

            Spacer()

            VStack(spacing: 18) {
                TextField("e.g. 3.5", text: $ntrpText)
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(Theme.purple)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 22)
                    .padding(.horizontal, 16)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(isValid || ntrpText.isEmpty
                                    ? Theme.gold.opacity(0.4)
                                    : Color.red.opacity(0.5),
                                    lineWidth: 1)
                    )
                    .padding(.horizontal)
                    // Auto-decimal NTRP entry (Tara 2026-05-22): NTRP values
                    // are always single-digit-dot-single-digit (3.5, 4.0,
                    // etc.), so typing two digits in a row "35" / "40"
                    // is unambiguously "3.5" / "4.0". Insert the decimal
                    // automatically so users don't have to fish for the
                    // dot on the decimal pad.
                    .onChange(of: ntrpText) { _, new in
                        let digitsOnly = new.filter(\.isNumber)
                        // Only rewrite when the user typed pure digits
                        // and we have exactly 2 of them and no existing
                        // dot. "3" stays "3", "3.5" stays "3.5",
                        // "35" → "3.5".
                        if digitsOnly.count == 2 && !new.contains(".") {
                            let first = digitsOnly.first!
                            let rest  = digitsOnly.dropFirst()
                            ntrpText = "\(first).\(rest)"
                        }
                    }

                Text("Must be 2.0–5.0 in 0.5 steps. Pick 5.0 for any rating above 5.0.")
                    .font(.caption)
                    .foregroundStyle(Theme.text.opacity(0.78))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)

                // Tara 2026-05-22: rating is locked until season-end,
                // same as junior ladder. Set expectations up front.
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub)
                    Text("You won't be able to change your rating until next season.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub)
                }
                .padding(.horizontal)
            }

            Spacer()

            NextButton(action: { if let v = parsed, NTRP.isValidBucket(v) { onConfirm(v) } })
                .padding(.horizontal)
                .padding(.bottom, 40)
                .disabled(!isValid)
                .opacity(isValid ? 1.0 : 0.5)
        }
    }
}

// MARK: - Adult Step 3b: Self-rate descriptions wall (Option C)

private struct NTRPDescriptionsStep: View {
    let total: Int
    var subjectName: String? = nil
    var onPicked: (Double) -> Void
    var onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 4, total: total, title: "Pick the one that fits \(SubjectCopy.subject(subjectName)).", onBack: onBack)

            ScrollView {
                VStack(spacing: 12) {
                    ForEach(NTRPDescriptions.selfRate, id: \.value) { entry in
                        Button {
                            onPicked(entry.value)
                        } label: {
                            HStack(alignment: .top, spacing: 14) {
                                Text(entry.label)
                                    .font(.system(size: 22, weight: .bold))
                                    .foregroundStyle(Theme.purple)
                                    .frame(width: 56, alignment: .leading)

                                Text(entry.body)
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.text.opacity(0.88))
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)

                                Spacer(minLength: 0)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.haptic)
                    }

                    // Tara 2026-05-22: rating is locked mid-season.
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.sub)
                        Text("You won't be able to change your rating until next season.")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.sub)
                    }
                    .padding(.top, 6)

                    Text("Self-rated. You can change to a USTA-verified rating later in Settings.")
                        .font(.caption)
                        .foregroundStyle(Theme.text.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .padding(.top, 8)
                        .padding(.horizontal)
                }
                .padding(.horizontal)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
        }
    }
}

// MARK: - Adult Final Summary: USTA NTRP ladders visualization
//
// Shown after the user picks (or types) their NTRP. Mirrors the junior
// TierResultStep - replaces the 6-tier "Volee Tiers" pill stack with the
// 7 USTA NTRP buckets (2.0 → 5.0+). Highlights the user's bucket with a
// "YOU" badge.

private struct AdultNTRPResultStep: View {
    let pickedNTRP: Double
    let gender: String              // "Mens" or "Womens"
    var onContinue: () -> Void

    private struct BucketEntry {
        let value: Double
        let label: String
        let blurb: String
    }

    // Trimmed to the 7-bucket NTRP set (Apr 2026). 5.0 is the ceiling
    // and renders as "5.0+" - anyone above 5.0 lives in this bucket.
    private let buckets: [BucketEntry] = [
        BucketEntry(value: 2.0, label: "USTA 2.0",  blurb: "Very new"),
        BucketEntry(value: 2.5, label: "USTA 2.5",  blurb: "Beginner with limited consistency"),
        BucketEntry(value: 3.0, label: "USTA 3.0",  blurb: "Developing player, short rallies"),
        BucketEntry(value: 3.5, label: "USTA 3.5",  blurb: "Intermediate, directional control"),
        BucketEntry(value: 4.0, label: "USTA 4.0",  blurb: "Solid, dependable strokes"),
        BucketEntry(value: 4.5, label: "USTA 4.5",  blurb: "Advanced, dictates play"),
        BucketEntry(value: 5.0, label: "USTA 5.0+", blurb: "High-level competitor")
    ]

    private var pickedLabel: String {
        "USTA \(NTRP.label(for: pickedNTRP))"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 8)

                VStack(spacing: 6) {
                    Text("USTA NTRP Ladders")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(Theme.text)

                    Text("Based on your rating, here's where you fit.")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.sub)
                        .multilineTextAlignment(.center)
                }

                // Vertical bar of all 12 NTRP buckets. The user's bucket
                // gets a tinted background + "YOU" badge - same visual
                // language as the junior tier list.
                VStack(spacing: 0) {
                    ForEach(buckets, id: \.value) { entry in
                        // sameBucket so legacy NTRP values (5.5, 6.0…) still
                        // light up the 5.0+ row. Plain == was hiding the YOU
                        // badge for any user above the cap.
                        let isMe = NTRP.sameBucket(entry.value, pickedNTRP)
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Theme.purple)
                                .frame(width: 4)

                            Image(systemName: "figure.tennis")
                                .font(.system(size: 16))
                                .foregroundStyle(Theme.purple.opacity(0.85))
                                .frame(width: 28)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.label)
                                    .font(.system(size: 14, weight: isMe ? .bold : .medium))
                                    .foregroundStyle(isMe ? Theme.purple : Theme.text)
                                Text(entry.blurb)
                                    .font(.system(size: 11))
                                    .foregroundStyle(isMe ? Theme.purple.opacity(0.8) : Theme.sub)
                            }

                            Spacer()

                            if isMe {
                                Text("YOU")
                                    .font(.system(size: 10, weight: .heavy))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Theme.purple)
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(isMe ? Theme.purple.opacity(0.10) : Color.clear)

                        // No divider after the 5.0+ ceiling - it's the last
                        // row in the trimmed bucket set.
                        if entry.value < 5.0 - 1e-6 {
                            Divider().padding(.leading, 56)
                        }
                    }
                }
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
                )

                // "You are here" callout
                VStack(spacing: 4) {
                    Text("You are here")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                        .tracking(0.8)
                        .textCase(.uppercase)

                    Text("\(gender) · \(pickedLabel)")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(Theme.purple)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(Theme.purple.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Theme.purple.opacity(0.3), lineWidth: 1)
                )

                // Matchup eligibility
                HStack(spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(Theme.purple)
                        .font(.system(size: 16))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Who can you challenge?")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Theme.text)
                        Text("Any 18+ player.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .background(Theme.purple.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 12))

                NextButton(label: "Looks good · Set up my profile", action: onContinue)
                    .padding(.bottom, 32)
            }
            .padding()
        }
    }
}

// MARK: - Shared Components

private struct BackChevron: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.purple)
                .padding(10)
                .background(Theme.card.opacity(0.8))
                .clipShape(Circle())
        }
    }
}

private struct OnboardingHeader: View {
    let step: Int
    let total: Int
    let title: String
    var onBack: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                if let onBack {
                    Button(action: onBack) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Theme.purple)
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    ForEach(1...total, id: \.self) { i in
                        Capsule()
                            .fill(i <= step ? Theme.purple : Theme.purple.opacity(0.2))
                            .frame(width: i == step ? 24 : 8, height: 8)
                    }
                }
                .animation(.spring(), value: step)

                Spacer()

                // Invisible spacer to balance the back button
                if onBack != nil {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.clear)
                }
            }

            Text(title)
                .font(.title2.bold())
                .foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding()
    }
}

private struct NextButton: View {
    var label: String = "Continue"
    /// Steps that require an explicit choice pass `false` until the user has
    /// made one, so tapping through can't silently accept a default.
    var isEnabled: Bool = true
    var action: () -> Void

    var body: some View {
        Button(label, action: action)
            .buttonStyle(.voleePrimary)
            .disabled(!isEnabled)
            .opacity(isEnabled ? 1 : 0.5)
    }
}
