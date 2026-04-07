//
//  LadderView.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI

// MARK: - Ladder Scope

private enum LadderScope: String, CaseIterable {
    case tiers   = "Tiers"
    case city    = "City"
    case country = "Country"

    var icon: String {
        switch self {
        case .tiers:   return "square.grid.2x2.fill"
        case .city:    return "building.2.fill"
        case .country: return "globe"
        }
    }
}

// MARK: - Tier Metadata

private enum TierMeta {
    static func name(for tier: Int) -> String {
        switch tier {
        case 6: return "Legend"
        case 5: return "Champion"
        case 4: return "Elite"
        case 3: return "Competitor"
        case 2: return "Contender"
        default: return "Challenger"
        }
    }

    static func color(for tier: Int) -> Color {
        switch tier {
        case 6: return Color(red: 0.96, green: 0.77, blue: 0.19)   // Gold
        case 5: return Color(red: 0.47, green: 0.24, blue: 0.80)   // Purple
        case 4: return Color(red: 0.22, green: 0.56, blue: 0.95)   // Blue
        case 3: return Color(red: 0.18, green: 0.72, blue: 0.56)   // Teal
        case 2: return Color(red: 0.97, green: 0.55, blue: 0.20)   // Orange
        default: return Color(red: 0.58, green: 0.58, blue: 0.62)  // Gray
        }
    }

    static func icon(for tier: Int) -> String {
        switch tier {
        case 6: return "crown.fill"
        case 5: return "star.fill"
        case 4: return "bolt.fill"
        case 3: return "flame.fill"
        case 2: return "arrow.up.circle.fill"
        default: return "circle.fill"
        }
    }
}

// MARK: - LadderView

struct LadderView: View {
    @ObservedObject var auth: AuthViewModel

    @State private var players: [Profile] = []
    @State private var sportFilter: String? = "tennis"
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var challengeTarget: NearbyPlayer?
    @State private var scope: LadderScope = .tiers

    // Search
    @State private var searchQuery = ""
    @State private var searchResults: [Profile] = []
    @State private var searchTask: Task<Void, Never>?
    @State private var isSearching = false

    private let repo = ProfileRepository()
    private var userId: UUID? { auth.userId }

    // MARK: - Season

    // Season 1 started March 1, 2026 — resets every 4 months
    private var seasonEndDate: Date {
        let cal = Calendar.current
        let start = DateComponents(calendar: cal, year: 2026, month: 3, day: 1).date!
        let now = Date()
        let monthsElapsed = cal.dateComponents([.month], from: start, to: now).month ?? 0
        let currentSeason = monthsElapsed / 4
        return cal.date(byAdding: .month, value: (currentSeason + 1) * 4, to: start)!
    }

    private var currentSeasonNumber: Int {
        let cal = Calendar.current
        let start = DateComponents(calendar: cal, year: 2026, month: 3, day: 1).date!
        let monthsElapsed = cal.dateComponents([.month], from: start, to: Date()).month ?? 0
        return (monthsElapsed / 4) + 1
    }

    private var daysUntilReset: Int {
        max(0, Calendar.current.dateComponents([.day], from: Date(), to: seasonEndDate).day ?? 0)
    }

    // MARK: - Computed

    private var myProfile: Profile? {
        guard let uid = userId else { return nil }
        return players.first { $0.id == uid }
    }

    private var myRankInCountry: Int? {
        guard let uid = userId else { return nil }
        return (players.firstIndex(where: { $0.id == uid }).map { $0 + 1 })
    }

    private var myRankInCity: Int? {
        guard let uid = userId else { return nil }
        return (cityPlayers.firstIndex(where: { $0.id == uid }).map { $0 + 1 })
    }

    private var cityPlayers: [Profile] {
        guard let myCity = myProfile?.city, !myCity.isEmpty else { return [] }
        return players.filter { ($0.city ?? "").lowercased() == myCity.lowercased() }
    }

    /// Groups all players by tier, sorted highest tier first.
    private var tierGroups: [(tier: Int, players: [Profile])] {
        let grouped = Dictionary(grouping: players) { $0.tier ?? 1 }
        return (1...6).reversed().compactMap { tier -> (tier: Int, players: [Profile])? in
            guard let ps = grouped[tier], !ps.isEmpty else { return nil }
            return (tier: tier, players: ps.sorted { $0.rating > $1.rating })
        }
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {

                // Scope picker
                scopePicker
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 10)

                // Search bar
                LadderSearchBar(query: $searchQuery, onClear: {
                    searchQuery = ""
                    searchResults = []
                    isSearching = false
                })
                .padding(.horizontal, 18)
                .padding(.bottom, 8)

                ZStack {
                    Theme.bg.ignoresSafeArea()

                    if isLoading && players.isEmpty {
                        ProgressView("Loading rankings…")
                            .foregroundStyle(Theme.sub)
                    } else if isSearching && !searchQuery.isEmpty {
                        ladderSearchResults
                    } else {
                        switch scope {
                        case .tiers:   tiersContent
                        case .city:    cityContent
                        case .country: countryContent
                        }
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
        .onChange(of: sportFilter) { _, _ in Task { await loadPlayers() } }
        .onChange(of: searchQuery) { _, newValue in performSearch(newValue) }
        .sheet(item: $challengeTarget) { player in
            if let uid = userId {
                SendChallengeView(player: player, myUserId: uid) { }
            }
        }
    }

    // MARK: - Scope Picker

    private var scopePicker: some View {
        HStack(spacing: 0) {
            ForEach(LadderScope.allCases, id: \.self) { s in
                Button {
                    withAnimation(.spring(duration: 0.25)) { scope = s }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: s.icon)
                            .font(.system(size: 12, weight: .semibold))
                        Text(s.rawValue)
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(scope == s ? .white : Theme.sub)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(scope == s ? Theme.purple : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 13))
        .overlay(
            RoundedRectangle(cornerRadius: 13)
                .stroke(Theme.gold.opacity(0.18), lineWidth: 1)
        )
    }

    // MARK: - Tiers Content

    @ViewBuilder
    private var tiersContent: some View {
        let myTier = myProfile?.tier ?? 0
        let myGroup = tierGroups.first { $0.tier == myTier }

        if myGroup == nil && myProfile == nil {
            emptyState(icon: "square.grid.2x2", message: "No ranking data yet")
        } else if let group = myGroup {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {

                    // Tier identity header
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10)
                                .fill(TierMeta.color(for: group.tier).opacity(0.15))
                                .frame(width: 44, height: 44)
                            Image(systemName: TierMeta.icon(for: group.tier))
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(TierMeta.color(for: group.tier))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Your Tier")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.sub)
                            Text("Tier \(group.tier) · \(TierMeta.name(for: group.tier))")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(Theme.text)
                        }
                        Spacer()
                        Text("\(group.players.count) players")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sub)
                    }
                    .padding(14)
                    .background(TierMeta.color(for: group.tier).opacity(0.07))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(TierMeta.color(for: group.tier).opacity(0.3), lineWidth: 1.5)
                    )
                    .padding(.horizontal, 18)
                    .padding(.top, 12)

                    // Eligibility note
                    if let me = myProfile {
                        TierEligibilityNote(profile: me)
                            .padding(.horizontal, 18)
                    }

                    // Players in this tier only
                    TierSection(
                        tier: group.tier,
                        players: group.players,
                        userId: userId,
                        myProfile: myProfile,
                        showHeader: false
                    ) { player in
                        challengeTarget = makeNearbyPlayer(player)
                    }
                    .padding(.horizontal, 18)

                    Spacer(minLength: 24)
                }
            }
            .refreshable { await loadPlayers() }
        } else {
            emptyState(icon: "square.grid.2x2", message: "No players in your tier yet")
        }
    }

    // MARK: - City Content

    @ViewBuilder
    private var cityContent: some View {
        let myCity = myProfile?.city ?? ""
        if myCity.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "building.2")
                    .font(.system(size: 40))
                    .foregroundStyle(Theme.sub.opacity(0.35))
                Text("No city set")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text("Add your city in your profile\nto see local rankings.")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.sub)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if cityPlayers.isEmpty {
            emptyState(icon: "building.2", message: "No players in \(myCity) yet\nBe the first!")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {

                    // City header
                    HStack(spacing: 10) {
                        Image(systemName: "mappin.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(Theme.gold)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(myCity)
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(Theme.text)
                            Text("\(cityPlayers.count) ranked \(cityPlayers.count == 1 ? "player" : "players")")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.sub)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)

                    // My rank pinned
                    if let me = myProfile, let rank = myRankInCity {
                        MyRankCard(profile: me, rank: rank, total: cityPlayers.count, accentColor: Theme.gold)
                            .padding(.horizontal, 18)
                    }

                    // Player list
                    rankList(cityPlayers, scope: cityPlayers)
                        .padding(.horizontal, 18)

                    Spacer(minLength: 24)
                }
            }
            .refreshable { await loadPlayers() }
        }
    }

    // MARK: - Country Content

    @ViewBuilder
    private var countryContent: some View {
        if players.isEmpty && loadError == nil {
            emptyState(icon: "globe", message: "No players ranked yet")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {

                    // Country header
                    HStack(spacing: 10) {
                        Image(systemName: "globe")
                            .font(.system(size: 18))
                            .foregroundStyle(Theme.purple)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Global Rankings")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(Theme.text)
                            Text("\(players.count) ranked \(players.count == 1 ? "player" : "players")")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.sub)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)

                    // Season info banner
                    HStack(spacing: 10) {
                        Image(systemName: "calendar.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(Theme.gold)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("Season \(currentSeasonNumber)")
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

                    if let err = loadError {
                        Text(err)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .padding(.horizontal, 18)
                    }

                    // My rank pinned
                    if let me = myProfile, let rank = myRankInCountry {
                        MyRankCard(profile: me, rank: rank, total: players.count, accentColor: Theme.purple)
                            .padding(.horizontal, 18)
                    }

                    // Tier eligibility note
                    if let me = myProfile {
                        TierEligibilityNote(profile: me)
                            .padding(.horizontal, 18)
                    }

                    rankList(players, scope: players)
                        .padding(.horizontal, 18)

                    Spacer(minLength: 24)
                }
            }
            .refreshable { await loadPlayers() }
        }
    }

    // MARK: - Shared Player List (City / Country)

    @ViewBuilder
    private func rankList(_ list: [Profile], scope: [Profile]) -> some View {
        VStack(spacing: 8) {
            ForEach(list) { player in
                let rank = (scope.firstIndex(where: { $0.id == player.id }) ?? 0) + 1
                let eligible = canChallenge(player: player)
                NavigationLink(value: player.id) {
                    LadderRow(
                        player: player,
                        rank: rank,
                        isMe: player.id == userId,
                        canChallenge: eligible,
                        onChallenge: (player.id != userId && eligible) ? {
                            challengeTarget = makeNearbyPlayer(player)
                        } : nil
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Helpers

    private func makeNearbyPlayer(_ profile: Profile) -> NearbyPlayer {
        NearbyPlayer(
            id: profile.id,
            display_name: profile.display_name,
            sport: profile.sport,
            rating: profile.rating,
            avatar_url: profile.avatar_url,
            distance_miles: 0
        )
    }

    private func emptyState(icon: String, message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 36))
                .foregroundStyle(Theme.sub.opacity(0.35))
            Text(message)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.sub)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Challenge Eligibility

    private func canChallenge(player: Profile) -> Bool {
        guard let me = myProfile, player.id != userId else { return false }
        return challengeEligible(myTier: me.tier ?? 1, myRating: me.rating, theirTier: player.tier ?? 1)
    }

    private func challengeEligible(myTier: Int, myRating: Int, theirTier: Int) -> Bool {
        if myTier == theirTier { return true }
        let myTierMin = (myTier - 1) * 100 + 100
        let myTierMax = myTierMin + 99
        if theirTier == myTier + 1 && myRating >= myTierMax - 14 { return true }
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
        isSearching = true
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            do {
                searchResults = try await repo.searchPlayers(query: q)
            } catch {
                if !Task.isCancelled { print("Ladder search error: \(error)") }
            }
        }
    }
}

// MARK: - Tier Section

private struct TierSection: View {
    let tier: Int
    let players: [Profile]
    let userId: UUID?
    let myProfile: Profile?
    var showHeader: Bool = true
    var onChallenge: (Profile) -> Void

    private var tierColor: Color { TierMeta.color(for: tier) }
    private var tierName: String  { TierMeta.name(for: tier) }
    private var tierIcon: String  { TierMeta.icon(for: tier) }
    private var isMyTier: Bool    { myProfile?.tier == tier }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {

            // Tier header (hidden when used inside tiersContent which has its own header)
            if showHeader {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(tierColor.opacity(0.15))
                            .frame(width: 40, height: 40)
                        Image(systemName: tierIcon)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(tierColor)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Tier \(tier)")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(tierColor)
                            if isMyTier {
                                Text("YOUR TIER")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(tierColor)
                                    .clipShape(Capsule())
                            }
                        }
                        Text(tierName)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(Theme.text)
                    }

                    Spacer()

                    (Text("\(players.count)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tierColor)
                    + Text(" players")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.sub))
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isMyTier ? tierColor.opacity(0.10) : tierColor.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(tierColor.opacity(isMyTier ? 0.35 : 0.18), lineWidth: isMyTier ? 1.5 : 1)
                )
            }

            // Players in tier
            VStack(spacing: 7) {
                ForEach(Array(players.enumerated()), id: \.element.id) { idx, player in
                    let isMe = player.id == userId
                    let eligible = canChallengePlayer(player)
                    NavigationLink(value: player.id) {
                        TierLadderRow(
                            player: player,
                            tierRank: idx + 1,
                            isMe: isMe,
                            tierColor: tierColor,
                            onChallenge: (!isMe && eligible) ? { onChallenge(player) } : nil
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.leading, 8)
        }
    }

    private func canChallengePlayer(_ player: Profile) -> Bool {
        guard let me = myProfile, player.id != userId else { return false }
        let myTier = me.tier ?? 1
        let theirTier = player.tier ?? 1
        if myTier == theirTier { return true }
        let myTierMin = (myTier - 1) * 100 + 100
        let myTierMax = myTierMin + 99
        if theirTier == myTier + 1 && me.rating >= myTierMax - 14 { return true }
        if theirTier == myTier - 1 && me.rating <= myTierMin + 14 { return true }
        return false
    }
}

// MARK: - Tier Ladder Row

private struct TierLadderRow: View {
    let player: Profile
    let tierRank: Int
    let isMe: Bool
    let tierColor: Color
    let onChallenge: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            // Rank within tier
            Group {
                if tierRank <= 3 {
                    Text(medal)
                        .font(.system(size: 18))
                } else {
                    Text("\(tierRank)")
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.sub)
                }
            }
            .frame(width: 28, alignment: .center)

            AvatarView(url: player.avatar_url, size: 36, name: player.display_name)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(player.display_name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    if isMe {
                        Text("You")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(tierColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(tierColor.opacity(0.12))
                            .clipShape(Capsule())
                    }
                }
                Text("V-\(player.rating)")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
            }

            Spacer()

            if !isMe {
                if let onChallenge {
                    Button(action: onChallenge) {
                        Text("Challenge")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .foregroundStyle(tierColor)
                            .background(tierColor.opacity(0.10))
                            .clipShape(Capsule())
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(isMe ? tierColor.opacity(0.07) : Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(isMe ? tierColor.opacity(0.25) : Theme.gold.opacity(0.10), lineWidth: 1)
        )
    }

    private var medal: String {
        switch tierRank {
        case 1: return "🥇"
        case 2: return "🥈"
        case 3: return "🥉"
        default: return ""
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
                        Text("Tier \(tier) · \(TierMeta.name(for: tier))")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .foregroundStyle(TierMeta.color(for: tier))
                            .background(TierMeta.color(for: tier).opacity(0.10))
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

    private var tier: Int    { profile.tier ?? 1 }
    private var tierMin: Int { (tier - 1) * 100 + 100 }
    private var tierMax: Int { tierMin + 99 }
    private var isNearTop: Bool    { profile.rating >= tierMax - 14 }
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
            return "You can challenge any player in Tier \(tier) (V-Rating \(tierMin)–\(tierMax))."
        }
    }
}

// MARK: - My Rank Card

private struct MyRankCard: View {
    let profile: Profile
    let rank: Int
    let total: Int
    var accentColor: Color = Theme.purple

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(accentColor)
                    .frame(width: 44, height: 44)
                Text("#\(rank)")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(profile.display_name)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(ordinal(rank) + " of \(total)")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.sub)
            }

            Spacer()

            if rank <= 3 {
                Text(rankLabel)
                    .font(.system(size: 24))
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(accentColor.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(accentColor.opacity(0.25), lineWidth: 1)
        )
    }

    private func ordinal(_ n: Int) -> String {
        let ones = n % 10
        let tens = (n / 10) % 10
        let suffix: String
        if tens == 1            { suffix = "th" }
        else if ones == 1       { suffix = "st" }
        else if ones == 2       { suffix = "nd" }
        else if ones == 3       { suffix = "rd" }
        else                    { suffix = "th" }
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

// MARK: - Ladder Row (City / Country)

private struct LadderRow: View {
    let player: Profile
    let rank: Int
    let isMe: Bool
    let canChallenge: Bool
    let onChallenge: (() -> Void)?

    private var tierColor: Color { TierMeta.color(for: player.tier ?? 1) }

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if rank <= 3 {
                    Text(medal)
                        .font(.system(size: 20))
                } else {
                    Text("\(rank)")
                        .font(.system(size: 15, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.sub)
                }
            }
            .frame(width: 32, alignment: .center)

            AvatarView(url: player.avatar_url, size: 36, name: player.display_name)

            VStack(alignment: .leading, spacing: 2) {
                Text(player.display_name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)
                HStack(spacing: 6) {
                    if let tier = player.tier {
                        Text("T\(tier) · \(TierMeta.name(for: tier))")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .foregroundStyle(TierMeta.color(for: tier))
                            .background(TierMeta.color(for: tier).opacity(0.10))
                            .clipShape(Capsule())
                    }
                    Text("V-\(player.rating)")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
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

    private var medal: String {
        switch rank {
        case 1: return "🥇"
        case 2: return "🥈"
        case 3: return "🥉"
        default: return ""
        }
    }
}
