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
        case .orange: return "Up to age 10"
        case .green:  return "Ages 10–12"
        case .yellow: return "Ages 12 and up"
        }
    }

    var ageRecommendation: String {
        switch self {
        case .orange: return "Recommended up to age 10"
        case .green:  return "Recommended ages 10–12"
        case .yellow: return "Ages 12 and up"
        }
    }

    var color: Color {
        switch self {
        case .orange: return Color(red: 0.90, green: 0.52, blue: 0.22)
        case .green:  return Color(red: 0.30, green: 0.68, blue: 0.34)
        case .yellow: return Color(red: 0.80, green: 0.70, blue: 0.10)
        }
    }

    /// League name
    var league: String { "\(rawValue) League" }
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
        case .recreational: return "I play for fun, exercise, and enjoy meeting new players."
        case .competitive:  return "I compete to improve my level and prepare for tournament play."
        }
    }
}

enum TournamentFrequency: String, CaseIterable {
    case never     = "Never"
    case fewTimes  = "Sometimes"
    case regularly = "Regularly"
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

    switch ball {
    case .orange:
        if isCompetitive && hasTournaments && experienced {
            var bonus = 0
            if regularPlay { bonus += 50 }
            if veteran     { bonus += 30 }
            bonus += 20
            return TierResult(tier: 2, tierName: "Orange Competitive", vRating: min(299, 200 + bonus),
                              ball: ball, description: "Competitive")
        } else {
            var bonus = 0
            if hasTournaments { bonus += 40 }
            if experienced    { bonus += 40 }
            if isCompetitive  { bonus += 20 }
            return TierResult(tier: 1, tierName: "Orange Recreational", vRating: min(199, 100 + bonus),
                              ball: ball, description: "Recreational")
        }

    case .green:
        if isCompetitive && hasTournaments && experienced {
            var bonus = 0
            if regularPlay { bonus += 50 }
            if veteran     { bonus += 30 }
            bonus += 20
            return TierResult(tier: 4, tierName: "Green Competitive", vRating: min(499, 400 + bonus),
                              ball: ball, description: "Competitive")
        } else {
            var bonus = 0
            if hasTournaments { bonus += 40 }
            if experienced    { bonus += 40 }
            if isCompetitive  { bonus += 20 }
            return TierResult(tier: 3, tierName: "Green Recreational", vRating: min(399, 300 + bonus),
                              ball: ball, description: "Recreational")
        }

    case .yellow:
        if isCompetitive && regularPlay && veteran {
            var bonus = 0
            if years >= 8  { bonus += 40 }
            if regularPlay { bonus += 40 }
            bonus += 20
            return TierResult(tier: 6, tierName: "Yellow Competitive", vRating: min(700, 600 + bonus),
                              ball: ball, description: "Competitive")
        } else {
            var bonus = 0
            if hasTournaments { bonus += 40 }
            if veteran        { bonus += 40 }
            if isCompetitive  { bonus += 20 }
            return TierResult(tier: 5, tierName: "Yellow Recreational", vRating: min(599, 500 + bonus),
                              ball: ball, description: "Recreational")
        }
    }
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
    /// Called with (tier, vRating, ageRange, gender) when onboarding is complete
    var onComplete: (Int, Int, String, String) -> Void

    @State private var step = 0

    // Answers
    @State private var ballType: BallType              = .orange
    @State private var playIntent: PlayIntent           = .recreational
    @State private var yearsPlaying: Int                = 0
    @State private var tournaments: TournamentFrequency = .never
    @State private var genderLeague: String             = "Boys"

    private let totalSteps = 5

    var result: TierResult {
        calculateTier(ball: ballType, intent: playIntent, years: yearsPlaying, tournaments: tournaments)
    }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            switch step {
            case 0: WelcomeStep { step = 1 }
            case 1: BallTypeStep(selection: $ballType, onNext: { step = 2 }, onBack: { step = 0 })
            case 2: PlayIntentStep(selection: $playIntent, onNext: { step = 3 }, onBack: { step = 1 })
            case 3: YearsStep(years: $yearsPlaying, onNext: { step = 4 }, onBack: { step = 2 })
            case 4: TournamentStep(selection: $tournaments, onNext: { step = 5 }, onBack: { step = 3 })
            case 5: GenderStep(selection: $genderLeague, onNext: { step = 6 }, onBack: { step = 4 })
            case 6: TierResultStep(result: result, yearsPlaying: yearsPlaying) { finalVRating in
                onComplete(result.tier, finalVRating, "", genderLeague)
            }
                .overlay(alignment: .topLeading) {
                    BackChevron { step = 5 }
                        .padding(.leading, 16)
                        .padding(.top, 8)
                }
            default: EmptyView()
            }
        }
        .animation(.easeInOut(duration: 0.35), value: step)
    }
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
                    .font(.system(size: 38, weight: .bold))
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
    @Binding var selection: BallType
    var onNext: () -> Void
    var onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 1, total: 5, title: "What ball do you currently play with?", onBack: onBack)

            Spacer()

            VStack(spacing: 14) {
                ForEach(BallType.allCases, id: \.self) { ball in
                    BallCard(ball: ball, isSelected: selection == ball) {
                        selection = ball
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
                        .foregroundStyle(isSelected ? .white.opacity(0.9) : Theme.text.opacity(0.82))
                    Text(ball.ageRecommendation)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isSelected ? .white.opacity(0.75) : Theme.sub)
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
        .buttonStyle(.plain)
        .animation(.spring(duration: 0.25), value: isSelected)
    }
}

// MARK: - Step 2: Age

private struct AgeStep: View {
    @Binding var selection: AgeRange
    var onNext: () -> Void
    var onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 2, total: 5, title: "What's your age range?", onBack: onBack)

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
        .buttonStyle(.plain)
        .animation(.spring(duration: 0.25), value: isSelected)
    }
}

// MARK: - Step 3: Play Intent

private struct PlayIntentStep: View {
    @Binding var selection: PlayIntent
    var onNext: () -> Void
    var onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 2, total: 5, title: "What is your primary goal on Volee?", onBack: onBack)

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
        .buttonStyle(.plain)
        .animation(.spring(duration: 0.25), value: isSelected)
    }
}

// MARK: - Step 4: Years Playing

private struct YearsStep: View {
    @Binding var years: Int
    var onNext: () -> Void
    var onBack: () -> Void

    var label: String { years >= 10 ? "10+ years" : years == 1 ? "1 year" : "\(years) years" }

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 3, total: 5, title: "How many years have you been playing consistently?", onBack: onBack)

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
    @Binding var selection: TournamentFrequency
    var onNext: () -> Void
    var onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 4, total: 5, title: "How often do you play organized, competitive matches?", onBack: onBack)

            Spacer()

            VStack(spacing: 14) {
                ForEach(TournamentFrequency.allCases, id: \.self) { freq in
                    FrequencyCard(freq: freq, isSelected: selection == freq) {
                        selection = freq
                    }
                }

                Text("Tournaments, school matches, league play, etc.")
                    .font(.caption)
                    .foregroundStyle(Theme.text.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            .padding(.horizontal)

            Spacer()

            NextButton(label: "See My Tier", action: onNext)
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
        .buttonStyle(.plain)
        .animation(.spring(duration: 0.25), value: isSelected)
    }
}

// MARK: - Step 5: Gender (Boys / Girls league)

private struct GenderStep: View {
    @Binding var selection: String
    var onNext: () -> Void
    var onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 5, total: 5, title: "Which league do you play in?", onBack: onBack)

            Spacer()

            VStack(spacing: 14) {
                ForEach(["Boys", "Girls"], id: \.self) { option in
                    GenderCard(label: option, icon: option == "Boys" ? "figure.tennis" : "figure.tennis",
                               isSelected: selection == option) {
                        selection = option
                    }
                }

                Text("This helps us match you with players in the right league.")
                    .font(.caption)
                    .foregroundStyle(Theme.text.opacity(0.75))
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

private struct GenderCard: View {
    let label: String
    let icon: String
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 16) {
                Text("\(label) League")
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
        .buttonStyle(.plain)
        .animation(.spring(duration: 0.25), value: isSelected)
    }
}

// MARK: - Step 6: Tier Result

private struct TierResultStep: View {
    let result: TierResult
    let yearsPlaying: Int
    var onContinue: (Int) -> Void

    @State private var selectedLevel: SkillLevel = .intermediate

    /// Orange Recreational (T1) skips the skill picker and auto-places by years of experience
    private var isOrangeRec: Bool { result.tier == 1 }

    enum SkillLevel: String, CaseIterable {
        case beginner = "Beginner"
        case intermediate = "Intermediate"
        case advanced = "Advanced"

        var detail: String {
            switch self {
            case .beginner:     return "Still learning the ropes at this level"
            case .intermediate: return "I hold my own against most players here"
            case .advanced:     return "I usually beat players in this tier"
            }
        }

        var icon: String {
            switch self {
            case .beginner:     return "leaf.fill"
            case .intermediate: return "flame.fill"
            case .advanced:     return "star.fill"
            }
        }

        /// Rating multiplier within the tier's 100-point range
        var ratingFraction: Double {
            switch self {
            case .beginner:     return 0.15
            case .intermediate: return 0.50
            case .advanced:     return 0.85
            }
        }
    }

    private struct TierEntry {
        let tier: Int
        let name: String
        let ball: String       // emoji
        let description: String
        let color: Color
    }

    private let allTiers: [TierEntry] = [
        TierEntry(tier: 1, name: "Orange Recreational",  ball: "🟠", description: "Beginner, playing for fun",          color: Color(red: 0.90, green: 0.52, blue: 0.22)),
        TierEntry(tier: 2, name: "Orange Competitive",   ball: "🟠", description: "Beginner, tournament players",       color: Color(red: 0.90, green: 0.52, blue: 0.22)),
        TierEntry(tier: 3, name: "Green Recreational",   ball: "🟢", description: "Intermediate, playing for fun",      color: Color(red: 0.30, green: 0.68, blue: 0.34)),
        TierEntry(tier: 4, name: "Green Competitive",    ball: "🟢", description: "Intermediate, tournament players",   color: Color(red: 0.30, green: 0.68, blue: 0.34)),
        TierEntry(tier: 5, name: "Yellow Recreational",  ball: "🎾", description: "Advanced, playing for fun",          color: Color(red: 0.80, green: 0.70, blue: 0.10)),
        TierEntry(tier: 6, name: "Yellow Competitive",   ball: "🎾", description: "Advanced, tournament players",       color: Color(red: 0.80, green: 0.70, blue: 0.10)),
    ]

    private var finalRating: Int {
        let base = Double((result.tier - 1) * 100 + 100)
        if isOrangeRec {
            // Auto-place by years: 0-1 → low, 2-3 → mid, 4+ → high
            let fraction: Double = yearsPlaying <= 1 ? 0.15 : yearsPlaying <= 3 ? 0.50 : 0.85
            return Int(base + 99.0 * fraction)
        }
        return Int(base + 99.0 * selectedLevel.ratingFraction)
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

                    Text("Based on your answers, here's where you fit.")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.sub)
                        .multilineTextAlignment(.center)
                }

                // Visual tier bar — all 6 tiers
                VStack(spacing: 0) {
                    ForEach(allTiers, id: \.tier) { entry in
                        let isMe = entry.tier == result.tier
                        HStack(spacing: 12) {
                            // Color bar on left edge
                            RoundedRectangle(cornerRadius: 2)
                                .fill(entry.color)
                                .frame(width: 4)

                            Text(entry.ball)
                                .font(.system(size: 20))
                                .frame(width: 28)

                            VStack(alignment: .leading, spacing: 1) {
                                Text("T\(entry.tier) · \(entry.name)")
                                    .font(.system(size: 14, weight: isMe ? .bold : .medium))
                                    .foregroundStyle(isMe ? entry.color : Theme.text)
                                Text(entry.description)
                                    .font(.system(size: 11))
                                    .foregroundStyle(isMe ? entry.color.opacity(0.8) : Theme.sub)
                            }

                            Spacer()

                            if isMe {
                                Text("YOU")
                                    .font(.system(size: 10, weight: .heavy))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(entry.color)
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(isMe ? entry.color.opacity(0.10) : Color.clear)

                        if entry.tier < 6 {
                            Divider().padding(.leading, 56)
                        }
                    }
                }
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Theme.gold.opacity(0.3), lineWidth: 1)
                )

                // "You are here" callout
                VStack(spacing: 4) {
                    Text("You are here")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                        .tracking(0.8)
                        .textCase(.uppercase)

                    Text(result.tierName)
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
                        Text("Who can you challenge?")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Theme.text)
                        Text("You can challenge players in your tier or the adjacent tier with the same ball type (e.g. T1 ↔ T2, T3 ↔ T4, T5 ↔ T6).")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .background(Theme.purple.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 12))

                // Sub-question: beginner / intermediate / advanced within tier (skip for orange rec)
                if !isOrangeRec {
                VStack(spacing: 12) {
                    Text("Within all \(result.tierName) players, where do you fall?")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .multilineTextAlignment(.center)

                    VStack(spacing: 8) {
                        ForEach(SkillLevel.allCases, id: \.self) { level in
                            let isSelected = selectedLevel == level
                            Button {
                                withAnimation(.spring(duration: 0.2)) { selectedLevel = level }
                            } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: level.icon)
                                        .font(.system(size: 18))
                                        .foregroundStyle(isSelected ? .white : result.ball.color)
                                        .frame(width: 28)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(level.rawValue)
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundStyle(isSelected ? .white : Theme.text)
                                        Text(level.detail)
                                            .font(.system(size: 12))
                                            .foregroundStyle(isSelected ? .white.opacity(0.85) : Theme.sub)
                                    }
                                    Spacer()
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.white)
                                        .opacity(isSelected ? 1 : 0)
                                }
                                .padding(14)
                                .background(isSelected ? result.ball.color : Theme.card)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(isSelected ? result.ball.color : Theme.gold.opacity(0.4), lineWidth: isSelected ? 0 : 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .animation(.spring(duration: 0.25), value: isSelected)
                        }
                    }

                    Text("This sets your initial position on the league. It adjusts as you play.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                        .multilineTextAlignment(.center)
                }
                .padding(16)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                } // end if !isOrangeRec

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

    private var allLadders: [LadderEntry] {
        let isCompetitive = result.description == "Tournament Play"
        return [
            LadderEntry(emoji: "🟠", name: "Orange Recreational",   who: "Beginner & intermediate, playing for fun",    color: Color(red: 0.90, green: 0.52, blue: 0.22), isUser: result.ball == .orange && !isCompetitive),
            LadderEntry(emoji: "🟠", name: "Orange Competitive",    who: "Beginner & intermediate, tournament players", color: Color(red: 0.90, green: 0.52, blue: 0.22), isUser: result.ball == .orange && isCompetitive),
            LadderEntry(emoji: "🟢", name: "Green Recreational",    who: "Intermediate & advanced, playing for fun",    color: Color(red: 0.30, green: 0.68, blue: 0.34), isUser: result.ball == .green && !isCompetitive),
            LadderEntry(emoji: "🟢", name: "Green Competitive",     who: "Intermediate & advanced, tournament players", color: Color(red: 0.30, green: 0.68, blue: 0.34), isUser: result.ball == .green && isCompetitive),
            LadderEntry(emoji: "🎾", name: "Yellow Recreational",   who: "Advanced & elite, playing for fun",           color: Color(red: 0.80, green: 0.70, blue: 0.10), isUser: result.ball == .yellow && !isCompetitive),
            LadderEntry(emoji: "🎾", name: "Yellow Competitive",    who: "Advanced & elite, tournament players",        color: Color(red: 0.80, green: 0.70, blue: 0.10), isUser: result.ball == .yellow && isCompetitive),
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

                    Text("Your League")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .multilineTextAlignment(.center)

                    Text("Volee has 6 competitive leagues. Here's where you fit in.")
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
                        detail: "Your ranking moves up when you win and down when you lose. Challenge players in your city to climb the league."
                    )
                    OrientationCard(
                        icon: "mappin.circle.fill",
                        title: "City Rankings",
                        detail: "Your home city is where ranked matches count. You can browse other cities and challenge players there too — those matches are unranked, great for travel."
                    )
                    OrientationCard(
                        icon: "calendar.badge.clock",
                        title: "Seasons",
                        detail: "Leagues run in 4-month seasons. Rankings reset at the end. Your next starting point is based on where you finished."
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
        .background(Theme.bg.ignoresSafeArea())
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
                .stroke(Theme.gold.opacity(0.35), lineWidth: 1)
        )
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
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(Theme.purple)
                .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }
}
