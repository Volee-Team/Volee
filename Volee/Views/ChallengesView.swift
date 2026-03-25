//
//  ChallengesView.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI

struct ChallengesView: View {
    @ObservedObject var auth: AuthViewModel

    @State private var challenges: [Challenge] = []
    @State private var profiles: [UUID: String] = [:]
    @State private var isLoading = false
    @State private var loadError: String?

    private let repo = ChallengeRepository()
    private let profileRepo = ProfileRepository()

    private var userId: UUID? { auth.userId }

    private var received: [Challenge] {
        challenges.filter { $0.to_user == userId }
    }

    private var sent: [Challenge] {
        challenges.filter { $0.from_user == userId }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()

                if isLoading && challenges.isEmpty {
                    ProgressView("Loading challenges…")
                        .foregroundStyle(Theme.sub)
                } else if challenges.isEmpty && loadError == nil {
                    VStack(spacing: 12) {
                        Image(systemName: "bolt.slash")
                            .font(.system(size: 32))
                            .foregroundStyle(Theme.sub)
                        Text("No challenges yet")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.sub)
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {

                            if let err = loadError {
                                Text(err)
                                    .font(.footnote)
                                    .foregroundStyle(.red)
                                    .padding(.horizontal)
                            }

                            if !received.isEmpty {
                                challengeSection("Received")
                                ForEach(received) { c in
                                    NavigationLink {
                                        ChallengeDetailView(
                                            challenge: c,
                                            opponentName: opponentName(for: c),
                                            isReceived: true,
                                            onAccept: { Task { await accept(c) } },
                                            onDecline: { Task { await decline(c) } }
                                        )
                                    } label: {
                                        ChallengeRow(
                                            challenge: c,
                                            opponentName: opponentName(for: c),
                                            isReceived: true,
                                            onAccept: { Task { await accept(c) } },
                                            onDecline: { Task { await decline(c) } }
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            if !sent.isEmpty {
                                challengeSection("Sent")
                                ForEach(sent) { c in
                                    NavigationLink {
                                        ChallengeDetailView(
                                            challenge: c,
                                            opponentName: opponentName(for: c),
                                            isReceived: false,
                                            onAccept: {},
                                            onDecline: {},
                                            onCancel: { Task { await cancel(c) } }
                                        )
                                    } label: {
                                        ChallengeRow(
                                            challenge: c,
                                            opponentName: opponentName(for: c),
                                            isReceived: false,
                                            onAccept: {},
                                            onDecline: {}
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            Spacer(minLength: 24)
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 8)
                    }
                    .refreshable { await loadChallenges() }
                }
            }
            .navigationTitle("Challenges")
        }
        .task { await loadChallenges() }
    }

    // MARK: - Helpers

    private func challengeSection(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.sub)
            .textCase(.uppercase)
            .tracking(1.2)
            .padding(.top, 6)
    }

    private func opponentName(for challenge: Challenge) -> String {
        let opponentId = challenge.from_user == userId ? challenge.to_user : challenge.from_user
        return profiles[opponentId] ?? "Player"
    }

    // MARK: - Data

    private func loadChallenges() async {
        guard let uid = userId else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            challenges = try await repo.fetchMyChallenges(userId: uid)
            let opponentIds = Set(challenges.map { $0.from_user == uid ? $0.to_user : $0.from_user })
            for id in opponentIds where profiles[id] == nil {
                if let profile = try? await profileRepo.fetchMyProfile(userId: id) {
                    profiles[id] = profile.display_name
                }
            }
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func accept(_ challenge: Challenge) async {
        do {
            try await repo.acceptChallenge(id: challenge.id)
            await loadChallenges()
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func decline(_ challenge: Challenge) async {
        do {
            try await repo.declineChallenge(id: challenge.id)
            await loadChallenges()
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func cancel(_ challenge: Challenge) async {
        do {
            try await repo.cancelChallenge(id: challenge.id)
            await loadChallenges()
        } catch {
            loadError = error.localizedDescription
        }
    }
}

// MARK: - Challenge Row

private struct ChallengeRow: View {
    let challenge: Challenge
    let opponentName: String
    let isReceived: Bool
    let onAccept: () -> Void
    let onDecline: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(opponentName)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.text)

                    Text(challenge.sport.capitalized)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.sub)
                }

                Spacer()

                StatusBadge(status: challenge.status)
            }

            if let message = challenge.message, !message.isEmpty {
                Text(message)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.text.opacity(0.8))
            }

            if let date = challenge.scheduled_for {
                HStack(spacing: 4) {
                    Image(systemName: "calendar")
                        .font(.system(size: 11))
                    Text(date, style: .date)
                    Text("at")
                    Text(date, style: .time)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.sub)
            }

            if isReceived && challenge.isPending {
                HStack(spacing: 10) {
                    Button(action: onAccept) {
                        Text("Accept")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .foregroundStyle(.white)
                            .background(Theme.purple)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    Button(action: onDecline) {
                        Text("Decline")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .foregroundStyle(Theme.text)
                            .background(Theme.bg)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(Theme.sub.opacity(0.3), lineWidth: 1)
                            )
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.gold.opacity(0.12), lineWidth: 1)
        )
    }
}

// MARK: - Status Badge

private struct StatusBadge: View {
    let status: String

    var body: some View {
        Text(status.capitalized)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(foregroundColor)
            .background(backgroundColor)
            .clipShape(Capsule())
    }

    private var foregroundColor: Color {
        switch status {
        case "accepted": return .green
        case "declined": return .red
        default: return Theme.gold
        }
    }

    private var backgroundColor: Color {
        switch status {
        case "accepted": return .green.opacity(0.12)
        case "declined": return .red.opacity(0.12)
        default: return Theme.gold.opacity(0.14)
        }
    }
}
