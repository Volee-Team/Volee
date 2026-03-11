//
//  OnboardingView.swift
//  The League
//
//  Created by Claude on 3/9/26.
//

import SwiftUI

// MARK: - Supporting Types

enum RatingSystem: String, CaseIterable {
    case none = "No Rating"
    case utr = "UTR"
    case usta = "USTA"
}

enum OrganizedFrequency: String, CaseIterable {
    case never = "Never"
    case sometimes = "Sometimes"
    case frequently = "Frequently"
}

enum PlayStyle: String, CaseIterable {
    case social = "Social"
    case both = "Both"
    case competitive = "Competitive"
}

// MARK: - Main Onboarding Container

struct OnboardingView: View {
    @ObservedObject var auth: AuthViewModel
    var onComplete: () -> Void

    @State private var step = 0

    // Rating step
    @State private var ratingSystem: RatingSystem = .none
    @State private var ratingValue = ""

    // Skill level step
    @State private var age = ""
    @State private var shotCount: Int = 3
    @State private var hasStrongServe = false
    @State private var usesSpin = false
    @State private var knowsKickServe = false
    @State private var organizedPlay: OrganizedFrequency = .never
    @State private var playStyle: PlayStyle = .both

    // Saving
    @State private var saving = false
    @State private var saveError: String?

    private let repo = ProfileRepository()

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            switch step {
            case 0:
                WelcomeStep { step = 1 }
            case 1:
                RatingStep(
                    ratingSystem: $ratingSystem,
                    ratingValue: $ratingValue,
                    onNext: { step = 2 }
                )
            case 2:
                SkillLevelStep(
                    age: $age,
                    shotCount: $shotCount,
                    hasStrongServe: $hasStrongServe,
                    usesSpin: $usesSpin,
                    knowsKickServe: $knowsKickServe,
                    organizedPlay: $organizedPlay,
                    playStyle: $playStyle,
                    onNext: { step = 3 }
                )
            case 3:
                FinalStep(
                    saving: saving,
                    saveError: saveError,
                    onSave: { Task { await saveAndFinish() } }
                )
            default:
                EmptyView()
            }
        }
        .animation(.easeInOut(duration: 0.3), value: step)
    }

    private func saveAndFinish() async {
        guard let uid = auth.userId else { return }
        saving = true
        defer { saving = false }

        // Here we will eventually convert their UTR/USTA into your custom Elo rating.
        // For now, we save their profile so they can enter the app.
        do {
            try await repo.upsertMyProfile(
                userId: uid,
                displayName: auth.email ?? "New Player", // Fallback if no email
                sport: "tennis",
                bio: nil
            )
            saveError = nil
            onComplete()
        } catch {
            saveError = error.localizedDescription
        }
    }
}

// MARK: - Step 0: Welcome

private struct WelcomeStep: View {
    var onNext: () -> Void

    var body: some View {
        VStack(spacing: 32) {
            Spacer()

            VStack(spacing: 12) {
                Text("Welcome to\nThe League")
                    .font(.system(size: 38, weight: .bold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.purple)

                Text("Let's calibrate your player profile.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.sub)
                    .multilineTextAlignment(.center)
            }

            Spacer()

            Button(action: onNext) {
                Text("Get Started")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Theme.purple)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 48)
        }
        .padding()
    }
}

// MARK: - Step 1: Rating

private struct RatingStep: View {
    @Binding var ratingSystem: RatingSystem
    @Binding var ratingValue: String
    var onNext: () -> Void

    // Validates that the entered number makes sense for the chosen system
    var isRatingValid: Bool {
        if ratingSystem == .none { return true }
        guard let val = Double(ratingValue) else { return false }
        
        if ratingSystem == .utr {
            return val >= 1.0 && val <= 16.5
        } else if ratingSystem == .usta {
            return val >= 1.5 && val <= 7.0
        }
        return false
    }

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 1, total: 3, title: "Do you have an established rating?")

            VStack(spacing: 20) {
                Picker("Rating System", selection: $ratingSystem) {
                    ForEach(RatingSystem.allCases, id: \.self) { system in
                        Text(system.rawValue).tag(system)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.vertical, 10)

                if ratingSystem != .none {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Enter your \(ratingSystem.rawValue) rating")
                            .font(.caption)
                            .foregroundStyle(Theme.sub)
                        
                        TextField(ratingSystem == .utr ? "e.g. 7.5" : "e.g. 4.0", text: $ratingValue)
                            .keyboardType(.decimalPad)
                            .padding()
                            .background(Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(isRatingValid || ratingValue.isEmpty ? Color.clear : Color.red.opacity(0.6), lineWidth: 1)
                            )
                        
                        Text(ratingSystem == .utr ? "Range: 1 - 16.5" : "Range: 1.5 - 7")
                            .font(.caption2)
                            .foregroundStyle(isRatingValid || ratingValue.isEmpty ? Theme.sub : .red)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                Spacer()

                NextButton(action: onNext)
                    .disabled(!isRatingValid && ratingSystem != .none)
                    .opacity(!isRatingValid && ratingSystem != .none ? 0.5 : 1.0)
            }
            .padding()
            .animation(.easeInOut, value: ratingSystem)
        }
    }
}

// MARK: - Step 2: Skill Level

private struct SkillLevelStep: View {
    @Binding var age: String
    @Binding var shotCount: Int
    @Binding var hasStrongServe: Bool
    @Binding var usesSpin: Bool
    @Binding var knowsKickServe: Bool
    @Binding var organizedPlay: OrganizedFrequency
    @Binding var playStyle: PlayStyle
    var onNext: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                OnboardingHeader(step: 2, total: 3, title: "Tell us about your game")

                VStack(spacing: 14) {
                    
                    // Age
                    OnboardingCard {
                        HStack {
                            Text("Age")
                                .foregroundStyle(Theme.text)
                            Spacer()
                            TextField("e.g. 21", text: $age)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 80)
                                .foregroundStyle(Theme.purple)
                        }
                    }

                    // Rally count
                    OnboardingCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("How many shots can you rally consistently?")
                                .foregroundStyle(Theme.text)
                                .fixedSize(horizontal: false, vertical: true)
                            
                            HStack {
                                Text(shotCount == 10 ? "10+" : "\(shotCount)")
                                    .font(.title2.bold())
                                    .foregroundStyle(Theme.purple)
                                    .frame(width: 42, alignment: .leading)
                                
                                Slider(value: Binding(
                                    get: { Double(shotCount) },
                                    set: { shotCount = Int($0) }
                                ), in: 1...10, step: 1)
                                .tint(Theme.purple)
                            }
                        }
                    }

                    // Tennis specific toggles
                    OnboardingCard {
                        VStack(spacing: 16) {
                            Toggle("Do you have a consistent and strong serve?", isOn: $hasStrongServe)
                                .tint(Theme.purple)
                            
                            Divider()
                            
                            Toggle("Do you use spin (e.g. top, back, side)?", isOn: $usesSpin)
                                .tint(Theme.purple)
                            
                            Divider()
                            
                            Toggle("Do you know what a kick serve is?", isOn: $knowsKickServe)
                                .tint(Theme.purple)
                        }
                        .foregroundStyle(Theme.text)
                    }

                    // Organized Play
                    OnboardingCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Have you played in organized matches/tournaments?")
                                .foregroundStyle(Theme.text)
                                .fixedSize(horizontal: false, vertical: true)
                            
                            Picker("", selection: $organizedPlay) {
                                ForEach(OrganizedFrequency.allCases, id: \.self) { freq in
                                    Text(freq.rawValue).tag(freq)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                    }

                    // Fun vs Comp
                    OnboardingCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Are you looking for social or competitive play?")
                                .foregroundStyle(Theme.text)
                                .fixedSize(horizontal: false, vertical: true)
                            
                            Picker("", selection: $playStyle) {
                                ForEach(PlayStyle.allCases, id: \.self) { style in
                                    Text(style.rawValue).tag(style)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                    }

                    NextButton(action: onNext)
                        .padding(.top, 8)
                }
                .padding()
            }
        }
    }
}

// MARK: - Step 3: Final / Save

private struct FinalStep: View {
    var saving: Bool
    var saveError: String?
    var onSave: () -> Void

    var body: some View {
        VStack(spacing: 32) {
            Spacer()

            VStack(spacing: 12) {
                Image(systemName: "tennis.racket")
                    .font(.system(size: 64))
                    .foregroundStyle(Theme.gold)

                Text("You're all set!")
                    .font(.title.bold())
                    .foregroundStyle(Theme.purple)

                Text("We'll calculate your starting rating based on your profile.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.sub)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }

            Spacer()

            VStack(spacing: 12) {
                if let err = saveError {
                    Text(err)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }

                Button(action: onSave) {
                    HStack {
                        if saving {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Text("Generate Profile")
                                .font(.headline)
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(saving ? Theme.purple.opacity(0.6) : Theme.purple)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .disabled(saving)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 48)
        }
        .padding()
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
                        .fill(i == step ? Theme.purple : Theme.purple.opacity(0.2))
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

private struct OnboardingCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

private struct NextButton: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Continue")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(Theme.purple)
                .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }
}
