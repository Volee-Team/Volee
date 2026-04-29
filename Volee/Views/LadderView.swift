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
        // Ceramic glaze palette — each ball tier gets a distinct earthy tone
        // that feels like a material progression: clay → moss → bronze.
        switch tier {
        case 6: return Color(red: 161/255, green: 106/255, blue:  46/255)  // #A16A2E bronze
        case 5: return Color(red: 161/255, green: 106/255, blue:  46/255)  // #A16A2E bronze
        case 4: return Color(red: 122/255, green: 140/255, blue:  90/255)  // #7A8C5A sage-moss
        case 3: return Color(red: 122/255, green: 140/255, blue:  90/255)  // #7A8C5A sage-moss
        case 2: return Color(red: 166/255, green:  80/255, blue:  45/255)  // #A6502D russet
        default: return Color(red: 166/255, green:  80/255, blue:  45/255) // #A6502D russet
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
    /// Set to a non-nil message when the user taps Challenge on a player
    /// outside their adjacent-tier window. Drives an alert that explains the
    /// safety rule (T1↔T2, T3↔T4, T5↔T6 only). Preserves the rule while
    /// keeping the button visible so users aren't left guessing.
    @State private var ineligibleAlert: String? = nil

    // City browsing — nil = my home city
    @State private var browseCity: String? = nil
    @State private var browseTier: Int? = nil   // nil = all tiers when browsing (juniors)
    @State private var browseNTRP: Double? = nil  // nil = my own bucket (adults). Non-nil when browsing other adult NTRP buckets.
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
    ///
    /// Cross-system isolation: adults (NTRP) and juniors (tiered) live on
    /// independent ladders and never see each other in the browse list.
    /// Direct username search remains the only cross-system path (Phase 2b)
    /// and forces matches to unranked.
    private var ladderPlayers: [Profile] {
        guard !activeCity.isEmpty else { return [] }
        let normActive = Self.normalizeCity(activeCity).lowercased()
        var cityFiltered = players.filter {
            Self.normalizeCity($0.city ?? "").lowercased() == normActive
        }
        // System isolation — keep adults with adults, juniors with juniors.
        if let me = myProfile {
            cityFiltered = cityFiltered.filter { $0.isAdult == me.isAdult }
        }
        // Bucket filter: adults filter by NTRP (browseNTRP override → my own
        // bucket); juniors filter by tier.
        if let me = myProfile, me.isAdult {
            let bucket = browseNTRP ?? me.ntrp
            if let bucket {
                cityFiltered = cityFiltered.filter { $0.ntrp == bucket }
            }
        } else if let bt = browseTier {
            cityFiltered = cityFiltered.filter { $0.tier == bt }
        }
        if filterByAgeGroup, let myAge = myProfile?.age_range, !myAge.isEmpty {
            cityFiltered = cityFiltered.filter { $0.age_range == myAge }
        }
        if let gf = genderFilter {
            cityFiltered = cityFiltered.filter { ($0.gender ?? "").lowercased() == gf.lowercased() }
        }
        let sorted = cityFiltered.ladderSorted()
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

    /// Rank within the current tier ladder (not across all tiers).
    /// Mirrors `ladderPlayers` filtering — including system isolation —
    /// so the rank shown in the info card matches the displayed list.
    private var myRankInCity: Int? {
        guard let uid = userId else { return nil }
        let normMyCity = Self.normalizeCity(myCity).lowercased()
        var cityAll = players
            .filter { Self.normalizeCity($0.city ?? "").lowercased() == normMyCity }
        if let me = myProfile {
            cityAll = cityAll.filter { $0.isAdult == me.isAdult }
        }
        if let me = myProfile, me.isAdult {
            let bucket = browseNTRP ?? me.ntrp
            if let bucket {
                cityAll = cityAll.filter { $0.ntrp == bucket }
            }
        } else if let bt = browseTier {
            cityAll = cityAll.filter { $0.tier == bt }
        }
        // Gender filter — must match the ladder view's gender filter
        if let gf = genderFilter {
            cityAll = cityAll.filter { ($0.gender ?? "").lowercased() == gf.lowercased() }
        }
        let sorted = cityAll.ladderSorted()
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

                // Custom header — avatar in top right without Liquid Glass pill
                VoleeHeader(title: "Ladder", trailing: {
                    Button { showMyProfile = true } label: {
                        AvatarView(url: myProfile?.avatar_url ?? (cachedAvatarUrl.isEmpty ? nil : cachedAvatarUrl), size: 36, name: myProfile?.display_name)
                            .overlay(Circle().stroke(Theme.purple.opacity(0.4), lineWidth: 1.5))
                    }
                    .buttonStyle(.haptic)
                })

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
                    Theme.bgGradient.ignoresSafeArea()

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
            .background(Theme.bgGradient.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { playerId in
                PlayerProfileView(playerId: playerId, auth: auth)
            }
        }
        .sheet(isPresented: $showMyProfile) {
            if let uid = userId {
                NavigationStack {
                    PlayerProfileView(playerId: uid, auth: auth)
                }
            }
        }
        .task {
            await loadPlayers()
            // Default bucket filter to my own — tier for juniors, NTRP for adults.
            if let me = myProfile {
                if me.isAdult {
                    if browseNTRP == nil { browseNTRP = me.ntrp }
                } else {
                    if browseTier == nil { browseTier = me.tier }
                }
            }
            // Default gender filter to player's own ladder (Boys/Girls or Mens/Womens)
            if genderFilter == nil { genderFilter = myProfile?.gender }
        }
        .onChange(of: sportFilter) { _, _ in Task { await loadPlayers() } }
        .onChange(of: searchQuery) { _, newValue in performSearch(newValue) }
        .sheet(item: $challengeTarget) { player in
            if let uid = userId {
                SendChallengeView(player: player, myUserId: uid) { }
            }
        }
        // Surfaces the tier-adjacency rule when a user taps Challenge on a
        // non-adjacent player. Keeps the button visible everywhere instead of
        // hiding it silently and leaving the user wondering.
        .alert("Different Tier",
               isPresented: Binding(
                get: { ineligibleAlert != nil },
                set: { if !$0 { ineligibleAlert = nil } })
        ) {
            Button("OK", role: .cancel) { ineligibleAlert = nil }
        } message: {
            Text(ineligibleAlert ?? "")
        }
        .sheet(isPresented: $showCityBrowser) {
            CityBrowserSheet(
                allCities: allCities,
                myCity: myCity,
                myTier: myProfile?.tier,
                myNTRP: myProfile?.ntrp,
                browseCity: $browseCity,
                browseTier: $browseTier,
                browseNTRP: $browseNTRP,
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
        // Count players in the current ladder (tier OR NTRP bucket — keep
        // the same system isolation as `ladderPlayers`).
        let tierFilteredCount: Int = {
            var cityPlayers = players.filter { Self.normalizeCity($0.city ?? "").lowercased() == normMyCity }
            if let me {
                cityPlayers = cityPlayers.filter { $0.isAdult == me.isAdult }
            }
            if let me, me.isAdult {
                let bucket = browseNTRP ?? me.ntrp
                if let bucket {
                    cityPlayers = cityPlayers.filter { $0.ntrp == bucket }
                }
            } else if let bt = browseTier {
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

                // Bucket chip — NTRP for adults, tier for juniors. Tapping
                // adults' chip is a no-op for v1 (no NTRP info sheet yet).
                //
                // The displayed bucket follows the active filter
                // (`browseNTRP`), falling back to the user's own NTRP when
                // no filter is set. Reading `me.ntrp` directly was the bug
                // — the chip stayed pinned to the user's own bucket even
                // after they switched the browse filter to another one.
                if let me, me.isAdult,
                   let activeNTRP = browseNTRP ?? me.ntrp {
                    LadderInfoChip(
                        icon: "figure.tennis",
                        text: "NTRP \(String(format: "%.1f", activeNTRP))",
                        color: Theme.purple
                    )
                } else if let bt = browseTier {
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

                // Gender filter chip — display-only. Per CLAUDE.md, gender
                // can only be changed via the Browse sheet (CityBrowserSheet),
                // not by tapping the chip on the ladder itself.
                if let gf = genderFilter {
                    LadderInfoChip(
                        icon: "person.fill",
                        text: gf.capitalized,
                        color: Theme.purple
                    )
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

                    Spacer(minLength: 100)
                }
            }
            .refreshableNonCancelling { await loadPlayers() }
        }
    }

    // MARK: - Shared Player List

    @ViewBuilder
    private func rankListNew(_ list: [Profile]) -> some View {
        // Rank = position within the gender-filtered list (each gender ladder is independent)
        let sortedAll = list.ladderSorted()
        VStack(spacing: 5) {
            ForEach(list) { player in
                let rank = (sortedAll.firstIndex(where: { $0.id == player.id }) ?? 0) + 1
                // Row card stays full-width; the Challenge chip overlays on
                // the trailing edge. The row's internal Spacer guarantees
                // the chip lands on empty space, not on content. The chip
                // is a real Button so taps on it fire its action; taps
                // anywhere else on the row hit the NavigationLink underneath.
                ZStack(alignment: .trailing) {
                    NavigationLink(value: player.id) {
                        LadderRow(
                            player: player,
                            rank: rank,
                            isMe: player.id == userId
                        )
                    }
                    .buttonStyle(.haptic)

                    if player.id != userId {
                        InlineChallengeChip { handleChallengeTap(player: player) }
                            .padding(.trailing, 10)
                    }
                }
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

    /// Whether `player` is challengeable from this ladder browse.
    /// Three rules in order:
    ///   1. Cross-system blocked — adults and juniors don't see each other
    ///      here at all (see `ladderPlayers`); guard kept so any future code
    ///      path that bypasses the filter also fails closed.
    ///   2. Adult ↔ adult: ±0.5 NTRP adjacency (same bucket or one step).
    ///   3. Junior ↔ junior: existing tier-pair rule (T1↔T2, T3↔T4, T5↔T6).
    /// Cross-city matches (within the same system) will be flagged as
    /// unranked in SendChallengeView.
    private func canChallenge(player: Profile) -> Bool {
        guard let me = myProfile, player.id != userId else { return false }
        if me.isAdult != player.isAdult { return false }

        if me.isAdult, let myN = me.ntrp, let theirN = player.ntrp {
            return NTRP.canChallenge(myNTRP: myN, theirNTRP: theirN)
        }
        if let myTier = me.tier, let theirTier = player.tier {
            return (myTier - 1) / 2 == (theirTier - 1) / 2
        }
        return false
    }

    /// Tap handler for an inline Challenge button. Routes to the normal flow
    /// if the player is eligible; otherwise surfaces a brief alert explaining
    /// the rule rather than silently no-op'ing.
    private func handleChallengeTap(player: Profile) {
        if canChallenge(player: player) {
            challengeTarget = makeNearbyPlayer(player)
        } else if let me = myProfile, me.isAdult != player.isAdult {
            ineligibleAlert = "Adult and junior ladders are separate. Use direct search to set up an unranked friendly with a player on the other side."
        } else if let me = myProfile, me.isAdult,
                  let myN = me.ntrp, let theirN = player.ntrp {
            ineligibleAlert = "Adults can only challenge players within ±0.5 NTRP. You're \(String(format: "%.1f", myN)); they're \(String(format: "%.1f", theirN))."
        } else {
            let myTier   = myProfile?.tier ?? 0
            let theirTier = player.tier ?? 0
            ineligibleAlert = "You can only challenge players in your tier or one adjacent tier (T1↔T2, T3↔T4, T5↔T6). You're T\(myTier); they're T\(theirTier)."
        }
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
                        // Same overlay pattern as the main ladder list — the
                        // row card stays full-width and the chip sits on top
                        // of the trailing edge.
                        ZStack(alignment: .trailing) {
                            NavigationLink(value: profile.id) {
                                LadderSearchRow(
                                    profile: profile,
                                    isMe: profile.id == userId,
                                    showChevron: profile.id == userId
                                )
                            }
                            .buttonStyle(.haptic)

                            if profile.id != userId {
                                InlineChallengeChip { handleChallengeTap(player: profile) }
                                    .padding(.trailing, 12)
                            }
                        }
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

            // Players in tier — NavigationLink + Challenge button as siblings
            // so the inline button actually fires (a Button nested inside a
            // .haptic NavigationLink gets absorbed and just navigates).
            VStack(spacing: 7) {
                ForEach(Array(players.enumerated()), id: \.element.id) { idx, player in
                    let isMe = player.id == userId
                    let eligible = canChallengePlayer(player)
                    HStack(spacing: 6) {
                        NavigationLink(value: player.id) {
                            TierLadderRow(
                                player: player,
                                tierRank: idx + 1,
                                isMe: isMe,
                                tierColor: tierColor
                            )
                        }
                        .buttonStyle(.haptic)

                        if !isMe && eligible {
                            Button("Challenge") { onChallenge(player) }
                                .buttonStyle(.voleeChip())
                        }
                    }
                }
            }
            .padding(.leading, 8)
        }
    }

    private func canChallengePlayer(_ player: Profile) -> Bool {
        guard let me = myProfile, player.id != userId else { return false }
        // Cross-system: never eligible from this proximity-based check.
        if me.isAdult != player.isAdult { return false }
        // Adults: same ±0.5 NTRP adjacency rule used by canChallenge above.
        if me.isAdult, let myN = me.ntrp, let theirN = player.ntrp {
            return NTRP.canChallenge(myNTRP: myN, theirNTRP: theirN)
        }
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
                if let utr = player.utr {
                    UTRPill(utr: utr)
                }
            }

            Spacer()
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
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
        )
    }
}

// MARK: - Ladder Search Result Row

private struct LadderSearchRow: View {
    let profile: Profile
    let isMe: Bool
    /// Hidden when a Challenge chip overlays this row, so the two affordances
    /// don't stack on top of each other on the trailing edge.
    var showChevron: Bool = true

    var body: some View {
        HStack(spacing: 14) {
            AvatarView(url: profile.avatar_url, size: 44, name: profile.display_name)

            VStack(alignment: .leading, spacing: 4) {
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
                // Search results span tiers, so the tier pill stays here as
                // the disambiguator. (On per-tier ladders the pill is dropped
                // because every row is the same tier — redundant.)
                HStack(spacing: 6) {
                    if let tier = profile.tier {
                        Text("Tier \(tier) · \(TierMeta.name(for: tier))")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .foregroundStyle(TierMeta.color(for: tier))
                            .background(TierMeta.color(for: tier).opacity(0.10))
                            .clipShape(Capsule())
                    }
                    if let utr = profile.utr {
                        UTRPill(utr: utr)
                    }
                }
            }

            Spacer()

            if showChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.sub)
            }
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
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

    /// For top-3 ranks, override the generic accent with an earthy metallic
    /// tone so the whole card (circle + tinted bg + border + icon) reads as
    /// "on the podium" without any emoji.
    private var effectiveAccent: Color {
        switch rank {
        case 1: return Theme.ochre
        case 2: return Theme.sageMute
        case 3: return Theme.gold
        default: return accentColor
        }
    }

    private var podiumIcon: String? {
        switch rank {
        case 1: return "crown.fill"
        case 2: return "rosette"
        case 3: return "rosette"
        default: return nil
        }
    }

    var body: some View {
        let accent = effectiveAccent

        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(accent)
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

            // Podium flourish for top 3 — subtle SF Symbol in the metal color
            // replaces the emoji medal. Reads as tournament-y without clashing.
            if let symbol = podiumIcon {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(accent)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(accent.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(accent.opacity(0.45), lineWidth: 1.25)
        )
    }
}

// MARK: - Ladder Row (City)

private struct LadderRow: View {
    let player: Profile
    let rank: Int
    let isMe: Bool

    var body: some View {
        HStack(spacing: 10) {
            RankBadge(rank: rank)

            AvatarView(url: player.avatar_url, size: 30, name: player.display_name)

            VStack(alignment: .leading, spacing: 2) {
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
                if let utr = player.utr {
                    UTRPill(utr: utr)
                }
            }

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            // Keep the row on the same cream card for everyone. "You" is
            // expressed via a mauve border + the YOU pill, not a tier wash
            // (yellow/green fills read as ugly against the cream bg).
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isMe ? Theme.purple.opacity(0.75) : Theme.gold.opacity(0.25),
                        lineWidth: isMe ? 1.75 : 1)
        )
    }

}

// MARK: - Inline Challenge Chip
//
// Slightly smaller than the global .voleeChip() style — designed to sit on
// top of a ladder row card without dominating it. Used as an overlay on the
// trailing edge of the row's NavigationLink so the row keeps its full width
// while the chip remains independently tappable.

private struct InlineChallengeChip: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text("Challenge")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.purple)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Theme.purple.opacity(0.12))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Theme.purple.opacity(0.25), lineWidth: 0.75))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - UTR Pill
//
// Compact "UTR 8.2" pill shown next to a player's name on the ladder. Renders
// nothing when utr is nil — keeps the row clean for players who haven't set
// one. UTR is always rendered with one decimal place (matches PlayerProfileView).

private struct UTRPill: View {
    let utr: Double
    var body: some View {
        HStack(spacing: 3) {
            Text("UTR")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Theme.purple)
            Text(String(format: "%.1f", utr))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.text)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Theme.purple.opacity(0.10))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Theme.purple.opacity(0.25), lineWidth: 0.75))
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
    let myTier: Int?
    let myNTRP: Double?
    @Binding var browseCity: String?
    @Binding var browseTier: Int?
    @Binding var browseNTRP: Double?
    @Binding var searchQuery: String
    @Binding var genderFilter: String?
    @Environment(\.dismiss) private var dismiss

    // Staged selections — only committed to the bound filters on Confirm.
    @State private var stagedCity: String?
    @State private var stagedTier: Int?
    @State private var stagedNTRP: Double?
    @State private var stagedGender: String?
    @State private var didInit = false

    // Custom pickers replace SwiftUI Menu (which has Liquid Glass popovers
    // on iOS 26 that clash with the earth palette).
    @State private var showTierPicker = false
    @State private var showNTRPPicker = false
    @State private var showGenderPicker = false

    private let allTiers = Array(1...6)
    /// 12 USTA NTRP buckets, ascending. Used for the adult bucket picker.
    private let allNTRPBuckets: [Double] = NTRP.allBuckets

    /// True when this user is on the adult NTRP ladder. Drives which
    /// bucket picker (tier vs NTRP) and which gender labels are shown.
    private var isAdult: Bool { myNTRP != nil }

    private var otherCities: [String] {
        let filtered = allCities.filter { $0.lowercased() != myCity.lowercased() }
        guard !searchQuery.isEmpty else { return filtered }
        return filtered.filter { $0.lowercased().contains(searchQuery.lowercased()) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Browse a City",
                    leading: { VoleeBackButton { dismiss() } }
                )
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
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 8)

                // Bucket + Gender filter row — adults see the NTRP picker
                // (1.5–7.0), juniors see the tier picker (T1–T6).
                HStack {
                    Text(isAdult ? "NTRP" : "Tier")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.sub)

                    if isAdult {
                        Button { showNTRPPicker = true } label: {
                            HStack(spacing: 5) {
                                Text(stagedNTRP.map { "USTA \(String(format: "%.1f", $0))" } ?? "Pick NTRP")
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
                        .buttonStyle(.haptic)
                    } else {
                        Button { showTierPicker = true } label: {
                            HStack(spacing: 5) {
                                let tc = stagedTier.map { TierMeta.color(for: $0) } ?? Theme.purple
                                Text(stagedTier.map { "T\($0) · \(TierMeta.name(for: $0))" } ?? "All Tiers")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(tc)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(tc)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background((stagedTier.map { TierMeta.color(for: $0) } ?? Theme.purple).opacity(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10)
                                .stroke((stagedTier.map { TierMeta.color(for: $0) } ?? Theme.purple).opacity(0.3), lineWidth: 1))
                        }
                        .buttonStyle(.haptic)
                    }

                    Button { showGenderPicker = true } label: {
                        HStack(spacing: 5) {
                            Text(stagedGender ?? "All")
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
                    .buttonStyle(.haptic)

                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)

                // Custom scroll of bordered cream rows. Using a native List gave us
                // iOS's system-grey grouped background which clashed hard with the
                // earth palette. This matches every other list in the app.
                ScrollView {
                    LazyVStack(spacing: 8) {
                        if !myCity.isEmpty && searchQuery.isEmpty {
                            CityBrowserSectionHeader(text: "YOUR CITY")
                            CityBrowserRow(
                                icon: "house.fill",
                                iconColor: Theme.purple,
                                title: myCity,
                                isSelected: stagedCity == nil
                            ) { stagedCity = nil }
                        }

                        CityBrowserSectionHeader(text: "ALL CITIES")
                            .padding(.top, 4)

                        if otherCities.isEmpty {
                            Text("No cities found")
                                .foregroundStyle(Theme.sub)
                                .font(.system(size: 14))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 8)
                        } else {
                            ForEach(otherCities, id: \.self) { city in
                                CityBrowserRow(
                                    icon: "mappin.circle.fill",
                                    iconColor: Theme.teal,
                                    title: city,
                                    isSelected: stagedCity == city
                                ) { stagedCity = city }
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                }

                // Apply button — filters don't take effect until this is tapped.
                Button {
                    browseCity = stagedCity
                    if isAdult {
                        browseNTRP = stagedNTRP
                    } else {
                        browseTier = stagedTier
                    }
                    genderFilter = stagedGender
                    dismiss()
                } label: {
                    Text("Apply Filters")
                }
                .buttonStyle(.voleePrimary)
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 12)
            }
            .background(Theme.bgGradient.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                guard !didInit else { return }
                stagedCity = browseCity
                stagedTier = browseTier
                stagedNTRP = browseNTRP ?? myNTRP
                stagedGender = genderFilter
                didInit = true
            }
            .sheet(isPresented: $showTierPicker) {
                PickerSheet(title: "Tier", selected: stagedTier) {
                    PickerOptionRow(
                        label: "All Tiers",
                        color: Theme.purple,
                        isSelected: stagedTier == nil
                    ) {
                        stagedTier = nil
                        showTierPicker = false
                    }
                    ForEach(allTiers, id: \.self) { tier in
                        PickerOptionRow(
                            label: "T\(tier) · \(TierMeta.name(for: tier))" + (tier == myTier ? "  (Yours)" : ""),
                            color: TierMeta.color(for: tier),
                            isSelected: stagedTier == tier
                        ) {
                            stagedTier = tier
                            showTierPicker = false
                        }
                    }
                }
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
            }
            // Adult NTRP picker — 12 buckets, 1.5 → 7.0 in 0.5 steps. Junior
            // ladders are intentionally absent: cross-system browsing isn't
            // meaningful (different rating math) and would just confuse.
            .sheet(isPresented: $showNTRPPicker) {
                PickerSheet(title: "NTRP", selected: stagedNTRP) {
                    ForEach(allNTRPBuckets, id: \.self) { ntrp in
                        let isMine = (myNTRP.map { abs($0 - ntrp) < 0.001 } ?? false)
                        PickerOptionRow(
                            label: "USTA \(String(format: "%.1f", ntrp))" + (isMine ? "  (Yours)" : ""),
                            color: Theme.purple,
                            isSelected: stagedNTRP.map { abs($0 - ntrp) < 0.001 } ?? false
                        ) {
                            stagedNTRP = ntrp
                            showNTRPPicker = false
                        }
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showGenderPicker) {
                PickerSheet(title: "Ladder", selected: stagedGender) {
                    // Adults get Mens/Womens, juniors get Boys/Girls.
                    let options: [String] = isAdult ? ["Mens", "Womens"] : ["Boys", "Girls"]
                    ForEach(options, id: \.self) { option in
                        PickerOptionRow(
                            label: option,
                            color: Theme.purple,
                            isSelected: stagedGender?.lowercased() == option.lowercased()
                        ) {
                            stagedGender = option
                            showGenderPicker = false
                        }
                    }
                }
                .presentationDetents([.height(260)])
                .presentationDragIndicator(.visible)
            }
        }
    }
}

// MARK: - Earth-palette Picker Sheet (replaces SwiftUI Menu popovers)

/// Generic picker sheet used in place of `Menu` to avoid iOS 26 Liquid Glass
/// popovers. Pass a list of PickerOptionRow children as content.
private struct PickerSheet<Content: View, Value>: View {
    let title: String
    let selected: Value?
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: title,
                    leading: { VoleeBackButton { dismiss() } }
                )
                ScrollView {
                    VStack(spacing: 8) {
                        content()
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 20)
                }
            }
            .background(Theme.bgGradient.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

private struct PickerOptionRow: View {
    let label: String
    let color: Color
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Circle()
                    .fill(color)
                    .frame(width: 10, height: 10)
                Text(label)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.text)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(color)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? color.opacity(0.10) : Theme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isSelected ? color.opacity(0.5) : Theme.gold.opacity(0.5),
                            lineWidth: isSelected ? 1.25 : 1)
            )
        }
        .buttonStyle(.haptic)
    }
}

// MARK: - Tier Info Sheet

private struct TierInfoSheet: View {
    let currentTier: Int
    @Environment(\.dismiss) private var dismiss

    private let tiers: [(tier: Int, name: String, ball: String, who: String, color: Color)] = [
        (1, "Orange Recreational", "🟠", "Beginner, playing for fun", Color(red: 166/255, green:  80/255, blue:  45/255)),
        (2, "Orange Competitive",  "🟠", "Beginner, tournament players", Color(red: 166/255, green:  80/255, blue:  45/255)),
        (3, "Green Recreational",  "🟢", "Intermediate, playing for fun", Color(red: 122/255, green: 140/255, blue:  90/255)),
        (4, "Green Competitive",   "🟢", "Intermediate, tournament players", Color(red: 122/255, green: 140/255, blue:  90/255)),
        (5, "Yellow Recreational", "🎾", "Advanced, playing for fun", Color(red: 161/255, green: 106/255, blue:  46/255)),
        (6, "Yellow Competitive",  "🎾", "Advanced, tournament players", Color(red: 161/255, green: 106/255, blue:  46/255)),
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Tiers",
                    leading: { VoleeBackButton { dismiss() } }
                )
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
            }
            .background(Theme.bgGradient.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

// MARK: - City Browser Row (shared look for the city picker)

private struct CityBrowserRow: View {
    let icon: String
    let iconColor: Color
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundStyle(iconColor)
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.text)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.purple)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? Theme.purple.opacity(0.08) : Theme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isSelected ? Theme.purple.opacity(0.45) : Theme.gold.opacity(0.25),
                            lineWidth: isSelected ? 1.25 : 1)
            )
        }
        .buttonStyle(.haptic)
    }
}

private struct CityBrowserSectionHeader: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .tracking(1.2)
            .foregroundStyle(Theme.sub)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }
}

// MARK: - Rank Badge (replaces emoji medals)

/// Top-3 ranks get an earthy metallic filled circle; ranks 4+ get a plain
/// monospaced number. No emojis — the badge carries tournament feel while
/// staying inside the earth palette.
struct RankBadge: View {
    let rank: Int
    var size: CGFloat = 26
    var badgeDiameter: CGFloat = 22

    private var metalColor: Color? {
        switch rank {
        case 1: return Theme.ochre       // earthy gold
        case 2: return Theme.sageMute    // warm taupe (silver-equivalent)
        case 3: return Theme.gold        // clay (bronze-equivalent)
        default: return nil
        }
    }

    var body: some View {
        Group {
            if let metal = metalColor {
                ZStack {
                    Circle().fill(metal)
                    Circle()
                        .stroke(Color.white.opacity(0.35), lineWidth: 0.75)
                        .padding(1.5)
                    Text("\(rank)")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                }
                .frame(width: badgeDiameter, height: badgeDiameter)
            } else {
                Text("\(rank)")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.sub)
            }
        }
        .frame(width: size, alignment: .center)
    }
}
