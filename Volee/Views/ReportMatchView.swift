//
//  ReportMatchView.swift
//  Volee
//
//  Created by Claude on 3/25/26.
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

    private let repo = MatchRepository()

    private var winner: UUID {
        iWon ? myUserId : opponentId
    }

    private var opponentId: UUID {
        challenge.from_user == myUserId ? challenge.to_user : challenge.from_user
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

                        // Error
                        if let err = submitError {
                            Text(err)
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                        }

                        // Submit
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
    }

    private func submit() async {
        isSubmitting = true
        defer { isSubmitting = false }

        do {
            try await repo.reportResult(
                challengeId: challenge.id,
                winner: winner,
                score: score.trimmingCharacters(in: .whitespaces)
            )
            submitError = nil
            onReported()
            dismiss()
        } catch {
            submitError = error.localizedDescription
        }
    }
}
