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
    case social      = "Fun & Social"
    case competitive = "Competitive Matchplay"

    var icon: String {
        switch self {
        case .social:      return "figure.play"
        case .competitive: return "trophy.fill"
        }
    }

    var detail: String {
        switch self {
        case .social:      return "I play for fun, fitness, and new friends."
        case .competitive: return "I compete to improve my ranking and win."
        }
    }
}

enum TournamentFrequency: String, CaseIterable {
    case never     = "Never"
    case fewTimes  = "A few times"
    case regularly = "Regularly"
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

// MARK: - Main Onboarding Container

struct OnboardingView: View {
    @ObservedObject var auth: AuthViewModel
    /// Called with (tier, vRating) when onboarding is complete
    var onComplete: (Int, Int) -> Void

    @State private var step = 0

    // Answers
    @State private var ballType: BallType         = .orange
    @State private var playIntent: PlayIntent      = .social
    @State private var yearsPlaying: Int           = 0
    @State private var tournaments: TournamentFrequency = .never

    var result: TierResult {
        calculateTier(ball: ballType, intent: playIntent, years: yearsPlaying, tournaments: tournaments)
    }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            switch step {
            case 0: WelcomeStep { step = 1 }
            case 1: BallTypeStep(selection: $ballType, onNext: { step = 2 })
            case 2: PlayIntentStep(selection: $playIntent, onNext: { step = 3 })
            case 3: YearsStep(years: $yearsPlaying, onNext: { step = 4 })
            case 4: TournamentStep(selection: $tournaments, onNext: { step = 5 })
            case 5: TierResultStep(result: result) { finalVRating in
                onComplete(result.tier, finalVRating)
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
                Image(systemName: "tennis.racket")
                    .font(.system(size: 72))
                    .foregroundStyle(Theme.gold)

                Text("Welcome to\nVolee")
                    .font(.system(size: 38, weight: .bold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.purple)

                Text("Answer 4 quick questions and we'll\nplace you in your Volee Tier.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.sub)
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

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 1, total: 4, title: "What ball do you currently play with?")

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
                        .foregroundStyle(isSelected ? .white.opacity(0.8) : Theme.sub)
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

// MARK: - Step 2: Play Intent

private struct PlayIntentStep: View {
    @Binding var selection: PlayIntent
    var onNext: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 2, total: 4, title: "What is your primary goal on Volee?")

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
                        .foregroundStyle(isSelected ? .white.opacity(0.8) : Theme.sub)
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

// MARK: - Step 3: Years Playing

private struct YearsStep: View {
    @Binding var years: Int
    var onNext: () -> Void

    var label: String { years >= 10 ? "10+ years" : years == 1 ? "1 year" : "\(years) years" }

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 3, total: 4, title: "How many years have you been playing consistently?")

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
                .foregroundStyle(Theme.sub)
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

// MARK: - Step 4: Tournament Frequency

private struct TournamentStep: View {
    @Binding var selection: TournamentFrequency
    var onNext: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 4, total: 4, title: "How often do you play organized, competitive matches?")

            Spacer()

            VStack(spacing: 14) {
                ForEach(TournamentFrequency.allCases, id: \.self) { freq in
                    FrequencyCard(freq: freq, isSelected: selection == freq) {
                        selection = freq
                    }
                }

                Text("Tournaments, school matches, league play, etc.")
                    .font(.caption)
                    .foregroundStyle(Theme.sub)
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

// MARK: - Step 5: Tier Result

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
                        .foregroundStyle(Theme.sub)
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

                // V-Rating
                VStack(spacing: 8) {
                    Text("Estimated V-Rating")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                        .tracking(1)
                        .textCase(.uppercase)

                    HStack(alignment: .lastTextBaseline, spacing: 4) {
                        Text("\(finalRating)")
                            .font(.system(size: 52, weight: .bold))
                            .foregroundStyle(Theme.purple)
                        Text("/ 700")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(Theme.sub)
                    }

                    Text("Based on your answers. This updates as you play matches.")
                        .font(.caption)
                        .foregroundStyle(Theme.sub)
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
                                .foregroundStyle(Theme.sub)
                                .multilineTextAlignment(.center)

                            Slider(value: $adjustedRating, in: tierRatingRange, step: 1)
                                .tint(result.ball.color)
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

// MARK: - Shared Components

private struct OnboardingHeader: View {
    let step: Int
    let total: Int
    let title: String

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 8) {
                ForEach(1...total, id: \.self) { i in
                    Capsule()
                        .fill(i <= step ? Theme.purple : Theme.purple.opacity(0.2))
                        .frame(width: i == step ? 24 : 8, height: 8)
                }
            }
            .animation(.spring(), value: step)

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
