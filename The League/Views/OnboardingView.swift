//
//  OnboardingView.swift
//  The League
//

import SwiftUI

// MARK: - Supporting Types

enum PlayerTrack: String, CaseIterable {
    case recreational = "Recreational"
    case tournament = "Tournament"
    
    var description: String {
        switch self {
        case .recreational: return "I mostly want to play socially and hit casually"
        case .tournament: return "I compete regularly and train to win matches."
        }
    }
}

enum BallType: String, CaseIterable {
    case orange = "Orange ball"
    case green = "Green ball"
    case yellow = "Yellow ball (Real ball)"
}

enum RallyLength: String, CaseIterable {
    case short = "1-3 shots"
    case medium = "4-10 shots"
    case long = "10+ shots"
}

enum ServeQuality: String, CaseIterable {
    case working = "Still working on it"
    case consistent = "Consistent, but not a weapon"
    case weapon = "It's a weapon"
}

enum TopspinSkill: String, CaseIterable {
    case none = "I don't use spin"
    case sometimes = "I use it sometimes"
    case weapon = "I use spin as a weapon"
}

enum MatchExperience: String, CaseIterable {
    case none = "No matches yet"
    case practice = "Practice matches only"
    case someTournaments = "2-5 tournaments"
    case regularTournaments = "6+ tournaments"
}

enum RatingSystem: String, CaseIterable {
    case none = "No rating"
    case utr = "UTR"
    case usta = "USTA"
}

// MARK: - Main Onboarding Container

struct OnboardingView: View {
    @ObservedObject var auth: AuthViewModel
    var onComplete: () -> Void

    @State private var step = 0

    // Step 1: Basic Info
    @State private var displayName = ""

    // Step 2: The Track & Rating
    @State private var playerTrack: PlayerTrack = .recreational
    @State private var ratingSystem: RatingSystem = .none
    @State private var ratingValue = ""

    // Step 3: Player Details
    @State private var age = ""
    @State private var ballType: BallType = .yellow
    @State private var rallyLength: RallyLength = .medium
    @State private var serveQuality: ServeQuality = .working
    @State private var knowsKickServe = false
    @State private var topspinSkill: TopspinSkill = .none
    @State private var matchExperience: MatchExperience = .none
    
    // Step 4: Final (Bio)
    @State private var bio = ""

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
                NameStep(
                    displayName: $displayName,
                    onNext: { step = 2 }
                )
            case 2:
                TrackAndRatingStep(
                    playerTrack: $playerTrack,
                    ratingSystem: $ratingSystem,
                    ratingValue: $ratingValue,
                    onNext: { step = 3 }
                )
            case 3:
                SkillLevelStep(
                    age: $age,
                    ballType: $ballType,
                    rallyLength: $rallyLength,
                    serveQuality: $serveQuality,
                    knowsKickServe: $knowsKickServe,
                    topspinSkill: $topspinSkill,
                    matchExperience: $matchExperience,
                    onNext: { step = 4 }
                )
            case 4:
                FinalStep(
                    bio: $bio,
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

        // Convert UI text to numbers
        let parsedAge = Int(age)
        let parsedRating = ratingSystem == .none ? nil : Double(ratingValue)
        let systemString = ratingSystem == .none ? nil : ratingSystem.rawValue
        
        // Clean text inputs
        let finalName = displayName.trimmingCharacters(in: .whitespaces).isEmpty ? (auth.email.isEmpty ? "New Player" : auth.email) : displayName
        let finalBio = bio.trimmingCharacters(in: .whitespaces).isEmpty ? nil : bio

        // Run the sorting algorithm
        let assignedDivision = RatingEngine.calculateDivision(
            ballType: ballType.rawValue,
            track: playerTrack.rawValue,
            serve: serveQuality.rawValue,
            experience: matchExperience.rawValue
        )
        let startingRating = RatingEngine.calculateStartingRating(for: assignedDivision)

        do {
            try await repo.upsertMyProfile(
                userId: uid,
                displayName: finalName,
                sport: "tennis",
                bio: finalBio,
                ratingSystem: systemString,
                importedRating: parsedRating,
                age: parsedAge,
                playerTrack: playerTrack.rawValue,
                ballType: ballType.rawValue,
                rallyLength: rallyLength.rawValue,
                serveQuality: serveQuality.rawValue,
                knowsKickServe: knowsKickServe,
                topspinSkill: topspinSkill.rawValue,
                matchExperience: matchExperience.rawValue,
                division: assignedDivision.rawValue,
                currentRating: startingRating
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
            NextButton(action: onNext, title: "Get Started")
                .padding(.horizontal, 32)
                .padding(.bottom, 48)
        }
        .padding()
    }
}

// MARK: - Step 1: Name Setup

private struct NameStep: View {
    @Binding var displayName: String
    var onNext: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 1, total: 4, title: "What's your name?")

            ScrollView {
                VStack(spacing: 20) {
                    OnboardingCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Display Name")
                                .font(.headline)
                                .foregroundStyle(Theme.text)
                            
                            TextField("Enter your name", text: $displayName)
                                .padding()
                                .background(Color(.systemGray6))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                .padding()
            }
            
            NextButton(action: onNext, title: "Continue")
                .disabled(displayName.trimmingCharacters(in: .whitespaces).isEmpty)
                .opacity(displayName.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : 1.0)
                .padding(.horizontal, 32)
                .padding(.bottom, 24)
        }
    }
}

// MARK: - Step 2: Track & Rating

private struct TrackAndRatingStep: View {
    @Binding var playerTrack: PlayerTrack
    @Binding var ratingSystem: RatingSystem
    @Binding var ratingValue: String
    var onNext: () -> Void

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
            OnboardingHeader(step: 2, total: 4, title: "Your Tennis Journey")

            ScrollView {
                VStack(spacing: 20) {
                    
                    OnboardingCard {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Which describes you best?")
                                .font(.headline)
                                .foregroundStyle(Theme.text)
                            
                            VStack(spacing: 12) {
                                ForEach(PlayerTrack.allCases, id: \.self) { track in
                                    Button(action: { playerTrack = track }) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack {
                                                Text(track.rawValue).font(.system(size: 16, weight: .semibold))
                                                Spacer()
                                                if playerTrack == track {
                                                    Image(systemName: "checkmark.circle.fill")
                                                        .foregroundStyle(Theme.purple)
                                                }
                                            }
                                            Text(track.description)
                                                .font(.caption)
                                                .foregroundStyle(Theme.sub)
                                                .multilineTextAlignment(.leading)
                                        }
                                        .padding()
                                        .background(playerTrack == track ? Theme.purple.opacity(0.1) : Color.clear)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12)
                                                .stroke(playerTrack == track ? Theme.purple : Theme.sub.opacity(0.3), lineWidth: 1)
                                        )
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    OnboardingCard {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Do you have a rating?")
                                .font(.headline)
                                .foregroundStyle(Theme.text)
                            
                            Picker("", selection: $ratingSystem) {
                                ForEach(RatingSystem.allCases, id: \.self) { sys in
                                    Text(sys.rawValue).tag(sys)
                                }
                            }
                            .pickerStyle(.segmented)
                            
                            if ratingSystem != .none {
                                VStack(alignment: .leading, spacing: 8) {
                                    TextField(ratingSystem == .utr ? "Enter UTR (e.g. 4.5)" : "Enter USTA (e.g. 4.0)", text: $ratingValue)
                                        .keyboardType(.decimalPad)
                                        .padding()
                                        .background(Color(.systemGray6))
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12)
                                                .stroke(isRatingValid || ratingValue.isEmpty ? Color.clear : Color.red.opacity(0.6), lineWidth: 1)
                                        )
                                    
                                    Text(ratingSystem == .utr ? "Range: 1.0 - 16.5" : "Range: 1.5 - 7.0")
                                        .font(.caption2)
                                        .foregroundStyle(isRatingValid || ratingValue.isEmpty ? Theme.sub : .red)
                                }
                                .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                        }
                    }
                }
                .padding()
            }
            
            NextButton(action: onNext, title: "Continue")
                .disabled(!isRatingValid && ratingSystem != .none)
                .opacity(!isRatingValid && ratingSystem != .none ? 0.5 : 1.0)
                .padding(.horizontal, 32)
                .padding(.bottom, 24)
        }
    }
}

// MARK: - Step 3: Skill Level

private struct SkillLevelStep: View {
    @Binding var age: String
    @Binding var ballType: BallType
    @Binding var rallyLength: RallyLength
    @Binding var serveQuality: ServeQuality
    @Binding var knowsKickServe: Bool
    @Binding var topspinSkill: TopspinSkill
    @Binding var matchExperience: MatchExperience
    var onNext: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: 3, total: 4, title: "Player Details")

            ScrollView {
                VStack(spacing: 14) {
                    
                    OnboardingCard {
                        HStack {
                            Text("How old are you?")
                                .foregroundStyle(Theme.text)
                            Spacer()
                            TextField("Age", text: $age)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 60)
                                .padding(8)
                                .background(Color(.systemGray6))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }

                    DropdownCard(title: "What ball do you normally play with?", selection: $ballType)
                    DropdownCard(title: "How many shots can you rally consistently?", selection: $rallyLength)
                    DropdownCard(title: "How is your serve?", selection: $serveQuality)
                    
                    OnboardingCard {
                        Toggle("Do you know what a kick serve is?", isOn: $knowsKickServe)
                            .tint(Theme.purple)
                            .foregroundStyle(Theme.text)
                    }

                    DropdownCard(title: "Do you use spin?", selection: $topspinSkill)
                    DropdownCard(title: "What is your match experience?", selection: $matchExperience)
                }
                .padding()
            }

            NextButton(action: onNext, title: "Continue")
                .disabled(age.isEmpty)
                .opacity(age.isEmpty ? 0.5 : 1.0)
                .padding(.horizontal, 32)
                .padding(.bottom, 24)
        }
    }
}

// MARK: - Step 4: Final / Save

private struct FinalStep: View {
    @Binding var bio: String
    var saving: Bool
    var saveError: String?
    var onSave: () -> Void

    var body: some View {
        VStack(spacing: 32) {
            Spacer()

            VStack(spacing: 24) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Theme.gold, Theme.gold.opacity(0.6)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 140, height: 140)
                        .shadow(color: Theme.gold.opacity(0.3), radius: 15, x: 0, y: 8)
                    
                    Image(systemName: "figure.tennis")
                        .font(.system(size: 70))
                        .foregroundStyle(.white)
                        .offset(x: 5, y: -5)
                }
                .padding(.bottom, 8)

                Text("Profile Complete")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(Theme.purple)

                Text("We've calibrated your starting rating. Tell your opponents a bit about yourself.")
                    .font(.body)
                    .foregroundStyle(Theme.sub)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            
            OnboardingCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Add a Bio (Optional)")
                        .font(.headline)
                        .foregroundStyle(Theme.text)
                    
                    TextField("I'm looking for hitting partners on weekends...", text: $bio, axis: .vertical)
                        .lineLimit(3...6)
                        .padding()
                        .background(Color(.systemGray6))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(.horizontal)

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
                            ProgressView().tint(.white)
                        } else {
                            Text("Done")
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
        .padding(.top, 24)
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
        .padding(.horizontal)
        .padding(.top, 16)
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
            .shadow(color: .black.opacity(0.03), radius: 5, x: 0, y: 2)
    }
}

private struct DropdownCard<T: CaseIterable & Hashable & RawRepresentable>: View where T.RawValue == String {
    let title: String
    @Binding var selection: T
    
    var body: some View {
        OnboardingCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .foregroundStyle(Theme.text)
                    .font(.subheadline)
                
                Menu {
                    ForEach(Array(T.allCases), id: \.self) { item in
                        Button(item.rawValue) { selection = item }
                    }
                } label: {
                    HStack {
                        Text(selection.rawValue)
                            .foregroundStyle(Theme.purple)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption)
                            .foregroundStyle(Theme.sub)
                    }
                    .padding()
                    .background(Color(.systemGray6))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }
}

private struct NextButton: View {
    var action: () -> Void
    var title: String

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(Theme.purple)
                .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }
}
