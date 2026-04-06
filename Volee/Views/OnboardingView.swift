//
//  OnboardingView.swift
//  Volee
//
//  Created by Alex Epstein on 3/9/26.
//

import SwiftUI

// MARK: - Supporting Types

enum SkillLevel: Int, CaseIterable {
    case beginner     = 0
    case intermediate = 1
    case advanced     = 2

    var label: String {
        switch self {
        case .beginner:     return "Beginner"
        case .intermediate: return "Intermediate"
        case .advanced:     return "Advanced"
        }
    }

    var detail: String {
        switch self {
        case .beginner:     return "Learning the game, working on fundamentals"
        case .intermediate: return "Consistent rallies, developing strategy"
        case .advanced:     return "Strong technique, competitive match play"
        }
    }

    var emoji: String {
        switch self {
        case .beginner:     return "🟠"
        case .intermediate: return "🟢"
        case .advanced:     return "🎾"
        }
    }

    var color: Color {
        switch self {
        case .beginner:     return Color(red: 0.90, green: 0.52, blue: 0.22)
        case .intermediate: return Color(red: 0.30, green: 0.68, blue: 0.34)
        case .advanced:     return Color(red: 0.80, green: 0.70, blue: 0.10)
        }
    }

    // Maps to old BallType for tier calculation
    var ballType: BallType {
        switch self {
        case .beginner:     return .orange
        case .intermediate: return .green
        case .advanced:     return .yellow
        }
    }
}

enum BallType: String, CaseIterable {
    case orange = "Orange"
    case green  = "Green"
    case yellow = "Yellow"

    var color: Color {
        switch self {
        case .orange: return Color(red: 0.90, green: 0.52, blue: 0.22)
        case .green:  return Color(red: 0.30, green: 0.68, blue: 0.34)
        case .yellow: return Color(red: 0.80, green: 0.70, blue: 0.10)
        }
    }

    var ladder: String { "\(rawValue) Ladder" }
}

enum PlayIntent: String, CaseIterable {
    case recreational = "Recreational"
    case tournament   = "Tournament"

    var icon: String {
        switch self {
        case .recreational: return "figure.play"
        case .tournament:   return "trophy.fill"
        }
    }

    var detail: String {
        switch self {
        case .recreational: return "I play for fun, fitness, and new friends."
        case .tournament:   return "I compete in tournaments and ranked matches."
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
    let isCompetitive  = intent == .tournament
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
    var onComplete: (Int, Int) -> Void

    @State private var step = 0

    // Answers
    @State private var skillLevel: SkillLevel           = .beginner
    @State private var playIntent: PlayIntent            = .recreational
    @State private var yearsPlaying: Int                 = 0
    @State private var age: Int                          = 18
    @State private var tournaments: TournamentFrequency  = .never

    var result: TierResult {
        calculateTier(ball: skillLevel.ballType, intent: playIntent, years: yearsPlaying, tournaments: tournaments)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Theme.bg.ignoresSafeArea()

            switch step {
            case 0: WelcomeStep { step = 1 }
            case 1: SkillSliderStep(skill: $skillLevel, onNext: { step = 2 })
            case 2: AgeStep(age: $age, onNext: { step = 3 })
            case 3: PlayIntentStep(selection: $playIntent, onNext: { step = 4 })
            case 4: YearsStep(years: $yearsPlaying, onNext: { step = 5 })
            case 5: TournamentStep(selection: $tournaments, onNext: { step = 6 })
            case 6: TierResultStep(result: result) { finalVRating in
                step = 7
            }
            case 7: LadderOrientationStep(result: result) {
                onComplete(result.tier, result.vRating)
            }
            default: EmptyView()
            }

            // Back button (all steps except welcome and final)
            if step > 0 && step < 7 {
                Button(action: { step -= 1 }) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .padding(12)
                        .background(Theme.card)
                        .clipShape(Circle())
                }
                .padding(.top, 60)
                .padding(.leading, 20)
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
                ZStack {
                    Circle()
                        .fill(Theme.purple.opacity(0.12))
                        .frame(width: 110, height: 110)
                    Text("V")
                        .font(.system(size: 72, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.purple)
                }

                Text("Welcome to\nVolee")
                    .font(.system(size: 38, weight: .bold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.text)

                Text("Answer a few quick questions and we'll\nplace you in your Volee Tier.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.text.opacity(0.6))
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

// MARK: - Step 1: Skill Slider

private struct SkillSliderStep: View {
    @Binding var skill: SkillLevel
    var onNext: () -> Void

    @State private var sliderValue: Double = 0

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 1, total: 5, title: "What's your tennis skill level?")

            Spacer()

            VStack(spacing: 28) {
                // Current level display
                VStack(spacing: 10) {
                    Text(skill.emoji)
                        .font(.system(size: 64))
                        .animation(.spring(duration: 0.3), value: skill)

                    Text(skill.label)
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(skill.color)
                        .animation(.spring(duration: 0.3), value: skill)

                    Text(skill.detail)
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.text.opacity(0.6))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                        .animation(.easeInOut(duration: 0.2), value: skill)
                }
                .frame(minHeight: 140)

                // Slider
                VStack(spacing: 12) {
                    Slider(value: $sliderValue, in: 0...2, step: 1)
                        .tint(skill.color)
                        .onChange(of: sliderValue) { _, val in
                            skill = SkillLevel(rawValue: Int(val)) ?? .beginner
                        }

                    HStack {
                        Text("Beginner")
                        Spacer()
                        Text("Intermediate")
                        Spacer()
                        Text("Advanced")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.text.opacity(0.5))
                }
                .padding(20)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal)
            }

            Spacer()

            NextButton(action: onNext)
                .padding(.horizontal)
                .padding(.bottom, 40)
        }
    }
}

// MARK: - Step 2: Age

private struct AgeStep: View {
    @Binding var age: Int
    var onNext: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 2, total: 5, title: "How old are you?")

            Spacer()

            VStack(spacing: 8) {
                Text("\(age)")
                    .font(.system(size: 64, weight: .bold))
                    .foregroundStyle(Theme.purple)
                    .contentTransition(.numericText())
                    .animation(.spring(duration: 0.25), value: age)

                Text("years old")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.text.opacity(0.6))

                Slider(value: Binding(
                    get: { Double(age) },
                    set: { age = Int($0) }
                ), in: 8...80, step: 1)
                .tint(Theme.purple)
                .padding(.horizontal, 4)

                HStack {
                    Text("8")
                    Spacer()
                    Text("80")
                }
                .font(.caption)
                .foregroundStyle(Theme.text.opacity(0.5))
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

// MARK: - Step 3: Play Intent

private struct PlayIntentStep: View {
    @Binding var selection: PlayIntent
    var onNext: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 3, total: 5, title: "How do you play tennis?")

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
                        .foregroundStyle(isSelected ? .white.opacity(0.8) : Theme.text.opacity(0.55))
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

    var label: String { years >= 10 ? "10+ years" : years == 1 ? "1 year" : "\(years) years" }

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 4, total: 5, title: "How many years have you been playing?")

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
                .foregroundStyle(Theme.text.opacity(0.5))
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

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 5, total: 5, title: "How often do you play organized, competitive matches?")

            Spacer()

            VStack(spacing: 14) {
                ForEach(TournamentFrequency.allCases, id: \.self) { freq in
                    FrequencyCard(freq: freq, isSelected: selection == freq) {
                        selection = freq
                    }
                }

                Text("Tournaments, school matches, league play, etc.")
                    .font(.caption)
                    .foregroundStyle(Theme.text.opacity(0.5))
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
                VStack(spacing: 8) {
                    Text("Your Volee Tier")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text.opacity(0.6))
                        .tracking(1.2)
                        .textCase(.uppercase)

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
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                    .background(result.ball.color)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }

                VStack(spacing: 8) {
                    Text("Estimated V-Rating")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text.opacity(0.6))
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

                    Text("Based on your answers. Updates as you play.")
                        .font(.caption)
                        .foregroundStyle(Theme.text.opacity(0.55))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(20)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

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
                                .foregroundStyle(Theme.text.opacity(0.55))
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

                NextButton(label: "Continue") {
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

    private struct InfoRow: View {
        let icon: String
        let iconColor: Color
        let title: String
        let detail: String

        var body: some View {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(iconColor)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text(detail)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.text.opacity(0.6))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 6) {
                    Text("How the Ladder works")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("You're starting at Tier \(result.tier) — \(result.tierName). Here's what that means.")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.text.opacity(0.6))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                // Tier badge
                HStack(spacing: 16) {
                    VStack(spacing: 4) {
                        Text("\(result.vRating)")
                            .font(.system(size: 36, weight: .bold))
                            .foregroundStyle(Theme.purple)
                        Text("V-Rating")
                            .font(.caption)
                            .foregroundStyle(Theme.text.opacity(0.55))
                    }
                    .frame(maxWidth: .infinity)

                    Divider().frame(height: 50)

                    VStack(spacing: 4) {
                        Text("Tier \(result.tier)")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(result.ball.color)
                        Text(result.tierName)
                            .font(.caption)
                            .foregroundStyle(Theme.text.opacity(0.55))
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(20)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                // How it works
                VStack(alignment: .leading, spacing: 18) {
                    Text("How it works")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)

                    InfoRow(icon: "bolt.fill", iconColor: Theme.purple,
                            title: "Challenge nearby players",
                            detail: "Send challenges to players in your tier or one tier above or below.")

                    InfoRow(icon: "chart.line.uptrend.xyaxis", iconColor: .green,
                            title: "Win → your rating goes up",
                            detail: "Beat a higher-rated player for a bigger boost.")

                    InfoRow(icon: "chart.line.downtrend.xyaxis", iconColor: Theme.gold,
                            title: "Lose → small drop",
                            detail: "Losing to a lower-rated player costs more points.")

                    InfoRow(icon: "arrow.up.circle.fill", iconColor: result.ball.color,
                            title: "Climb the ladder",
                            detail: "Reach the top of your tier to break into the next one.")

                    InfoRow(icon: "calendar", iconColor: Theme.purple,
                            title: "Seasons reset every 4 months",
                            detail: "Your new starting position is based on where you finished.")
                }
                .padding(20)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                // Who to play
                VStack(alignment: .leading, spacing: 18) {
                    Text("Who you can challenge")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)

                    InfoRow(icon: "person.fill.checkmark", iconColor: Theme.purple,
                            title: "Same tier (\(result.vRating - 50)–\(result.vRating + 50) V-Rating)",
                            detail: "Best matchups — competitive and fair.")

                    if result.tier < 6 {
                        InfoRow(icon: "arrow.up.right.circle", iconColor: .green,
                                title: "One tier up — stretch matches",
                                detail: "Win here and your rating jumps fast.")
                    }

                    if result.tier > 1 {
                        InfoRow(icon: "arrow.down.right.circle", iconColor: Theme.gold,
                                title: "One tier down — social matches",
                                detail: "Just for fun — lower stakes.")
                    }
                }
                .padding(20)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                NextButton(label: "Set up my profile") {
                    onContinue()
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
        .padding(.top, 44) // space for back button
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
