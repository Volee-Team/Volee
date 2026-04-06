//
//  ReportMatchView.swift
//
//  Created by Alex on 3/25/26.
//

import SwiftUI

struct ReportMatchView: View {
    let challenge: Challenge
    let myUserId: UUID
    let opponentName: String
    var onReported: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var iWon = true
    @State private var score = ""
    @State private var isSubmitting = false
    @State private var submitError: String?
    @State private var isUnranked = false

    private let repo = MatchRepository()
    private let profileRepo = ProfileRepository()

    private var winner: UUID { iWon ? myUserId : opponentId }

    private var opponentId: UUID {
        challenge.from_user == myUserId ? (challenge.to_user ?? myUserId) : challenge.from_user
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 20) {

                        // Match info
                        VStack(spacing: 6) {
                            Text("vs \(opponentName)")
                                .font(.title2.bold())
                                .foregroundStyle(Theme.text)
                            Text(challenge.sport.capitalized)
                                .font(.subheadline)
                                .foregroundStyle(Theme.sub)
                        }
                        .padding(.top, 8)

                        // Unranked banner
                        if isUnranked {
                            HStack(spacing: 10) {
                                Image(systemName: "globe")
                                    .font(.system(size: 15))
                                    .foregroundStyle(Theme.gold)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Unranked match")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(Theme.gold)
                                    Text("Different cities — result won't affect V-Ratings.")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.text.opacity(0.65))
                                }
                                Spacer()
                            }
                            .padding(14)
                            .background(Theme.gold.opacity(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Theme.gold.opacity(0.3), lineWidth: 1)
                            )
                        }

                        // Winner picker
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Who won?")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.sub)

                            Picker("Winner", selection: $iWon) {
                                Text("I Won").tag(true)
                                Text("\(opponentName) Won").tag(false)
                            }
                            .pickerStyle(.segmented)
                        }
                        .padding()
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        // Score
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Score")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.sub)

                            TextField("e.g. 6-4, 7-5", text: $score)
                                .padding(12)
                                .background(Theme.bg)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .padding()
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        if let err = submitError {
                            Text(err)
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                        }

                        Button(action: { Task { await submit() } }) {
                            HStack {
                                if isSubmitting {
                                    ProgressView().tint(.white)
                                } else {
                                    Text("Submit Result")
                                        .font(.headline)
                                }
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(isSubmitting ? Theme.purple.opacity(0.6) : Theme.purple)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .disabled(isSubmitting || score.trimmingCharacters(in: .whitespaces).isEmpty)
                        .padding(.top, 4)
                    }
                    .padding()
                }
            }
            .navigationTitle("Report Result")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .task { await loadCities() }
    }

    private func loadCities() async {
        async let myProfile = profileRepo.fetchMyProfile(userId: myUserId)
        async let oppProfile = profileRepo.fetchMyProfile(userId: opponentId)
        let myCity = (try? await myProfile)?.city ?? ""
        let oppCity = (try? await oppProfile)?.city ?? ""
        if !myCity.isEmpty, !oppCity.isEmpty {
            isUnranked = myCity.lowercased() != oppCity.lowercased()
        }
    }

    private func submit() async {
        isSubmitting = true
        defer { isSubmitting = false }

        let trimmedScore = score.trimmingCharacters(in: .whitespaces)

        do {
            if isUnranked {
                try await repo.reportUnrankedResult(
                    challengeId: challenge.id,
                    p1: challenge.from_user,
                    p2: challenge.to_user ?? myUserId,
                    winner: winner,
                    reportedBy: myUserId,
                    score: trimmedScore,
                    sport: challenge.sport
                )
            } else {
                try await repo.reportResult(
                    challengeId: challenge.id,
                    winner: winner,
                    score: trimmedScore
                )
            }
            submitError = nil
            onReported()
            dismiss()
        } catch {
            submitError = error.localizedDescription
        }
    }
}
