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
        case .orange: return "Beginner – Intermediate"
        case .green:  return "Intermediate – Advanced"
        case .yellow: return "Advanced – Elite"
        }
    }

    var color: Color {
        switch self {
        case .orange: return Color(red: 0.90, green: 0.52, blue: 0.22)
        case .green:  return Color(red: 0.30, green: 0.68, blue: 0.34)
        case .yellow: return Color(red: 0.80, green: 0.70, blue: 0.10)
        }
    }

    /// Ladder name
    var ladder: String { "\(rawValue) Ladder" }
}

enum PlayIntent: String, CaseIterable {
    case recreational = "Recreational"
    case competitive  = "Competitive / Tournament"

    var icon: String {
        switch self {
        case .recreational: return "figure.play"
        case .competitive:  return "trophy.fill"
        }
    }

    var detail: String {
        switch self {
        case .recreational: return "I play for fun, fitness, and meeting new people."
        case .competitive:  return "I compete to improve my ranking and play tournaments."
        }
    }
}

enum TournamentFrequency: String, CaseIterable {
    case never     = "Never"
    case fewTimes  = "A few times"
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
        case .under18:  return "figure.child"
        case .age18to25: return "figure.run"
        case .age26to35: return "figure.tennis"
        case .age36to50: return "figure.walk"
        case .age50plus: return "figure.roll"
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
            return TierResult(tier: 2, tierName: "Competitor", vRating: min(299, 200 + bonus),
                              ball: ball, description: "Tournament Play")
        } else {
            var bonus = 0
            if hasTournaments { bonus += 40 }
            if experienced    { bonus += 40 }
            if isCompetitive  { bonus += 20 }
            return TierResult(tier: 1, tierName: "Challenger", vRating: min(199, 100 + bonus),
                              ball: ball, description: "Recreational / Social")
        }

    case .green:
        if isCompetitive && hasTournaments && experienced {
            var bonus = 0
            if regularPlay { bonus += 50 }
            if veteran     { bonus += 30 }
            bonus += 20
            return TierResult(tier: 4, tierName: "Elite", vRating: min(499, 400 + bonus),
                              ball: ball, description: "Tournament Play")
        } else {
            var bonus = 0
            if hasTournaments { bonus += 40 }
            if experienced    { bonus += 40 }
            if isCompetitive  { bonus += 20 }
            return TierResult(tier: 3, tierName: "Advanced", vRating: min(399, 300 + bonus),
                              ball: ball, description: "Recreational / Social")
        }

    case .yellow:
        if isCompetitive && regularPlay && veteran {
            var bonus = 0
            if years >= 8  { bonus += 40 }
            if regularPlay { bonus += 40 }
            bonus += 20
            return TierResult(tier: 6, tierName: "National", vRating: min(700, 600 + bonus),
                              ball: ball, description: "UTR / Highly Competitive")
        } else {
            var bonus = 0
            if hasTournaments { bonus += 40 }
            if veteran        { bonus += 40 }
            if isCompetitive  { bonus += 20 }
            return TierResult(tier: 5, tierName: "Performance", vRating: min(599, 500 + bonus),
                              ball: ball, description: "Recreational / Social")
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
    /// Called with (tier, vRating, ageRange) when onboarding is complete
    var onComplete: (Int, Int, String) -> Void

    @State private var step = 0

    // Answers
    @State private var ballType: BallType         = .orange
    @State private var playIntent: PlayIntent      = .recreational
    @State private var ageRange: AgeRange          = .age26to35
    @State private var yearsPlaying: Int           = 0
    @State private var tournaments: TournamentFrequency = .never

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
            case 2: AgeStep(selection: $ageRange, onNext: { step = 3 }, onBack: { step = 1 })
            case 3: PlayIntentStep(selection: $playIntent, onNext: { step = 4 }, onBack: { step = 2 })
            case 4: YearsStep(years: $yearsPlaying, onNext: { step = 5 }, onBack: { step = 3 })
            case 5: TournamentStep(selection: $tournaments, onNext: { step = 6 }, onBack: { step = 4 })
            case 6: TierResultStep(result: result) { finalVRating in
                step = 7
                onComplete(result.tier, finalVRating, ageRange.rawValue)
            }
                .overlay(alignment: .topLeading) {
                    BackChevron { step = 5 }
                        .padding(.leading, 16)
                        .padding(.top, 8)
                }
            case 7: LadderOrientationStep(result: result) {
                onComplete(result.tier, result.vRating, ageRange.rawValue)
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
                    .foregroundStyle(Theme.text.opacity(0.7))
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
                Text(ball.emoji)
                    .font(.system(size: 36))

                VStack(alignment: .leading, spacing: 4) {
                    Text("\(ball.rawValue) Ball")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(isSelected ? .white : Theme.text)
                    Text(ball.subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(isSelected ? .white.opacity(0.8) : Theme.text.opacity(0.6))
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(.white)
                }
            }
            .padding(16)
            .background(isSelected ? ball.color : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isSelected ? ball.color : Theme.gold.opacity(0.2), lineWidth: isSelected ? 0 : 1)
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

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(.white)
                }
            }
            .padding(16)
            .background(isSelected ? Theme.purple : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isSelected ? Theme.purple : Theme.gold.opacity(0.2), lineWidth: isSelected ? 0 : 1)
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
            OnboardingHeader(step: 3, total: 5, title: "What is your primary goal on Volee?", onBack: onBack)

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
                        .foregroundStyle(isSelected ? .white.opacity(0.8) : Theme.text.opacity(0.6))
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(.white)
                }
            }
            .padding(16)
            .background(isSelected ? Theme.purple : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isSelected ? Theme.purple : Theme.gold.opacity(0.2), lineWidth: isSelected ? 0 : 1)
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
            OnboardingHeader(step: 4, total: 5, title: "How many years have you been playing consistently?", onBack: onBack)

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
                .foregroundStyle(Theme.text.opacity(0.6))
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
            OnboardingHeader(step: 5, total: 5, title: "How often do you play organized, competitive matches?", onBack: onBack)

            Spacer()

            VStack(spacing: 14) {
                ForEach(TournamentFrequency.allCases, id: \.self) { freq in
                    FrequencyCard(freq: freq, isSelected: selection == freq) {
                        selection = freq
                    }
                }

                Text("Tournaments, school matches, league play, etc.")
                    .font(.caption)
                    .foregroundStyle(Theme.text.opacity(0.6))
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
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.white)
                }
            }
            .padding(16)
            .background(isSelected ? Theme.gold : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isSelected ? Theme.gold : Theme.gold.opacity(0.2), lineWidth: isSelected ? 0 : 1)
            )
        }
        .buttonStyle(.plain)
        .animation(.spring(duration: 0.25), value: isSelected)
    }
}

// MARK: - Step 6: Tier Result

private struct TierResultStep: View {
    let result: TierResult
    /// Passes back the final chosen V-Rating
    var onContinue: (Int) -> Void

    @State private var showDispute = false
    @State private var adjustedRating: Double

    init(result: TierResult, onContinue: @escaping (Int) -> Void) {
        self.result = result
        self.onContinue = onContinue
        self._adjustedRating = State(initialValue: Double(result.vRating))
    }

    var finalRating: Int { Int(adjustedRating) }

    var tierRatingRange: ClosedRange<Double> {
        let base = Double((result.tier - 1) * 100 + 100)
        return base...(base + 99)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                // Header
                VStack(spacing: 8) {
                    Text("Your Volee Tier")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text.opacity(0.7))
                        .tracking(1.2)
                        .textCase(.uppercase)

                    // Tier badge
                    VStack(spacing: 6) {
                        Text("TIER \(result.tier)")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                            .tracking(2)

                        Text(result.tierName)
                            .font(.system(size: 36, weight: .bold))
                            .foregroundStyle(.white)

                        Text(result.ball.ladder)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white.opacity(0.75))

                        Capsule()
                            .fill(.white.opacity(0.25))
                            .frame(width: 60, height: 2)
                            .padding(.vertical, 2)

                        Text(result.description)
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                    .background(result.ball.color)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }

                // V-Rating with skill level label
                VStack(spacing: 8) {
                    Text("Volee Score")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text.opacity(0.7))
                        .tracking(1)
                        .textCase(.uppercase)

                    HStack(alignment: .lastTextBaseline, spacing: 4) {
                        Text("\(finalRating)")
                            .font(.system(size: 52, weight: .bold))
                            .foregroundStyle(Theme.purple)
                        Text("/ 700")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(Theme.text.opacity(0.5))
                    }

                    // Skill level slider label
                    Text(skillLevelLabel(for: finalRating))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.gold)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Theme.gold.opacity(0.12))
                        .clipShape(Capsule())

                    Text("Based on your answers. This updates as you play matches.")
                        .font(.caption)
                        .foregroundStyle(Theme.text.opacity(0.6))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(20)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                // Dispute / Adjust
                VStack(spacing: 14) {
                    Button {
                        withAnimation(.spring(duration: 0.3)) { showDispute.toggle() }
                    } label: {
                        Label(showDispute ? "Hide adjustment" : "Adjust my starting rating",
                              systemImage: showDispute ? "chevron.up" : "slider.horizontal.3")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.purple)
                    }

                    if showDispute {
                        VStack(spacing: 10) {
                            Text("Drag to adjust within Tier \(result.tier) range (\(Int(tierRatingRange.lowerBound))–\(Int(tierRatingRange.upperBound)))")
                                .font(.caption)
                                .foregroundStyle(Theme.text.opacity(0.6))
                                .multilineTextAlignment(.center)

                            // Slider with skill level labels
                            VStack(spacing: 6) {
                                Slider(value: $adjustedRating, in: tierRatingRange, step: 1)
                                    .tint(result.ball.color)

                                HStack {
                                    Text("Beginner")
                                        .font(.system(size: 10, weight: .medium))
                                    Spacer()
                                    Text("Intermediate")
                                        .font(.system(size: 10, weight: .medium))
                                    Spacer()
                                    Text("Advanced")
                                        .font(.system(size: 10, weight: .medium))
                                }
                                .foregroundStyle(Theme.text.opacity(0.5))
                            }
                        }
                        .padding()
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }

                // CTA
                NextButton(label: "Looks good — set up my profile") {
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

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                Spacer(minLength: 20)

                // Header
                VStack(spacing: 8) {
                    Image(systemName: "list.number")
                        .font(.system(size: 48))
                        .foregroundStyle(Theme.gold)

                    Text("How the Ladder Works")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .multilineTextAlignment(.center)

                    Text("Compete, climb, and earn your rank.")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.text.opacity(0.7))
                }

                // Info cards
                VStack(spacing: 14) {
                    OrientationCard(
                        icon: "trophy.fill",
                        title: "6 Tiers",
                        detail: "From Challenger (Tier 1) to National (Tier 6). You're starting in Tier \(result.tier) — \(result.tierName)."
                    )

                    OrientationCard(
                        icon: "chart.line.uptrend.xyaxis",
                        title: "V-Rating",
                        detail: "Your Volee Score (\(result.vRating)) goes up when you win and down when you lose. It reflects your true skill level."
                    )

                    OrientationCard(
                        icon: "calendar.badge.clock",
                        title: "Seasons",
                        detail: "Ladders run in 4-month seasons. At the end of each season, rankings reset — but your new starting position is based on where you finished."
                    )

                    OrientationCard(
                        icon: "bolt.fill",
                        title: "Challenges",
                        detail: "Challenge players in your tier or nearby tiers. Win to climb. You can also post open challenges for anyone nearby to pick up."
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
                    .foregroundStyle(Theme.text.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.15), lineWidth: 1)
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
