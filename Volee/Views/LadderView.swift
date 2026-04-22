//
//  LadderView.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI


// MARK: - Tier Metadata

enum TierMeta {
    static func name(for tier: Int) -> String {
        switch tier {
        case 6: return "Yellow Competitive"
        case 5: return "Yellow Recreational"
        case 4: return "Green Competitive"
        case 3: return "Green Recreational"
        case 2: return "Orange Competitive"
        default: return "Orange Recreational"
        }
    }

    static func color(for tier: Int) -> Color {
        switch tier {
        case 6: return Color(red: 0.80, green: 0.70, blue: 0.10)   // Yellow
        case 5: return Color(red: 0.80, green: 0.70, blue: 0.10)   // Yellow
        case 4: return Color(red: 0.30, green: 0.68, blue: 0.34)   // Green
        case 3: return Color(red: 0.30, green: 0.68, blue: 0.34)   // Green
        case 2: return Color(red: 0.90, green: 0.52, blue: 0.22)   // Orange
        default: return Color(red: 0.90, green: 0.52, blue: 0.22)  // Orange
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

    /// Returns "Lower", "Mid", or "Upper" based on where the rating falls within its tier range.
    /// Each tier spans 100 points: T1=100-199, T2=200-299, etc. T6=600-700.
    static func position(for rating: Int) -> String {
        let tierMin: Int
        if rating >= 600 {
            tierMin = 600
        } else {
            tierMin = max(100, ((rating - 100) / 100) * 100 + 100)
        }
        let offset = rating - tierMin
        let tierRange = (rating >= 600) ? 100 : 100
        if offset < tierRange / 3 { return "Low" }
        if offset < (tierRange * 2) / 3 { return "Mid" }
        return "High"
    }

    /// Full display like "Upper Tier 5" or "Mid Tier 3"
    static func fullLabel(tier: Int, rating: Int) -> String {
        "\(position(for: rating)) \(name(for: tier))"
    }

    /// Short display like "Upper T5" or "Mid T3"
    static func shortLabel(tier: Int, rating: Int) -> String {
        "\(position(for: rating)) T\(tier)"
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

    // City browsing — nil = my home city
    @State private var browseCity: String? = nil
    @State private var browseTier: Int? = nil   // nil = all tiers when browsing
    @State private var showCityBrowser = false
    @State private var cityBrowserQuery = ""
    @State private var showMyProfile = false

    // Search
    @State private var searchQuery = ""
    @State private var searchResults: [Profile] = []
    @State private var searchTask: Task<Void, Never>?
    @State private var isSearching = false

    @AppStorage("myAvatarUrl") private var cachedAvatarUrl: String = ""
    @State private var filterByAgeGroup = false
    @State private var filterByTier = true   // default: show only my tier
    @State private var genderFilter: String? = nil  // "Boys" / "Girls" — defaults to user's own gender
    @State private var showTierInfoSheet = false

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

    // MARK: - City Normalization

    /// Normalizes raw city strings from user profiles into canonical city names.
    /// Handles: "Atlanta GA", "atlanta US", "atlanta EEUU", "downtown ATL", "EAV Atl",
    /// "Atlantic Station Atlanta", "Charlotte, NC", etc.
    static func normalizeCity(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return s }

        // 1. Tokenize and check each word against known abbreviations
        let abbrev: [String: String] = [
            "atl": "Atlanta", "nyc": "New York", "la": "Los Angeles",
            "sf": "San Francisco", "dc": "Washington", "chi": "Chicago",
            "mia": "Miami", "bos": "Boston", "dfw": "Dallas",
            "phx": "Phoenix", "clt": "Charlotte", "hou": "Houston",
            "sea": "Seattle", "den": "Denver", "det": "Detroit",
            "phl": "Philadelphia", "stl": "St. Louis", "pdx": "Portland",
            "las": "Las Vegas", "slc": "Salt Lake City", "msp": "Minneapolis",
        ]
        let tokens = s.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        for tok in tokens {
            if let expanded = abbrev[tok] { return expanded }
        }

        // 2. Strip country names
        for country in [" united states", " eeuu", " ee.uu", " eua", " usa", " us"] {
            if s.lowercased().hasSuffix(country) {
                s = String(s.dropLast(country.count)).trimmingCharacters(in: .whitespaces)
            }
        }

        // 3. Strip trailing ", XX" or " XX" state code
        if let range = s.range(of: #",?\s+[A-Za-z]{2}$"#, options: .regularExpression) {
            s = String(s[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        }

        // 4. If string contains a known full city name, return that city
        let knownCities = [
            "Atlanta", "Charlotte", "New York", "Los Angeles", "Chicago",
            "Miami", "Houston", "Dallas", "Austin", "Seattle", "Denver",
            "Boston", "Nashville", "Orlando", "Phoenix", "San Francisco",
            "Philadelphia", "Detroit", "Minneapolis", "Portland", "Raleigh",
            "Tampa", "Baltimore", "Louisville", "Memphis", "Richmond",
            "Indianapolis", "Columbus", "San Antonio", "San Diego", "Jacksonville",
        ]
        for city in knownCities {
            if s.range(of: city, options: [.caseInsensitive, .diacriticInsensitive]) != nil {
                return city
            }
        }

        // 5. Title-case fallback
        return s.components(separatedBy: " ")
            .map { $0.isEmpty ? "" : $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }
            .joined(separator: " ")
    }

    private var myCity: String { Self.normalizeCity(myProfile?.city ?? "") }

    /// The city currently being displayed (home city or browsed city)
    private var activeCity: String { browseCity ?? myCity }

    /// Is the user browsing a city other than their home city?
    private var isBrowsingOtherCity: Bool {
        guard let browse = browseCity, !browse.isEmpty, !myCity.isEmpty else { return false }
        return browse.lowercased() != myCity.lowercased()
    }

    /// Is the user browsing a gender ladder other than their own?
    /// Each gender has its own independent ladder — cross-gender matches don't affect ranking.
    private var isBrowsingOtherGender: Bool {
        guard let gf = genderFilter,
              let myGender = myProfile?.gender,
              !gf.isEmpty, !myGender.isEmpty
        else { return false }
        return gf.lowercased() != myGender.lowercased()
    }

    /// Players in the active city for the selected tier, sorted by rating.
    /// Each tier is a completely separate ladder numbered 1 through N.
    /// If browsing a tier you're not in, you won't appear.
    private var ladderPlayers: [Profile] {
        guard !activeCity.isEmpty else { return [] }
        let normActive = Self.normalizeCity(activeCity).lowercased()
        var cityFiltered = players.filter {
            Self.normalizeCity($0.city ?? "").lowercased() == normActive
        }
        // Tier filter — each tier is its own independent ladder
        if let bt = browseTier {
            cityFiltered = cityFiltered.filter { $0.tier == bt }
        }
        if filterByAgeGroup, let myAge = myProfile?.age_range, !myAge.isEmpty {
            cityFiltered = cityFiltered.filter { $0.age_range == myAge }
        }
        if let gf = genderFilter {
            cityFiltered = cityFiltered.filter { ($0.gender ?? "").lowercased() == gf.lowercased() }
        }
        let sorted = cityFiltered.sorted { $0.rating > $1.rating }
        // Center around my position if I'm in this tier in my home city
        let imInThisTier = sorted.contains(where: { $0.id == myProfile?.id })
        if !isBrowsingOtherCity, imInThisTier, let me = myProfile {
            let myIdx = sorted.firstIndex(where: { $0.id == me.id }) ?? 0
            let start = max(0, myIdx - 50)
            let end = min(sorted.count, start + 100)
            return Array(sorted[start..<end])
        }
        return Array(sorted.prefix(100))
    }

    /// Rank within the current tier ladder (not across all tiers)
    private var myRankInCity: Int? {
        guard let uid = userId else { return nil }
        let normMyCity = Self.normalizeCity(myCity).lowercased()
        var cityAll = players
            .filter { Self.normalizeCity($0.city ?? "").lowercased() == normMyCity }
        // Each tier has its own independent ranking
        if let bt = browseTier {
            cityAll = cityAll.filter { $0.tier == bt }
        }
        // Gender filter — must match the ladder view's gender filter
        if let gf = genderFilter {
            cityAll = cityAll.filter { ($0.gender ?? "").lowercased() == gf.lowercased() }
        }
        let sorted = cityAll.sorted { $0.rating > $1.rating }
        return sorted.firstIndex(where: { $0.id == uid }).map { $0 + 1 }
    }

    private var allCities: [String] {
        let cities = players
            .compactMap { $0.city }
            .filter { !$0.isEmpty }
            .map { Self.normalizeCity($0) }
            .filter { !$0.isEmpty }
        return Array(Set(cities)).sorted()
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {

                // Combined info card
                ladderInfoCard
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 8)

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
                        ladderContent
                    }
                }
            }
            .background(Theme.bg)
            .navigationTitle("Ladder")
            .navigationDestination(for: UUID.self) { playerId in
                PlayerProfileView(playerId: playerId, auth: auth)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showMyProfile = true } label: {
                        AvatarView(url: myProfile?.avatar_url ?? (cachedAvatarUrl.isEmpty ? nil : cachedAvatarUrl), size: 30, name: myProfile?.display_name)
                            .overlay(Circle().stroke(Theme.purple.opacity(0.4), lineWidth: 1.5))
                    }
                    .buttonStyle(.haptic)
                }
            }
        }
        .sheet(isPresented: $showMyProfile) {
            if let uid = userId {
                NavigationStack {
                    PlayerProfileView(playerId: uid, auth: auth)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button { showMyProfile = false } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Theme.sub)
                                        .padding(4)
                                        .background(Theme.card)
                                        .clipShape(Circle())
                                }
                            }
                        }
                }
            }
        }
        .task {
            await loadPlayers()
            // Default tier filter to my tier on first load
            if browseTier == nil { browseTier = myProfile?.tier }
            // Default gender filter to player's own gender (Boys/Girls ladders are separate)
            if genderFilter == nil { genderFilter = myProfile?.gender }
        }
        .onChange(of: sportFilter) { _, _ in Task { await loadPlayers() } }
        .onChange(of: searchQuery) { _, newValue in performSearch(newValue) }
        .sheet(item: $challengeTarget) { player in
            if let uid = userId {
                SendChallengeView(player: player, myUserId: uid) { }
            }
        }
        .sheet(isPresented: $showCityBrowser) {
            CityBrowserSheet(
                allCities: allCities,
                myCity: myCity,
                browseCity: $browseCity,
                browseTier: $browseTier,
                searchQuery: $cityBrowserQuery,
                genderFilter: $genderFilter
            )
        }
        .sheet(isPresented: $showTierInfoSheet) {
            TierInfoSheet(currentTier: browseTier ?? myProfile?.tier ?? 1)
        }
    }

    // MARK: - Combined Info Card

    private var ladderInfoCard: some View {
        let me = myProfile
        let tier = me?.tier ?? 0
        let tierColor = TierMeta.color(for: tier)
        let normMyCity = Self.normalizeCity(myCity).lowercased()
        // Count players in the current tier ladder (not across all tiers)
        let tierFilteredCount: Int = {
            var cityPlayers = players.filter { Self.normalizeCity($0.city ?? "").lowercased() == normMyCity }
            if let bt = browseTier {
                cityPlayers = cityPlayers.filter { $0.tier == bt }
            }
            return cityPlayers.count
        }()

        return VStack(spacing: 10) {
            // Row 1: city + browse button
            HStack(spacing: 8) {
                Image(systemName: "mappin.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(isBrowsingOtherCity ? Theme.gold : Theme.purple)
                Text(activeCity.isEmpty ? "No city set" : activeCity)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                if isBrowsingOtherCity {
                    Text("Unranked")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.gold)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.gold.opacity(0.12))
                        .clipShape(Capsule())
                }
                Spacer()
                Button {
                    // Default tier to my tier when first opening
                    if browseTier == nil { browseTier = myProfile?.tier }
                    showCityBrowser = true
                } label: {
                    HStack(spacing: 3) {
                        Text(isBrowsingOtherCity ? "Change" : "Browse")
                            .font(.system(size: 12, weight: .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(Theme.purple)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Theme.purple.opacity(0.10))
                    .clipShape(Capsule())
                }
            }

            Divider().opacity(0.5)

            // Row 2: rank · season · tier — all in one line
            HStack(spacing: 0) {
                // Rank (within tier)
                if !isBrowsingOtherCity, let rank = myRankInCity, tierFilteredCount > 0 {
                    LadderInfoChip(
                        icon: "list.number",
                        text: "#\(rank) of \(tierFilteredCount)",
                        color: Theme.purple
                    )
                } else if !isBrowsingOtherCity {
                    LadderInfoChip(icon: "list.number", text: "Unranked", color: Theme.sub)
                }

                // Season
                LadderInfoChip(
                    icon: "calendar.badge.clock",
                    text: "S\(currentSeasonNumber) · \(daysUntilReset)d",
                    color: Theme.purple
                )

                // Tier chip — tap to see tier info
                if let bt = browseTier {
                    let btColor = TierMeta.color(for: bt)
                    Button { showTierInfoSheet = true } label: {
                        LadderInfoChip(
                            icon: TierMeta.icon(for: bt),
                            text: "T\(bt)",
                            color: btColor
                        )
                    }
                    .buttonStyle(.haptic)
                } else if tier > 0 {
                    Button { showTierInfoSheet = true } label: {
                        LadderInfoChip(
                            icon: "person.3.fill",
                            text: "All",
                            color: Theme.sub
                        )
                    }
                    .buttonStyle(.haptic)
                }

                // Gender filter chip — tap to switch between Boys / Girls ladders
                if let gf = genderFilter {
                    Button {
                        withAnimation(.spring(duration: 0.2)) {
                            genderFilter = (gf.lowercased() == "boys") ? "Girls" : "Boys"
                        }
                    } label: {
                        LadderInfoChip(
                            icon: "person.fill",
                            text: gf.capitalized,
                            color: Theme.purple
                        )
                    }
                    .buttonStyle(.haptic)
                }

                // Age group filter chip (only if profile has an age range set)
                if let ageRange = myProfile?.age_range, !ageRange.isEmpty {
                    Button {
                        withAnimation(.spring(duration: 0.2)) { filterByAgeGroup.toggle() }
                    } label: {
                        LadderInfoChip(
                            icon: filterByAgeGroup ? "person.2.fill" : "person.2",
                            text: filterByAgeGroup ? ageRange : "All ages",
                            color: filterByAgeGroup ? Theme.gold : Theme.sub
                        )
                    }
                    .buttonStyle(.haptic)
                }

                Spacer()
            }
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(
            isBrowsingOtherCity ? Theme.gold.opacity(0.4) : Theme.gold.opacity(0.25), lineWidth: 1))
    }

    // MARK: - Ladder Content

    @ViewBuilder
    private var ladderContent: some View {
        if activeCity.isEmpty {
            VStack(spacing: 16) {
                Image(systemName: "mappin.slash")
                    .font(.system(size: 44))
                    .foregroundStyle(Theme.sub.opacity(0.4))
                Text("No city set")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text("Add your city in your profile\nto see your local ladder.")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.sub)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if ladderPlayers.isEmpty {
            emptyState(icon: "person.3", message: "No players in \(activeCity) yet\nBe the first!")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {

                    // Unranked notice when browsing another city or another gender ladder
                    if isBrowsingOtherCity || isBrowsingOtherGender {
                        let message: String = {
                            let ladderLabel = (genderFilter?.lowercased() == "girls") ? "girls" : "boys"
                            if isBrowsingOtherCity && isBrowsingOtherGender {
                                return "Challenges on the \(ladderLabel) ladder won't affect your ranking."
                            } else if isBrowsingOtherCity {
                                return "Challenges here won't affect your home city ranking."
                            } else {
                                return "Challenges on the \(ladderLabel) ladder won't affect your ranking."
                            }
                        }()
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.gold)
                            Text(message)
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.text.opacity(0.80))
                        }
                        .padding(10)
                        .background(Theme.gold.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10)
                            .stroke(Theme.gold.opacity(0.3), lineWidth: 1))
                        .padding(.horizontal, 18)
                        .padding(.top, 8)
                    }

                    // Player list
                    rankListNew(ladderPlayers)
                        .padding(.horizontal, 18)
                        .padding(.top, (isBrowsingOtherCity || isBrowsingOtherGender) ? 0 : 8)

                    Spacer(minLength: 24)
                }
            }
            .refreshableNonCancelling { await loadPlayers() }
        }
    }

    // MARK: - Shared Player List

    @ViewBuilder
    private func rankListNew(_ list: [Profile]) -> some View {
        // Rank = position within the gender-filtered list (each gender ladder is independent)
        let sortedAll = list.sorted { $0.rating > $1.rating }
        VStack(spacing: 5) {
            ForEach(list) { player in
                let rank = (sortedAll.firstIndex(where: { $0.id == player.id }) ?? 0) + 1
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
                .buttonStyle(.haptic)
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
            distance_miles: 0,
            tier: profile.tier,
            gender: profile.gender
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

    /// Any player on the ladder can be challenged.
    /// Cross-city matches will be flagged as unranked in SendChallengeView.
    private func canChallenge(player: Profile) -> Bool {
        guard let myTier = myProfile?.tier, player.id != userId else { return false }
        let playerTier = player.tier ?? 0
        // Only allow challenges within same ball-type tier pair: (1,2), (3,4), (5,6)
        let lo = min(myTier, playerTier)
        let hi = max(myTier, playerTier)
        return (lo == 1 && hi <= 2) || (lo == 3 && hi <= 4) || (lo == 5 && hi <= 6)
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
                        .buttonStyle(.haptic)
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
            if let url = myProfile?.avatar_url { cachedAvatarUrl = url }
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
        // Filter locally from the already-loaded ladder players for instant results
        // This also restricts results to ladder participants only
        let lq = q.lowercased()
        let normActive2 = Self.normalizeCity(activeCity).lowercased()
        let cityPlayers = players.filter { Self.normalizeCity($0.city ?? "").lowercased() == normActive2 }
        let localResults = cityPlayers.filter {
            $0.display_name.lowercased().contains(lq) ||
            ($0.city ?? "").lowercased().contains(lq)
        }.sorted { $0.rating > $1.rating }
        searchResults = localResults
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
                    .buttonStyle(.haptic)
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
                        .font(.system(size: 15, weight: isMe ? .bold : .semibold))
                        .foregroundStyle(isMe ? tierColor : Theme.text)
                    if isMe {
                        Text("YOU")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(tierColor)
                            .clipShape(Capsule())
                    }
                }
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
                .fill(isMe ? tierColor.opacity(0.14) : Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(isMe ? tierColor.opacity(0.5) : Theme.gold.opacity(0.10), lineWidth: isMe ? 2 : 1)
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
                .stroke(Theme.gold.opacity(0.35), lineWidth: 1)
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
                .stroke(Theme.gold.opacity(0.35), lineWidth: 1)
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
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(Theme.purple)
            Text(noteText)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.text.opacity(0.85))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.purple.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Theme.purple.opacity(0.2), lineWidth: 1)
        )
    }

    private var noteText: String {
        if isNearTop && tier < 6 {
            return "You're near the top of Tier \(tier). You can challenge Tier \(tier + 1) players."
        } else if isNearBottom && tier > 1 {
            return "You're near the bottom of Tier \(tier). You can challenge Tier \(tier - 1) players."
        } else {
            return "You can challenge any player in Tier \(tier)."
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


    private var rankLabel: String {
        switch rank {
        case 1: return "🥇"
        case 2: return "🥈"
        case 3: return "🥉"
        default: return ""
        }
    }
}

// MARK: - Ladder Row (City)

private struct LadderRow: View {
    let player: Profile
    let rank: Int
    let isMe: Bool
    let canChallenge: Bool
    let onChallenge: (() -> Void)?

    private var tierColor: Color { TierMeta.color(for: player.tier ?? 1) }

    var body: some View {
        HStack(spacing: 10) {
            // Rank number
            Group {
                if rank <= 3 {
                    Text(medal)
                        .font(.system(size: 16))
                } else {
                    Text("\(rank)")
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.sub)
                }
            }
            .frame(width: 26, alignment: .center)

            AvatarView(url: player.avatar_url, size: 30, name: player.display_name)

            HStack(spacing: 6) {
                Text(player.display_name)
                    .font(.system(size: 14, weight: isMe ? .bold : .semibold))
                    .foregroundStyle(isMe ? Theme.purple : Theme.text)
                    .lineLimit(1)
                if isMe {
                    Text("YOU")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.purple)
                        .clipShape(Capsule())
                }
            }

            Spacer()

            // Tier badge
            let tier = player.tier ?? 1
            HStack(spacing: 3) {
                Image(systemName: TierMeta.icon(for: tier))
                    .font(.system(size: 9, weight: .bold))
                Text("T\(tier)")
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(tierColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(tierColor.opacity(0.12))
            .clipShape(Capsule())

            if !isMe, let onChallenge {
                Button(action: onChallenge) {
                    Text("Challenge")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .foregroundStyle(Theme.purple)
                        .background(Theme.purple.opacity(0.10))
                        .clipShape(Capsule())
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isMe ? tierColor.opacity(0.12) : Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isMe ? tierColor.opacity(0.5) : Theme.gold.opacity(0.25), lineWidth: isMe ? 2 : 1)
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

// MARK: - Ladder Info Chip

private struct LadderInfoChip: View {
    let icon: String
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text(text)
                .font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.10))
        .clipShape(Capsule())
        .padding(.trailing, 6)
    }
}

// MARK: - City Browser Sheet

private struct CityBrowserSheet: View {
    let allCities: [String]
    let myCity: String
    @Binding var browseCity: String?
    @Binding var browseTier: Int?
    @Binding var searchQuery: String
    @Binding var genderFilter: String?
    @Environment(\.dismiss) private var dismiss

    private let allTiers = Array(1...6)

    private var otherCities: [String] {
        let filtered = allCities.filter { $0.lowercased() != myCity.lowercased() }
        guard !searchQuery.isEmpty else { return filtered }
        return filtered.filter { $0.lowercased().contains(searchQuery.lowercased()) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Search bar
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Theme.sub)
                    TextField("Search cities...", text: $searchQuery)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.words)
                    if !searchQuery.isEmpty {
                        Button { searchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Theme.sub)
                        }
                    }
                }
                .padding(12)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.35), lineWidth: 1))
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 8)

                // Tier dropdown
                HStack {
                    Text("Tier")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.sub)

                    Menu {
                        Button {
                            browseTier = nil
                        } label: {
                            if browseTier == nil {
                                Label("All Tiers", systemImage: "checkmark")
                            } else {
                                Text("All Tiers")
                            }
                        }
                        Divider()
                        ForEach(allTiers, id: \.self) { tier in
                            Button {
                                browseTier = tier
                            } label: {
                                if browseTier == tier {
                                    Label("T\(tier) · \(TierMeta.name(for: tier))", systemImage: "checkmark")
                                } else {
                                    Text("T\(tier) · \(TierMeta.name(for: tier))")
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            let tc = browseTier.map { TierMeta.color(for: $0) } ?? Theme.purple
                            Text(browseTier.map { "T\($0) · \(TierMeta.name(for: $0))" } ?? "All Tiers")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(tc)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(tc)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background((browseTier.map { TierMeta.color(for: $0) } ?? Theme.purple).opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10)
                            .stroke((browseTier.map { TierMeta.color(for: $0) } ?? Theme.purple).opacity(0.3), lineWidth: 1))
                    }

                    // Gender filter
                    Menu {
                        Button {
                            genderFilter = "Boys"
                        } label: {
                            if genderFilter?.lowercased() == "boys" {
                                Label("Boys", systemImage: "checkmark")
                            } else {
                                Text("Boys")
                            }
                        }
                        Button {
                            genderFilter = "Girls"
                        } label: {
                            if genderFilter?.lowercased() == "girls" {
                                Label("Girls", systemImage: "checkmark")
                            } else {
                                Text("Girls")
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(genderFilter?.capitalized ?? "All")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.purple)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.purple)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Theme.purple.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10)
                            .stroke(Theme.purple.opacity(0.3), lineWidth: 1))
                    }

                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)

                List {
                    if !myCity.isEmpty && searchQuery.isEmpty {
                        Section("YOUR CITY") {
                            Button {
                                browseCity = nil
                                dismiss()
                            } label: {
                                HStack {
                                    Image(systemName: "house.fill")
                                        .foregroundStyle(Theme.purple)
                                        .frame(width: 20)
                                    Text(myCity)
                                        .foregroundStyle(Theme.text)
                                    Spacer()
                                    if browseCity == nil {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Theme.purple)
                                            .font(.system(size: 13, weight: .semibold))
                                    }
                                }
                            }
                            .listRowBackground(browseCity == nil ? Theme.purple.opacity(0.06) : nil)
                        }
                    }

                    Section("ALL CITIES") {
                        if otherCities.isEmpty {
                            Text("No cities found")
                                .foregroundStyle(Theme.sub)
                                .font(.system(size: 14))
                        } else {
                            ForEach(otherCities, id: \.self) { city in
                                Button {
                                    browseCity = city
                                    dismiss()
                                } label: {
                                    HStack {
                                        Image(systemName: "mappin.circle")
                                            .foregroundStyle(Theme.sub)
                                            .frame(width: 20)
                                        Text(city)
                                            .foregroundStyle(Theme.text)
                                        Spacer()
                                        if browseCity == city {
                                            Image(systemName: "checkmark")
                                                .foregroundStyle(Theme.purple)
                                                .font(.system(size: 13, weight: .semibold))
                                        }
                                    }
                                }
                                .listRowBackground(browseCity == city ? Theme.purple.opacity(0.06) : nil)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("Browse a City")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    BackButton { dismiss() }
                }
            }
        }
    }
}

// MARK: - Tier Info Sheet

private struct TierInfoSheet: View {
    let currentTier: Int
    @Environment(\.dismiss) private var dismiss

    private let tiers: [(tier: Int, name: String, ball: String, who: String, color: Color)] = [
        (1, "Orange Recreational", "🟠", "Beginner, playing for fun", Color(red: 0.90, green: 0.52, blue: 0.22)),
        (2, "Orange Competitive",  "🟠", "Beginner, tournament players", Color(red: 0.90, green: 0.52, blue: 0.22)),
        (3, "Green Recreational",  "🟢", "Intermediate, playing for fun", Color(red: 0.30, green: 0.68, blue: 0.34)),
        (4, "Green Competitive",   "🟢", "Intermediate, tournament players", Color(red: 0.30, green: 0.68, blue: 0.34)),
        (5, "Yellow Recreational", "🎾", "Advanced, playing for fun", Color(red: 0.80, green: 0.70, blue: 0.10)),
        (6, "Yellow Competitive",  "🎾", "Advanced, tournament players", Color(red: 0.80, green: 0.70, blue: 0.10)),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Text("Challenge Eligibility")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Text("You can challenge players in your tier or the adjacent tier that shares the same ball type.")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.sub)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    // Allowed pairs
                    VStack(spacing: 8) {
                        ForEach([[1,2],[3,4],[5,6]], id: \.first) { pair in
                            let active = pair.contains(currentTier)
                            let t1 = tiers.first(where: { $0.tier == pair[0] })!
                            let t2 = tiers.first(where: { $0.tier == pair[1] })!
                            HStack(spacing: 10) {
                                Text(t1.ball)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("T\(pair[0]) \(t1.name) ↔ T\(pair[1]) \(t2.name)")
                                        .font(.system(size: 13, weight: active ? .bold : .medium))
                                        .foregroundStyle(active ? t1.color : Theme.text)
                                    Text(t1.who)
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.sub)
                                }
                                Spacer()
                                if active {
                                    Text("YOUR GROUP")
                                        .font(.system(size: 9, weight: .heavy))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(t1.color)
                                        .clipShape(Capsule())
                                }
                            }
                            .padding(12)
                            .background(active ? t1.color.opacity(0.10) : Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12)
                                .stroke(active ? t1.color.opacity(0.4) : Theme.gold.opacity(0.25), lineWidth: active ? 1.5 : 1))
                        }
                    }
                }
                .padding(20)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
