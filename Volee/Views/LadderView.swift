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
    @State private var sportFilter: String? = "tennis"
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var challengeTarget: NearbyPlayer?

    // Search
    @State private var searchQuery = ""
    @State private var searchResults: [Profile] = []
    @State private var searchTask: Task<Void, Never>?
    @State private var isSearching = false

    private let repo = ProfileRepository()
    private var userId: UUID? { auth.userId }

    // Season 1 started March 1, 2026 — resets every 4 months
    private var seasonEndDate: Date {
        let cal = Calendar.current
        let start = DateComponents(calendar: cal, year: 2026, month: 3, day: 1).date!
        let now = Date()
        let monthsElapsed = cal.dateComponents([.month], from: start, to: now).month ?? 0
        let currentSeason = monthsElapsed / 4
        return cal.date(byAdding: .month, value: (currentSeason + 1) * 4, to: start)!
    }

    private var daysUntilReset: Int {
        max(0, Calendar.current.dateComponents([.day], from: Date(), to: seasonEndDate).day ?? 0)
    }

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

    /// Filtered ladder list based on search query
    private var filteredPlayers: [Profile] {
        let q = searchQuery.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return players }
        return players.filter { $0.display_name.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Search bar
                LadderSearchBar(query: $searchQuery, onClear: {
                    searchQuery = ""
                    searchResults = []
                    isSearching = false
                })
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 4)

                ZStack {
                    Theme.bg.ignoresSafeArea()

                    if isSearching && !searchQuery.isEmpty {
                        // Search results
                        ladderSearchResults
                    } else if isLoading && players.isEmpty {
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

                                // Season info banner
                                HStack(spacing: 10) {
                                    Image(systemName: "calendar.circle.fill")
                                        .font(.system(size: 16))
                                        .foregroundStyle(Theme.gold)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text("Season 1")
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundStyle(Theme.text)
                                            Text("·")
                                                .foregroundStyle(Theme.sub.opacity(0.5))
                                            Text("Ends \(seasonEndDate, format: .dateTime.month(.abbreviated).day().year())")
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(Theme.gold)
                                        }
                                        Text("Resets in \(daysUntilReset) days. Your position carries over.")
                                            .font(.system(size: 11))
                                            .foregroundStyle(Theme.sub)
                                    }
                                    Spacer()
                                }
                                .padding(12)
                                .background(Theme.gold.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.gold.opacity(0.2), lineWidth: 1))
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

                                // Tier eligibility note
                                if let me = myProfile {
                                    TierEligibilityNote(profile: me)
                                        .padding(.horizontal, 18)
                                }

                                // Player list (filtered if typing, full if not)
                                let displayPlayers = filteredPlayers
                                VStack(spacing: 8) {
                                    ForEach(Array(displayPlayers.enumerated()), id: \.element.id) { index, player in
                                        // Show real rank from full list, not filtered index
                                        let realRank = (players.firstIndex(where: { $0.id == player.id }) ?? index) + 1
                                        let eligible = canChallenge(player: player)
                                        NavigationLink(value: player.id) {
                                            LadderRow(
                                                player: player,
                                                rank: realRank,
                                                isMe: player.id == userId,
                                                canChallenge: eligible,
                                                onChallenge: (player.id != userId && eligible) ? {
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
            }
            .background(Theme.bg)
            .navigationTitle("Ladder")
            .navigationDestination(for: UUID.self) { playerId in
                PlayerProfileView(playerId: playerId, auth: auth)
            }
        }
        .task { await loadPlayers() }
        .onChange(of: sportFilter) { _, _ in
            Task { await loadPlayers() }
        }
        .onChange(of: searchQuery) { _, newValue in
            performSearch(newValue)
        }
        .sheet(item: $challengeTarget) { player in
            if let uid = userId {
                SendChallengeView(player: player, myUserId: uid) {
                    // challenge sent
                }
            }
        }
    }

    // MARK: - Tier Eligibility Logic

    /// Players can challenge anyone in their own tier.
    /// If their rating is in the lower 15 of their tier range (e.g. 300-314 for Tier 3),
    /// they can also challenge the tier below.
    /// If their rating is in the upper 15 (e.g. 385-399 for Tier 3),
    /// they can also challenge the tier above.
    private func canChallenge(player: Profile) -> Bool {
        guard let me = myProfile, player.id != userId else { return false }
        return challengeEligible(myTier: me.tier ?? 1, myRating: me.rating,
                                  theirTier: player.tier ?? 1)
    }

    private func challengeEligible(myTier: Int, myRating: Int, theirTier: Int) -> Bool {
        if myTier == theirTier { return true }

        let myTierMin = (myTier - 1) * 100 + 100  // e.g. Tier 3 → 300
        let myTierMax = myTierMin + 99             // e.g. 399

        // Upper edge: can challenge the tier above
        if theirTier == myTier + 1 && myRating >= myTierMax - 14 { return true }

        // Lower edge: can challenge the tier below
        if theirTier == myTier - 1 && myRating <= myTierMin + 14 { return true }

        return false
    }

    // MARK: - Search Results

    @ViewBuilder
    private var ladderSearchResults: some View {
        if searchResults.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "person.slash")
                    .font(.system(size: 32))
                    .foregroundStyle(Theme.sub)
                Text("No players found")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.sub)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(searchResults) { profile in
                        NavigationLink(value: profile.id) {
                            LadderSearchRow(profile: profile, isMe: profile.id == userId)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
            }
        }
    }

    // MARK: - Data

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

    private func performSearch(_ query: String) {
        searchTask?.cancel()
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else {
            searchResults = []
            isSearching = false
            return
        }

        // First filter local ladder instantly
        isSearching = true

        // Also search server for players not on the ladder
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            do {
                searchResults = try await repo.searchPlayers(query: q)
            } catch {
                if !Task.isCancelled {
                    print("Ladder search error: \(error)")
                }
            }
        }
    }
}

// MARK: - Ladder Search Bar

private struct LadderSearchBar: View {
    @Binding var query: String
    var onClear: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.sub)
            TextField("Search players...", text: $query)
                .font(.system(size: 16))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

            if !query.isEmpty {
                Button(action: onClear) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.sub)
                }
            }
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Theme.gold.opacity(0.12), lineWidth: 1)
        )
    }
}

// MARK: - Ladder Search Result Row

private struct LadderSearchRow: View {
    let profile: Profile
    let isMe: Bool

    var body: some View {
        HStack(spacing: 14) {
            AvatarView(url: profile.avatar_url, size: 44, name: profile.display_name)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(profile.display_name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    if isMe {
                        Text("You")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.purple)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.purple.opacity(0.12))
                            .clipShape(Capsule())
                    }
                }
                HStack(spacing: 8) {
                    Text("V-Rating: \(profile.rating)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.sub)
                    if let tier = profile.tier {
                        Text("Tier \(tier)")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .foregroundStyle(Theme.purple)
                            .background(Theme.purple.opacity(0.10))
                            .clipShape(Capsule())
                    }
                }
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.sub)
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.gold.opacity(0.12), lineWidth: 1)
        )
    }
}

// MARK: - Tier Eligibility Note

private struct TierEligibilityNote: View {
    let profile: Profile

    private var tier: Int { profile.tier ?? 1 }
    private var tierMin: Int { (tier - 1) * 100 + 100 }
    private var tierMax: Int { tierMin + 99 }

    private var isNearTop: Bool { profile.rating >= tierMax - 14 }
    private var isNearBottom: Bool { profile.rating <= tierMin + 14 }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 13))
                .foregroundStyle(Theme.purple)
            Text(noteText)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.sub)
        }
        .padding(10)
        .background(Theme.purple.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var noteText: String {
        if isNearTop && tier < 6 {
            return "You're near the top of Tier \(tier). You can challenge Tier \(tier + 1) players."
        } else if isNearBottom && tier > 1 {
            return "You're near the bottom of Tier \(tier). You can challenge Tier \(tier - 1) players."
        } else {
            return "You can challenge any player in Tier \(tier) (V-Rating \(tierMin)-\(tierMax))."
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
        if tens == 1        { suffix = "th" }
        else if ones == 1   { suffix = "st" }
        else if ones == 2   { suffix = "nd" }
        else if ones == 3   { suffix = "rd" }
        else                { suffix = "th" }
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
    let canChallenge: Bool
    let onChallenge: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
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

            AvatarView(url: player.avatar_url, size: 36, name: player.display_name)

            VStack(alignment: .leading, spacing: 2) {
                Text(player.display_name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)
                HStack(spacing: 6) {
                    Text(player.sport.capitalized)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.sub)
                    if let tier = player.tier {
                        Text("Tier \(tier)")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .foregroundStyle(Theme.purple)
                            .background(Theme.purple.opacity(0.10))
                            .clipShape(Capsule())
                    }
                }
            }

            Spacer()

            if !isMe {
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
                } else {
                    Text("Tier \(player.tier ?? 1)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.sub.opacity(0.5))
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
