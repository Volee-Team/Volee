//
//  LadderView.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI

struct LadderView: View {
    @ObservedObject var auth: AuthViewModel

    @State private var players: [Profile] = []
    @State private var sportFilter: String? = nil
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var challengeTarget: NearbyPlayer?

    private let repo = ProfileRepository()
    private var userId: UUID? { auth.userId }

    private var myRank: Int? {
        guard let uid = userId else { return nil }
        if let idx = players.firstIndex(where: { $0.id == uid }) {
            return idx + 1
        }
        return nil
    }

    private var myProfile: Profile? {
        guard let uid = userId else { return nil }
        return players.first { $0.id == uid }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()

                if isLoading && players.isEmpty {
                    ProgressView("Loading rankings…")
                        .foregroundStyle(Theme.sub)
                } else if players.isEmpty && loadError == nil {
                    VStack(spacing: 12) {
                        Image(systemName: "list.number")
                            .font(.system(size: 32))
                            .foregroundStyle(Theme.sub)
                        Text("No players ranked yet")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.sub)
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {

                            // Sport header
                            HStack(spacing: 8) {
                                Image(systemName: "tennis.racket")
                                    .foregroundStyle(Theme.purple)
                                Text("Tennis")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(Theme.text)
                            }
                            .padding(.horizontal, 18)
                            .padding(.top, 8)

                            if let err = loadError {
                                Text(err)
                                    .font(.footnote)
                                    .foregroundStyle(.red)
                                    .padding(.horizontal, 18)
                            }

                            // My rank pinned card
                            if let profile = myProfile, let rank = myRank {
                                MyRankCard(profile: profile, rank: rank, total: players.count)
                                    .padding(.horizontal, 18)
                            }

                            // Player list
                            VStack(spacing: 8) {
                                ForEach(Array(players.enumerated()), id: \.element.id) { index, player in
                                    let rank = index + 1
                                    NavigationLink(value: player.id) {
                                        LadderRow(
                                            player: player,
                                            rank: rank,
                                            isMe: player.id == userId,
                                            onChallenge: player.id != userId ? {
                                                challengeTarget = NearbyPlayer(
                                                    id: player.id,
                                                    display_name: player.display_name,
                                                    sport: player.sport,
                                                    rating: player.rating,
                                                    avatar_url: player.avatar_url,
                                                    distance_miles: 0
                                                )
                                            } : nil
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 18)

                            Spacer(minLength: 24)
                        }
                    }
                    .refreshable { await loadPlayers() }
                }
            }
            .navigationTitle("Ladder")
            .navigationDestination(for: UUID.self) { playerId in
                PlayerProfileView(playerId: playerId, auth: auth)
            }
        }
        .task { await loadPlayers() }
        .onChange(of: sportFilter) { _, _ in
            Task { await loadPlayers() }
        }
        .sheet(item: $challengeTarget) { player in
            if let uid = userId {
                SendChallengeView(player: player, myUserId: uid) {
                    // challenge sent
                }
            }
        }
    }

    private func loadPlayers() async {
        isLoading = true
        defer { isLoading = false }
        do {
            players = try await repo.fetchRankedProfiles(sport: sportFilter)
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }
}

// MARK: - My Rank Card

private struct MyRankCard: View {
    let profile: Profile
    let rank: Int
    let total: Int

    var body: some View {
        HStack(spacing: 14) {
            // Rank badge
            ZStack {
                Circle()
                    .fill(Theme.purple)
                    .frame(width: 44, height: 44)
                Text("#\(rank)")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(profile.display_name)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(ordinal(rank))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.sub)
            }

            Spacer()

            Text(rankLabel)
                .font(.system(size: 22))
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.purple.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.purple.opacity(0.25), lineWidth: 1)
        )
    }

    private func ordinal(_ n: Int) -> String {
        let suffix: String
        let ones = n % 10
        let tens = (n / 10) % 10
        if tens == 1 { suffix = "th" }
        else if ones == 1 { suffix = "st" }
        else if ones == 2 { suffix = "nd" }
        else if ones == 3 { suffix = "rd" }
        else { suffix = "th" }
        return "\(n)\(suffix) place"
    }

    private var rankLabel: String {
        switch rank {
        case 1: return "🥇"
        case 2: return "🥈"
        case 3: return "🥉"
        default: return ""
        }
    }
}

// MARK: - Ladder Row

private struct LadderRow: View {
    let player: Profile
    let rank: Int
    let isMe: Bool
    let onChallenge: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            // Rank number / medal
            ZStack {
                if rank <= 3 {
                    Text(medalEmoji)
                        .font(.system(size: 20))
                        .frame(width: 32)
                } else {
                    Text("\(rank)")
                        .font(.system(size: 15, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.sub)
                        .frame(width: 32)
                }
            }

            AvatarView(url: player.avatar_url, size: 36)

            VStack(alignment: .leading, spacing: 2) {
                Text(player.display_name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(player.sport.capitalized)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.sub)
            }

            Spacer()

            if let onChallenge {
                Button(action: onChallenge) {
                    Text("Challenge")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .foregroundStyle(Theme.purple)
                        .background(Theme.purple.opacity(0.10))
                        .clipShape(Capsule())
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isMe ? Theme.purple.opacity(0.06) : Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isMe ? Theme.purple.opacity(0.2) : Theme.gold.opacity(0.12), lineWidth: 1)
        )
    }

    private var medalEmoji: String {
        switch rank {
        case 1: return "🥇"
        case 2: return "🥈"
        case 3: return "🥉"
        default: return ""
        }
    }
}
