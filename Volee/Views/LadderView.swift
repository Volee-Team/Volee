//
//  LadderView.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI


// MARK: - Tier Metadata

enum TierMeta {
    /// 2026-05-18 (Tara): collapsed from 6 labels to 3 ball-color labels.
    /// Mirror of ProfileRepository.tierName - kept duplicated here so the
    /// ladder cards don't have to import the repository. Schema still
    /// uses tiers 1-6 internally; restore the 6 names by reverting this
    /// switch (no migration needed).
    static func name(for tier: Int) -> String {
        switch tier {
        case 5, 6: return "Yellow"
        case 3, 4: return "Green"
        default:   return "Orange"
        }
    }

    static func color(for tier: Int) -> Color {
        // Ceramic glaze palette - each ball tier gets a distinct earthy tone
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
    /// Server-decided; unlocks the bracket toggle in Browse.
    @State private var isAdmin = false
    @State private var sportFilter: String? = "tennis"
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var challengeTarget: NearbyPlayer?
    /// Set to a non-nil message when the user taps Challenge on a player
    /// outside their adjacent-tier window. Drives an alert that explains the
    /// safety rule (T1↔T2, T3↔T4, T5↔T6 only). Preserves the rule while
    /// keeping the button visible so users aren't left guessing.
    @State private var ineligibleAlert: String? = nil

    // City browsing - nil = my home city
    // Tara 2026-05-23: browse selection persists across tab switches via
    // @SceneStorage — Tara switched to Challenges and lost her browse
    // city when she came back. SceneStorage lives for the app session
    // and is cleared on app termination, which matches "remember until
    // they close the app".
    @SceneStorage("ladder.browseCity") private var browseCity: String?
    @SceneStorage("ladder.browseTier") private var browseTier: Int?
    @SceneStorage("ladder.browseNTRP") private var browseNTRP: Double?
    /// Yellow-ball age-group override. nil = my own age group (default
    /// for yellow players) OR not applicable (T1-T4, adults). Set when
    /// a yellow player picks a different bucket (e.g., a 14U player
    /// browsing the 16U ladder). The split is MANDATORY for yellow -
    /// the picker chip has no "All ages" option per Tara's spec.
    @SceneStorage("ladder.browseYellowAgeGroup") private var browseYellowAgeGroup: String?
    /// Age bracket override. nil = my own bracket (default). true = browsing 18+
    /// (adult NTRP ladders). false = browsing under-18 (junior tiered ladders).
    /// Set from the Browse sheet so users can see ladders on the other side
    /// without having to switch accounts. Cross-bracket challenges remain
    /// blocked - see canChallenge(_:).
    @SceneStorage("ladder.browseAdult") private var browseAdult: Bool?
    @State private var showCityBrowser = false
    @State private var showMyProfile = false

    // Search
    @State private var searchQuery = ""
    @State private var searchResults: [Profile] = []
    @State private var searchTask: Task<Void, Never>?
    @State private var isSearching = false

    @AppStorage("myAvatarUrl") private var cachedAvatarUrl: String = ""
    @State private var filterByAgeGroup = false
    @State private var filterByTier = true   // default: show only my tier
    @SceneStorage("ladder.genderFilter") private var genderFilter: String?  // "Boys" / "Girls" — defaults to user's own gender, persists for the session
    @State private var showTierInfoSheet = false

    // Singles/Doubles (REQ-X2, John 2026-08-26). A ranked list has to be one
    // or the other, so this is a switch, not a merge. SceneStorage for the
    // same reason as browseCity: switching tabs and coming back should land
    // where you were.
    enum LadderMode: String { case singles, doubles }
    @SceneStorage("ladder.mode") private var ladderModeRaw: String?
    private var ladderMode: LadderMode { LadderMode(rawValue: ladderModeRaw ?? "") ?? .singles }
    /// Doubles v1 is an adult bracket, so juniors never see the switch —
    /// showing it and then explaining it doesn't apply would be worse.
    private var showsFormatSwitch: Bool { myProfile?.canPlayDoubles == true }
    @StateObject private var doublesVM = DoublesEnrollmentViewModel()
    /// Pushes the team screen from the "not on a team" strip. A binding so
    /// the pop back can trigger a reload — the strip has to notice that a
    /// registration just happened.
    @State private var showDoublesTeam = false

    // Friendship gate (Apr 2026 policy):
    //   - Adult ↔ adult: open, no friendship required
    //   - Anyone under 18 involved: must be accepted friends
    // friendshipsByOther is keyed by the OTHER user's id so we can answer
    // "what's my relationship with this player?" in O(1) without a network
    // call from the ladder row tap handler.
    @State private var friendshipsByOther: [UUID: Friendship] = [:]
    /// When non-nil, the actionable "Add as friend before challenging" alert
    /// is shown for this player. Cleared by Cancel or Send Request.
    @State private var friendRequestTarget: Profile? = nil

    private let repo = ProfileRepository()
    private let friendshipRepo = FriendshipRepository()
    private var userId: UUID? { auth.userId }

    // MARK: - Season

    // Season 1 started March 1, 2026 - resets every 4 months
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

    /// Bracket currently being viewed.
    ///
    /// 🚨 Hard rule (Tara 2026-05-04, see CLAUDE.md): 18+ and U18 users NEVER
    /// see each other or interact. The `browseAdult` cross-bracket toggle that
    /// briefly existed in dd9f4fd is intentionally ignored here - there is no
    /// supported way to view the other bracket's ladder. The state variable is
    /// kept only because the CityBrowserSheet binding signature still uses it;
    /// it's effectively dead.
    private var activeAdult: Bool {
        // Admins only (John 2026-09-10): the console needs to see every
        // ladder, orange through yellow. RLS lets an admin read across the
        // wall (2026_09_10_admin_reads_all_brackets.sql); for anyone else
        // browseAdult is ignored exactly as before.
        if isAdmin, let b = browseAdult { return b }
        return myProfile?.isAdult ?? false
    }

    /// False for everyone but an admin who has flipped the bracket toggle.
    /// Every caller (banner, pill, rank suppression) reads this, so a
    /// non-admin still gets the same-bracket experience unconditionally.
    private var isBrowsingOtherBracket: Bool {
        isAdmin && browseAdult != nil && browseAdult != (myProfile?.isAdult ?? false)
    }

    /// Is the user browsing a gender ladder other than their own?
    /// Each gender has its own independent ladder - cross-gender matches don't affect ranking.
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
        // Bracket isolation - adults and juniors are on different ladders.
        // The user can browse the OTHER bracket via `browseAdult`; cross-
        // bracket challenges remain blocked in canChallenge(_:).
        cityFiltered = cityFiltered.filter { $0.isAdult == activeAdult }
        // Bucket filter: 18+ uses NTRP, under-18 uses tier. Fallback to the
        // user's own bucket only when browsing their own bracket - when
        // browsing the OTHER side they may not have a counterpart bucket.
        if activeAdult {
            let myNTRP = (myProfile?.isAdult == true) ? myProfile?.ntrp : nil
            if let bucket = browseNTRP ?? myNTRP {
                cityFiltered = cityFiltered.filter { ($0.ntrp).map { NTRP.sameBucket($0, bucket) } ?? false }
            }
        } else {
            let myT = (myProfile?.isAdult == false) ? myProfile?.tier : nil
            if let bt = browseTier ?? myT {
                cityFiltered = cityFiltered.filter { $0.tier == bt }
            }
            // Yellow-ball (T5/T6) age-group split. MANDATORY for yellow:
            // each (12U/14U/16U/18U) is its own ladder. Defaults to the
            // viewer's own age group; the age-picker chip below lets
            // them switch to browse another bucket.
            let activeTier = browseTier ?? myT
            if activeTier == 5 || activeTier == 6 {
                let target = browseYellowAgeGroup ?? myProfile?.yellowAgeGroup
                if let target {
                    cityFiltered = cityFiltered.filter { $0.yellowAgeGroup == target }
                }
            }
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
    /// Mirrors `ladderPlayers` filtering - including system isolation -
    /// so the rank shown in the info card matches the displayed list.
    private var myRankInCity: Int? {
        guard let uid = userId else { return nil }
        // Browsing the other bracket means you're not on this ladder.
        if isBrowsingOtherBracket { return nil }
        let normMyCity = Self.normalizeCity(myCity).lowercased()
        var cityAll = players
            .filter { Self.normalizeCity($0.city ?? "").lowercased() == normMyCity }
        cityAll = cityAll.filter { $0.isAdult == activeAdult }
        if activeAdult {
            let myNTRP = (myProfile?.isAdult == true) ? myProfile?.ntrp : nil
            if let bucket = browseNTRP ?? myNTRP {
                cityAll = cityAll.filter { ($0.ntrp).map { NTRP.sameBucket($0, bucket) } ?? false }
            }
        } else {
            let myT = (myProfile?.isAdult == false) ? myProfile?.tier : nil
            if let bt = browseTier ?? myT {
                cityAll = cityAll.filter { $0.tier == bt }
            }
            // Mirror the yellow-ball age-group split from `ladderPlayers`
            // so myRankInCity stays consistent with the rendered list.
            let activeTier = browseTier ?? myT
            if activeTier == 5 || activeTier == 6 {
                let target = browseYellowAgeGroup ?? myProfile?.yellowAgeGroup
                if let target {
                    cityAll = cityAll.filter { $0.yellowAgeGroup == target }
                }
            }
        }
        // Gender filter - must match the ladder view's gender filter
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

                // Custom header - avatar in top right without Liquid Glass pill
                VoleeHeader(title: "Ladder", trailing: {
                    Button { showMyProfile = true } label: {
                        AvatarView(url: myProfile?.avatar_url ?? (cachedAvatarUrl.isEmpty ? nil : cachedAvatarUrl), size: 36, name: myProfile?.display_name)
                            .overlay(Circle().stroke(Theme.purple.opacity(0.4), lineWidth: 1.5))
                    }
                    .buttonStyle(.haptic)
                })

                if showsFormatSwitch {
                    formatSwitch
                        .padding(.horizontal, 18)
                        .padding(.top, 10)
                }

                if showsFormatSwitch && ladderMode == .doubles {
                    doublesLadderContent
                } else {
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
            }
            .background(Theme.bgGradient.ignoresSafeArea())
            .navigationDestination(isPresented: $showDoublesTeam) {
                if let uid = userId { DoublesEnrollmentView(userId: uid) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .challengesChanged)) { _ in
                if ladderMode == .doubles, let uid = userId { Task { await doublesVM.load(userId: uid) } }
            }
            .onChange(of: showDoublesTeam) { _, presented in
                // Coming back from the team screen: they may have just
                // registered, and the strip above the ladder must notice.
                if !presented, let uid = userId {
                    Task { await doublesVM.load(userId: uid) }
                }
            }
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
            // Run player + friendship loads concurrently so the friend gate
            // is ready as soon as players render. Sequential awaits left a
            // small window where tapping Challenge surfaced "Add as Friend?"
            // for actual friends.
            async let players: () = loadPlayers()
            async let friends: () = loadFriendships()
            _ = await (players, friends)
            // Default bucket filter to my own - tier for juniors, NTRP for adults.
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
        .onAppear {
            // Refresh the friend cache when the user returns to this tab -
            // they may have just accepted a request in the Social tab and
            // the cached map would otherwise still say "not friends" until
            // the next app launch.
            Task { await loadFriendships() }
        }
        .onChange(of: sportFilter) { _, _ in Task { await loadPlayers() } }
        .onChange(of: searchQuery) { _, newValue in performSearch(newValue) }
        .sheet(item: $challengeTarget) { player in
            if let uid = userId {
                SendChallengeView(player: player, myUserId: uid) { }
            }
        }
        // Reused for short informational alerts about challenge eligibility
        // (e.g., "friend request already pending"). The actionable
        // "Add as friend?" prompt uses friendRequestTarget below instead.
        .alert("Heads up",
               isPresented: Binding(
                get: { ineligibleAlert != nil },
                set: { if !$0 { ineligibleAlert = nil } })
        ) {
            Button("OK", role: .cancel) { ineligibleAlert = nil }
        } message: {
            Text(ineligibleAlert ?? "")
        }
        // Friend-required gate for any challenge involving a junior. Shows a
        // 2-button alert: Cancel or Send Request. Sending fires the friendship
        // RPC, optimistically caches a pending row, and surfaces a follow-up
        // info alert via ineligibleAlert.
        .alert(
            "Add as Friend?",
            isPresented: Binding(
                get: { friendRequestTarget != nil },
                set: { if !$0 { friendRequestTarget = nil } }
            ),
            presenting: friendRequestTarget
        ) { player in
            Button("Cancel", role: .cancel) { friendRequestTarget = nil }
            Button("Send Request") {
                let target = player
                friendRequestTarget = nil
                Task { await sendFriendRequestForChallenge(to: target) }
            }
        } message: { player in
            Text("You must add \(player.display_name) as a friend before challenging them.")
        }
        .sheet(isPresented: $showCityBrowser) {
            CityBrowserSheet(
                allCities: allCities,
                myCity: myCity,
                myTier: myProfile?.tier,
                myNTRP: myProfile?.ntrp,
                myIsAdult: myProfile?.isAdult ?? false,
                myYellowAgeGroup: myProfile?.yellowAgeGroup,
                allowBracketSwitch: isAdmin,
                browseCity: $browseCity,
                browseTier: $browseTier,
                browseNTRP: $browseNTRP,
                browseAdult: $browseAdult,
                genderFilter: $genderFilter,
                browseYellowAgeGroup: $browseYellowAgeGroup
            )
        }
        .sheet(isPresented: $showTierInfoSheet) {
            TierInfoSheet(currentTier: browseTier ?? myProfile?.tier ?? 1)
        }
        .task { isAdmin = (try? await AdminRepository().isAdmin()) ?? false }
    }

    // MARK: - Singles / Doubles (REQ-X2)

    /// Same pill styling as the Challenges tab's Upcoming/Open/Past strip, so
    /// the two tabs read as one system.
    private var formatSwitch: some View {
        HStack(spacing: 8) {
            ForEach([LadderMode.singles, .doubles], id: \.rawValue) { mode in
                let on = ladderMode == mode
                // Selected state takes the colour of the side it selects.
                let tint = mode == .doubles ? Theme.doubles : Theme.purple
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { ladderModeRaw = mode.rawValue }
                } label: {
                    Text(mode == .singles ? "Singles" : "Doubles")
                        .font(.system(size: 13, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? tint : Theme.sub)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(on ? tint.opacity(0.10) : Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.haptic)
                .accessibilityIdentifier("ladder_mode_\(mode.rawValue)")
            }
        }
    }

    /// The doubles side of the tab. The standings view is the one that used
    /// to be pushed from the hub, embedded rather than rewritten; what's new
    /// is the strip above it for a player with no team, which is the second
    /// place (after Home) doubles gets discovered.
    @ViewBuilder
    private var doublesLadderContent: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()

            if let uid = userId {
                switch doublesVM.stage {
                case .loading:
                    ProgressView("Loading doubles…")
                        .foregroundStyle(Theme.sub)

                case .failed(let message):
                    doublesNotice(icon: "exclamationmark.triangle",
                                  title: "Couldn't load doubles",
                                  detail: message)

                case .ineligible(let reason, let fixHint):
                    doublesNotice(icon: "person.2.slash", title: reason, detail: fixHint)

                case .registrationClosed(let seasonName):
                    doublesNotice(icon: "calendar.badge.clock",
                                  title: "Registration is closed",
                                  detail: seasonName.map { "\($0) is already under way. We'll let you know when the next season opens." }
                                      ?? "There's no doubles season open right now.")

                default:
                    if let ladder = doublesVM.stage.ladder {
                        VStack(spacing: 0) {
                            if doublesVM.stage.team == nil {
                                doublesRegisterStrip
                                    .padding(.horizontal, 16)
                                    .padding(.top, 10)
                            }
                            DoublesLadderView(ladder: ladder, userId: uid)
                        }
                    }
                }
            }
        }
        .task {
            if let uid = userId { await doublesVM.load(userId: uid) }
        }
    }

    /// "You're not on a team" — with the way in, and the price (Kat D4).
    private var doublesRegisterStrip: some View {
        Button { showDoublesTeam = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.2.badge.plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.doubles)
                VStack(alignment: .leading, spacing: 2) {
                    Text("You're not on a team yet")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text("Register with friends — free.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                }
                Spacer()
                Text("Register")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Theme.doubles)
                    .clipShape(Capsule())
            }
            .padding(12)
            .voleeCard(border: Theme.doubles, opacity: 0.35)
        }
        .buttonStyle(.haptic)
        .accessibilityIdentifier("ladder_doubles_register")
    }

    private func doublesNotice(icon: String, title: String, detail: String?) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 36))
                .foregroundStyle(Theme.sub.opacity(0.5))
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
            if let detail {
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.sub)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Combined Info Card

    private var ladderInfoCard: some View {
        let me = myProfile
        let tier = me?.tier ?? 0
        let tierColor = TierMeta.color(for: tier)
        let normMyCity = Self.normalizeCity(myCity).lowercased()
        // Count players in the current ladder (tier OR NTRP bucket - keep
        // the same system isolation as `ladderPlayers`).
        let tierFilteredCount: Int = {
            var cityPlayers = players.filter { Self.normalizeCity($0.city ?? "").lowercased() == normMyCity }
            cityPlayers = cityPlayers.filter { $0.isAdult == activeAdult }
            if activeAdult {
                let myNTRP = (me?.isAdult == true) ? me?.ntrp : nil
                if let bucket = browseNTRP ?? myNTRP {
                    cityPlayers = cityPlayers.filter { ($0.ntrp).map { NTRP.sameBucket($0, bucket) } ?? false }
                }
            } else {
                let myT = (me?.isAdult == false) ? me?.tier : nil
                if let bt = browseTier ?? myT {
                    cityPlayers = cityPlayers.filter { $0.tier == bt }
                }
                let activeTier = browseTier ?? myT
                if activeTier == 5 || activeTier == 6 {
                    let target = browseYellowAgeGroup ?? me?.yellowAgeGroup
                    if let target {
                        cityPlayers = cityPlayers.filter { $0.yellowAgeGroup == target }
                    }
                }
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
                // ("Unranked" chip on other-city browse removed
                // 2026-05-11 - Tara wants the word gone. The existing
                // "Challenges here won't affect your home ranking"
                // banner below still conveys the same meaning in full
                // sentences without the chip.)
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

            // Row 2: rank · season · tier - all in one line
            HStack(spacing: 0) {
                // Rank (within tier). Hidden when browsing another bracket -
                // you don't have a rank on a ladder you're not on.
                if !isBrowsingOtherCity, !isBrowsingOtherBracket, let rank = myRankInCity, tierFilteredCount > 0 {
                    LadderInfoChip(
                        icon: "list.number",
                        text: "#\(rank) of \(tierFilteredCount)",
                        color: Theme.purple
                    )
                } else if !isBrowsingOtherCity, !isBrowsingOtherBracket {
                    // Player has joined but hasn't played any ladder
                    // matches yet - they don't have a position. "No
                    // Rank Yet" reads as a state ("you're not on the
                    // board yet") rather than the verboten "Unranked"
                    // tag.
                    LadderInfoChip(icon: "list.number", text: "No Rank Yet", color: Theme.sub)
                } else if isBrowsingOtherBracket {
                    LadderInfoChip(
                        icon: "person.crop.rectangle.stack.fill",
                        text: activeAdult ? "18+" : "Under 18",
                        color: Theme.gold
                    )
                }

                // Season
                LadderInfoChip(
                    icon: "calendar.badge.clock",
                    text: "S\(currentSeasonNumber) · \(daysUntilReset)d",
                    color: Theme.purple
                )

                // Bucket chip - NTRP for the 18+ bracket, tier for under 18.
                // Follows `activeAdult` (so cross-bracket browsing flips the
                // chip type). Falls back to the user's own bucket only when
                // browsing their own bracket - otherwise we render "All NTRPs"
                // / "All Tiers" to match the unfiltered list below.
                if activeAdult {
                    let myNTRP = (me?.isAdult == true) ? me?.ntrp : nil
                    if let activeNTRP = browseNTRP ?? myNTRP {
                        // Tara 2026-05-03: "take out the NTRP". USTA already
                        // implies NTRP - saying both is redundant. Mirrors
                        // the city-browser FilterRow value (also "USTA X.X").
                        LadderInfoChip(
                            icon: "figure.tennis",
                            text: "USTA \(NTRP.label(for: activeNTRP))",
                            color: Theme.purple
                        )
                    } else {
                        LadderInfoChip(
                            icon: "figure.tennis",
                            text: "All ratings",
                            color: Theme.sub
                        )
                    }
                } else {
                    // Tier is required when viewing under-18 - no "All
                    // Tiers" path. Defensive fallback to T1.
                    //
                    // Yellow tiers (T5 / T6) are sub-bucketed by age
                    // group. Folded into the same chip ("T5 · 16U") so
                    // the info card doesn't grow a second pill -
                    // readable at small widths. Change still happens
                    // via the Browse sheet's nested tier picker.
                    let myT = (me?.isAdult == false) ? me?.tier : nil
                    let bt = browseTier ?? myT ?? 1
                    let btColor = TierMeta.color(for: bt)
                    let activeAge = browseYellowAgeGroup ?? me?.yellowAgeGroup
                    let isYellow = (bt == 5 || bt == 6)
                    // 2026-05-18: show the ball-color name, not the raw
                    // tier integer. Internal tier still keys ladder
                    // segmentation.
                    let chipText: String = isYellow
                        ? "\(TierMeta.name(for: bt)) · \(displayAgeGroup(activeAge) ?? "Age?")"
                        : TierMeta.name(for: bt)
                    let isBrowsingOtherAge = isYellow
                        && browseYellowAgeGroup != nil
                        && browseYellowAgeGroup != me?.yellowAgeGroup
                    Button { showTierInfoSheet = true } label: {
                        LadderInfoChip(
                            icon: TierMeta.icon(for: bt),
                            text: chipText,
                            color: isBrowsingOtherAge ? Theme.gold : btColor
                        )
                    }
                    .buttonStyle(.haptic)
                }

                // Gender filter chip - display-only. Per CLAUDE.md, gender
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
        } else {
            // Standardized cross-ladder notice. Tara 2026-05-13: "if you
            // change from mens to womens, or you city, it should say
            // 'challenges on another ladder wont affect your standing' -
            // this message should go for 18U and 18+, any time ur not
            // on your exact ladder, just have that standardized message".
            // One message text covers all three browsing dimensions
            // (city, gender, bracket) - no bracket-specific wording,
            // no special casing for "city + gender". And the banner
            // renders BEFORE the populated/empty branch so it shows
            // even when the cross-ladder has zero players.
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if isBrowsingOtherCity || isBrowsingOtherGender || isBrowsingOtherBracket {
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.gold)
                            Text("Challenges on another ladder won't affect standing")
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

                    if ladderPlayers.isEmpty {
                        emptyState(icon: "person.3", message: "No players in \(activeCity) yet\nBe the first!")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    } else {
                        rankListNew(ladderPlayers)
                            .padding(.horizontal, 18)
                            .padding(.top, (isBrowsingOtherCity || isBrowsingOtherGender || isBrowsingOtherBracket) ? 0 : 8)
                    }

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
                // the trailing edge. A Spacer does NOT keep the chip clear of
                // the content the way this used to claim - a Spacer only takes
                // what's left over, so a long name plus an Inactive pill
                // collapsed it to nothing and the chip drew straight on top
                // (Kat 2026-08-19, "Karen Daniels Lynch"). The row reserves
                // the chip's footprint instead. The chip is a real Button so
                // taps on it fire its action; taps anywhere else on the row
                // hit the NavigationLink underneath.
                ZStack(alignment: .trailing) {
                    NavigationLink(value: player.id) {
                        LadderRow(
                            player: player,
                            rank: rank,
                            isMe: player.id == userId,
                            reserveChipSpace: player.id != userId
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
            gender: profile.gender,
            ntrp: profile.ntrp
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
    /// May 2026 policy (Tara, updated 2026-05-17 — see CLAUDE.md):
    ///   - **Cross-bracket (18+ ↔ U18): blocked entirely.** No friend escape.
    ///     Use the self-logged "casual match" flow if you played a parent /
    ///     older sibling / younger family member off the platform.
    ///   - Both adults (18+): allowed unconditionally.
    ///   - Both juniors (under 18) ON THE SAME LADDER: allowed unconditionally.
    ///     "Same ladder" = same (city, gender, tier, age_group_if_yellow).
    ///     Friend gate only kicks in for cross-ladder junior challenges
    ///     (different tier, different city, different age bucket, etc.).
    private func canChallenge(player: Profile) -> Bool {
        guard let me = myProfile, player.id != userId else { return false }
        if me.isAdult != player.isAdult { return false }            // hard wall
        if me.isAdult && player.isAdult { return true }
        if Self.sameLadder(me, player) { return true }
        return friendshipsByOther[player.id]?.isAccepted == true
    }

    /// Same-ladder check for the junior friend-gate bypass (Tara 2026-05-17).
    /// "Same ladder" mirrors the LadderView filter logic exactly: same
    /// normalized city, same gender (canonicalized via `displayLadderGender`
    /// so Boys/Mens cross-form is handled), same tier. For yellow tiers
    /// (T5/T6) the age bucket must also match.
    ///
    /// Callers should not invoke this for adult-vs-adult pairs - they're
    /// already open. For cross-bracket pairs the caller must already have
    /// returned false. Returns false defensively if any required field is
    /// missing on either side.
    static func sameLadder(_ a: Profile, _ b: Profile) -> Bool {
        guard a.isAdult == b.isAdult, a.isAdult == false else { return false }
        let aCity = Self.normalizeCity(a.city ?? "").lowercased()
        let bCity = Self.normalizeCity(b.city ?? "").lowercased()
        guard !aCity.isEmpty, aCity == bCity else { return false }
        guard let aG = a.displayLadderGender?.lowercased(),
              let bG = b.displayLadderGender?.lowercased(),
              aG == bG else { return false }
        guard let aT = a.tier, let bT = b.tier, aT == bT else { return false }
        // For yellow tiers the age bucket is part of the ladder identity.
        // sharesYellowAgeBucket returns true for non-yellow pairs.
        return a.sharesYellowAgeBucket(b)
    }

    /// Tap handler for an inline Challenge button. Cross-bracket gets a
    /// dedicated alert pointing at self-logged casual matches. Same-bracket
    /// junior pair on the SAME ladder skips the friend gate (Tara 2026-05-17).
    /// Cross-ladder junior pair without friendship gets the actionable
    /// "Add as Friend?" prompt, or an info alert if a request is already
    /// pending.
    private func handleChallengeTap(player: Profile) {
        guard let me = myProfile, player.id != userId else { return }
        // Subscription gate FIRST (Tara 2026-05-30 / Apple Review 2.1).
        // Fire the renewal prompt the instant they tap Challenge from
        // the ladder, before any sheet opens.
        if !Subscription.isActiveSync {
            ineligibleAlert = Subscription.expiredBody
            return
        }
        // Hard wall - cross-bracket cannot challenge. Direct the user to
        // the self-logged casual match flow (Challenges → Past → "Log a
        // match") instead of pretending a friendship would help.
        if me.isAdult != player.isAdult {
            ineligibleAlert = "Adult and youth ladders are completely separate. To track a match against a parent or sibling outside your age group, log a friendly match in Challenges → Past."
            return
        }
        // Both adults - open challenge, no friend gate.
        if me.isAdult && player.isAdult {
            challengeTarget = makeNearbyPlayer(player)
            return
        }
        // Both juniors on the same ladder - no friend gate either.
        if Self.sameLadder(me, player) {
            challengeTarget = makeNearbyPlayer(player)
            return
        }
        // Both juniors but DIFFERENT ladder → friendship required.
        let f = friendshipsByOther[player.id]
        if f?.isAccepted == true {
            challengeTarget = makeNearbyPlayer(player)
            return
        }
        if let f, f.isPending {
            if f.user_id == userId {
                ineligibleAlert = "Friend request already sent. You can challenge \(player.display_name) once they accept."
            } else {
                ineligibleAlert = "\(player.display_name) sent you a friend request. Accept it from your Friends tab to challenge them."
            }
        } else {
            // No relationship yet → surface the actionable prompt.
            friendRequestTarget = player
        }
    }

    // MARK: - Friendship loading

    /// One-shot load of every friendship involving me, keyed by the OTHER
    /// user's id so the ladder row tap handler can answer "are we friends?"
    /// in O(1). Re-runs on .task and after Send Request completes.
    private func loadFriendships() async {
        guard let uid = userId else { return }
        let all = (try? await friendshipRepo.fetchMyFriends(userId: uid)) ?? []
        var byOther: [UUID: Friendship] = [:]
        for f in all {
            let other = f.user_id == uid ? f.friend_id : f.user_id
            byOther[other] = f
        }
        friendshipsByOther = byOther
    }

    /// Fires the friend-request RPC for `player` and surfaces a follow-up
    /// info alert. Optimistically inserts a pending Friendship into the local
    /// cache so a second tap on the same player shows "request already sent".
    private func sendFriendRequestForChallenge(to player: Profile) async {
        guard let uid = userId else { return }
        do {
            try await friendshipRepo.sendFriendRequest(fromUser: uid, toUser: player.id)
            // Optimistic local pending row so the gate immediately reflects
            // "I sent a request" instead of allowing another Send Request tap.
            friendshipsByOther[player.id] = Friendship(
                id: UUID(),
                user_id: uid,
                friend_id: player.id,
                status: "pending",
                created_at: Date()
            )
            ineligibleAlert = "Friend request sent to \(player.display_name). You can challenge them once they accept."
        } catch {
            ineligibleAlert = "Couldn't send friend request. \(error.localizedDescription)"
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
                        // Same overlay pattern as the main ladder list - the
                        // row card stays full-width and the chip sits on top
                        // of the trailing edge.
                        ZStack(alignment: .trailing) {
                            NavigationLink(value: profile.id) {
                                LadderSearchRow(
                                    profile: profile,
                                    isMe: profile.id == userId,
                                    showChevron: profile.id == userId,
                                    reserveChipSpace: profile.id != userId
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
        // Filter locally from the already-loaded ladder players for instant
        // results. This also restricts results to ladder participants only.
        // Hard wall (CLAUDE.md): never surface cross-bracket players, even
        // by exact name match. The discovery rule is no exceptions.
        let lq = q.lowercased()
        let normActive2 = Self.normalizeCity(activeCity).lowercased()
        let myAdult = myProfile?.isAdult ?? false
        let cityPlayers = players.filter {
            $0.isAdult == myAdult
            && Self.normalizeCity($0.city ?? "").lowercased() == normActive2
        }
        // Search hits display_name (first + last), username, OR city.
        // username added 2026-05-17 (Tara) - testers had picked
        // usernames + tried searching by them; before this, only
        // first/last + city were matched, so e.g. "tara99" returned
        // nothing even when Tara's profile had username="tara99".
        let localResults = cityPlayers.filter {
            $0.display_name.lowercased().contains(lq) ||
            ($0.username ?? "").lowercased().contains(lq) ||
            ($0.city ?? "").lowercased().contains(lq)
        }.sorted { $0.rating > $1.rating }
        searchResults = localResults
    }
}

// MARK: - Ladder Search Bar
//
// Note: TierSection + TierLadderRow used to live here for a multi-tier list
// view; both were unused after the single-tier ladder UI shipped. Removed
// April 2026 along with the matching `NTRP.canChallenge` helper they were
// the last consumers of.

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
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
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
    /// Reserves the overlaid chip's footprint - same reason as LadderRow's.
    var reserveChipSpace: Bool = false

    var body: some View {
        HStack(spacing: 14) {
            AvatarView(url: profile.avatar_url, size: 44, name: profile.display_name)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(profile.display_name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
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
                // because every row is the same tier - redundant.)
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

            Spacer(minLength: 8)

            if showChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.sub)
            } else if reserveChipSpace {
                InlineChallengeChip { }
                    .hidden()
                    .accessibilityHidden(true)
            }
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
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

            // Podium flourish for top 3 - subtle SF Symbol in the metal color
            // replaces the emoji medal. Reads as tournament-y without clashing.
            if let symbol = podiumIcon {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(accent)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(accent.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(accent.opacity(0.45), lineWidth: 1.25)
        )
    }
}

// MARK: - Ladder Row (City)

private struct LadderRow: View {
    let player: Profile
    let rank: Int
    let isMe: Bool
    /// Reserves the trailing Challenge chip's footprint. The chip is an
    /// OVERLAY (see rankListNew), so it contributes nothing to this row's
    /// layout - without the reserve the name and tags expand underneath it.
    var reserveChipSpace: Bool = false

    var body: some View {
        HStack(spacing: 10) {
            RankBadge(rank: rank)

            AvatarView(url: player.avatar_url, size: 30, name: player.display_name)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(player.display_name)
                        .font(.system(size: 14, weight: isMe ? .bold : .semibold))
                        .foregroundStyle(isMe ? Theme.purple : Theme.text)
                        .lineLimit(1)
                    if isMe {
                        VoleeMarkerPill(text: "You", solid: true, tint: Theme.purple)
                    }
                }

                // Tags get their own line instead of competing with the name
                // for one. Kat 2026-08-19: stacked, so a long name can't
                // squeeze them into wrapping or push them under the chip.
                //
                // Inactive renders only when the player has been idle for
                // >= 4 weeks (matching the server-side activity-decay grace
                // window), letting viewers spot ghost accounts at the top of
                // the ladder without wasting a challenge on them. Compact
                // here: the week count is detail a list row doesn't need,
                // and the profile page still carries it.
                if player.utr != nil || player.isInactive {
                    HStack(spacing: 6) {
                        if let utr = player.utr {
                            UTRPill(utr: utr)
                        }
                        InactivePill(weeks: player.inactiveWeeks, compact: true)
                    }
                }
            }

            Spacer(minLength: 8)

            if reserveChipSpace {
                // A real chip, hidden. Reserving with the component itself
                // rather than a hardcoded width keeps the two in step if the
                // chip's label or padding ever change.
                InlineChallengeChip { }
                    .hidden()
                    .accessibilityHidden(true)
            }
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
// Slightly smaller than the global .voleeChip() style - designed to sit on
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
// nothing when utr is nil - keeps the row clean for players who haven't set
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
    /// The user's actual bracket (passed in instead of derived from myNTRP
    /// so it works even when the user has no NTRP set yet).
    let myIsAdult: Bool
    /// The user's own yellow-ball age group, derived from DOB. nil for
    /// non-yellow profiles. Used as the default when they drill into
    /// T5 / T6 in the tier picker.
    let myYellowAgeGroup: String?
    /// Admins only: shows the 18+ / Under 18 toggle. Off for everyone else,
    /// where the hard rule (Tara 2026-05-04) keeps the brackets apart.
    var allowBracketSwitch: Bool = false
    @Binding var browseCity: String?
    @Binding var browseTier: Int?
    @Binding var browseNTRP: Double?
    /// nil = use my own bracket. true = browse 18+. false = browse under 18.
    @Binding var browseAdult: Bool?
    @Binding var genderFilter: String?
    /// Yellow-ball age-group override. nil = use my own (for yellow
    /// players) or N/A (for non-yellow tiers). Set when the user picks
    /// a different bucket inside T5 / T6's drill-down.
    @Binding var browseYellowAgeGroup: String?
    @Environment(\.dismiss) private var dismiss

    // Staged selections - only committed to the bound filters on Confirm.
    @State private var stagedCity: String?
    @State private var stagedTier: Int?
    @State private var stagedNTRP: Double?
    @State private var stagedGender: String?
    /// Staged yellow-ball age group. Cleared when stagedTier moves out
    /// of T5 / T6 so a stale value doesn't leak across tier switches.
    @State private var stagedYellowAgeGroup: String?
    /// Staged bracket. Always non-nil (defaults to my own). When applied, we
    /// translate "same as my bracket" back to nil so the parent's
    /// browseAdult stays clean.
    @State private var stagedAdult: Bool = false
    @State private var didInit = false

    // Custom pickers replace SwiftUI Menu (which has Liquid Glass popovers
    // on iOS 26 that clash with the earth palette).
    @State private var showCityPicker = false
    @State private var showTierPicker = false
    @State private var showNTRPPicker = false
    @State private var showGenderPicker = false
    /// Sub-picker for the yellow-ball age group. Opened when the user
    /// taps the T5 or T6 row inside the tier picker. `pendingYellowTier`
    /// remembers which one so we can write back stagedTier on age
    /// selection.
    @State private var showAgePicker = false
    @State private var pendingYellowTier: Int?

    /// 2026-05-18 (Tara): tier picker collapsed from 6 -> 3 ball-color
    /// options. The numbers shown here are the LOWEST internal tier for
    /// each color (Orange=1, Green=3, Yellow=5). Picking Orange or Green
    /// commits that exact tier; picking Yellow drills into the age-group
    /// sub-picker first (which still writes either 5 or 6 depending on
    /// the age bucket - keeping the internal split available for later).
    /// Restore by changing this back to `Array(1...6)` and reverting the
    /// PickerOptionRow label below.
    private let allTiers: [Int] = [1, 3, 5]
    /// 12 USTA NTRP buckets, ascending. Used for the adult bucket picker.
    private let allNTRPBuckets: [Double] = NTRP.allBuckets

    /// Drives which bucket picker (tier vs NTRP) and which gender labels show.
    /// Reads from the staged bracket so flipping the toggle live-updates the
    /// pickers without an Apply roundtrip.
    private var isAdult: Bool { stagedAdult }

    /// Display value for the Tier/NTRP filter row.
    private var bucketValue: String {
        if isAdult {
            if let n = stagedNTRP { return "USTA \(NTRP.label(for: n))" }
            return "All NTRPs"
        } else {
            // Tier is required when browsing under-18 (no "All Tiers"
            // option). Fallback to T1 only as a paranoid default.
            let t = stagedTier ?? 1
            // Yellow tiers carry an age-group sub-bucket. Suffix it in
            // when set so the user can tell at a glance "I'm browsing
            // Yellow · 14U" rather than just "Yellow".
            // 2026-05-18: dropped the "T# · " prefix - we only show the
            // ball-color name now.
            if (t == 5 || t == 6), let age = stagedYellowAgeGroup {
                return "\(TierMeta.name(for: t)) · \(displayAgeGroup(age) ?? age)"
            }
            return TierMeta.name(for: t)
        }
    }

    /// Display value for the City filter row.
    private var cityValue: String {
        if let c = stagedCity, !c.isEmpty { return c }
        return myCity.isEmpty ? "Pick a city" : "\(myCity) · Home"
    }

    /// Tinting hint - gold when the user is browsing somewhere other than home.
    private var cityIsHome: Bool { stagedCity == nil || stagedCity?.lowercased() == myCity.lowercased() }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Browse",
                    leading: { VoleeBackButton { dismiss() } }
                )

                ScrollView {
                    VStack(spacing: 18) {
                        // 🚨 Hard rule (Tara 2026-05-04, see CLAUDE.md): 18+
                        // and U18 NEVER see each other. The bracket toggle
                        // appears for ADMINS ONLY (John 2026-09-10) so the
                        // console can browse every ladder; for everyone else
                        // `stagedAdult` is locked to their own bracket.
                        if allowBracketSwitch { bracketSection }

                        // Filter rows - settings-style, uniform, all on Theme.card
                        // with chevron + value. Each opens a focused picker.
                        VStack(spacing: 10) {
                            FilterRow(
                                icon: isAdult ? "figure.tennis" : TierMeta.icon(for: stagedTier ?? 1),
                                iconColor: !isAdult ? TierMeta.color(for: stagedTier ?? myTier ?? 1) : Theme.purple,
                                // Tara 2026-05-03: "NTRP" label was stacking
                                // with the "USTA" inside the value to read
                                // "NTRP USTA 3.5". Renamed to "Rating" so
                                // the row reads "Rating: USTA 3.5" cleanly.
                                label: isAdult ? "Rating" : "Tier",
                                value: bucketValue,
                                action: { isAdult ? (showNTRPPicker = true) : (showTierPicker = true) }
                            )

                            FilterRow(
                                icon: "person.fill",
                                iconColor: Theme.purple,
                                label: "Gender",
                                value: stagedGender ?? "All",
                                action: { showGenderPicker = true }
                            )

                            FilterRow(
                                icon: cityIsHome ? "house.fill" : "mappin.circle.fill",
                                iconColor: cityIsHome ? Theme.purple : Theme.gold,
                                label: "City",
                                value: cityValue,
                                action: { showCityPicker = true }
                            )
                        }
                        .padding(.horizontal, 18)
                    }
                    .padding(.top, 16)
                    .padding(.bottom, 24)
                }

                // Apply button - filters don't take effect until this is tapped.
                Button {
                    browseCity = stagedCity
                    // nil = my own bracket. Only an admin can stage the other
                    // one; for everyone else this is always nil.
                    browseAdult = (allowBracketSwitch && stagedAdult != myIsAdult) ? stagedAdult : nil
                    if stagedAdult {
                        browseNTRP = stagedNTRP
                        // Clear any stale yellow age-group when switching
                        // back to the adult NTRP bracket. Defensive -
                        // bracket switching is disabled today but kept
                        // in case Tara reopens it.
                        browseYellowAgeGroup = nil
                    } else {
                        browseTier = stagedTier
                        // Yellow tiers commit their age sub-bucket;
                        // non-yellow tiers clear it so a stale 14U
                        // doesn't leak when the user goes T5 -> T3.
                        if stagedTier == 5 || stagedTier == 6 {
                            browseYellowAgeGroup = stagedYellowAgeGroup
                        } else {
                            browseYellowAgeGroup = nil
                        }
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
                stagedTier = browseTier ?? myTier
                stagedNTRP = browseNTRP ?? myNTRP
                stagedGender = genderFilter
                stagedAdult = browseAdult ?? myIsAdult
                // Under-18 bracket requires a specific tier - never nil.
                // Default to T1 if we couldn't derive one (e.g., adult
                // viewing under-18 for the first time). Picker no longer
                // offers an "All Tiers" option, so stagedTier must be real.
                if !stagedAdult && stagedTier == nil { stagedTier = 1 }
                // Seed yellow age group: override > viewer's own. Only
                // meaningful when stagedTier is 5 or 6.
                if stagedTier == 5 || stagedTier == 6 {
                    stagedYellowAgeGroup = browseYellowAgeGroup ?? myYellowAgeGroup
                } else {
                    stagedYellowAgeGroup = nil
                }
                didInit = true
            }
            .sheet(isPresented: $showCityPicker) {
                BrowseCityPickerSheet(
                    allCities: allCities,
                    myCity: myCity,
                    selected: stagedCity
                ) { picked in
                    stagedCity = picked  // nil means "home city"
                }
            }
            .sheet(isPresented: $showTierPicker) {
                // No "All Tiers" option - each tier is its own ladder per
                // CLAUDE.md ("Each tier's ladder is completely separate"),
                // so mixing them in one view isn't meaningful. Caller code
                // guarantees stagedTier is always set when this picker
                // opens (see onAppear and switchBracket).
                //
                // T5 and T6 are special: yellow ball is sub-bucketed by
                // age group (12U / 14U / 16U / 18U) per Tara 2026-05-14.
                // Those rows render with a disclosure chevron and drill
                // into a sub-picker on tap instead of committing a tier.
                PickerSheet(title: "Ball Color", selected: stagedTier) {
                    ForEach(allTiers, id: \.self) { tier in
                        let isYellow = (tier == 5 || tier == 6)
                        // 2026-05-18: row label is just the ball color
                        // (no "T# · " prefix). "Yours" suffix still
                        // matches against either tier in the user's
                        // color bucket so an exact-tier match isn't
                        // needed.
                        let isMyColor = (myTier.map { ProfileRepository.tierName(for: $0) } ?? "") == TierMeta.name(for: tier)
                        PickerOptionRow(
                            label: TierMeta.name(for: tier) + (isMyColor ? "  (Yours)" : ""),
                            color: TierMeta.color(for: tier),
                            isSelected: stagedTier == tier,
                            showsDisclosure: isYellow
                        ) {
                            if isYellow {
                                // Drill into the age-group sub-picker
                                // without committing stagedTier yet -
                                // we only commit once an age is chosen
                                // so a back-tap from the sub-picker
                                // doesn't leak a half-applied state.
                                pendingYellowTier = tier
                                showTierPicker = false
                                DispatchQueue.main.async {
                                    showAgePicker = true
                                }
                            } else {
                                stagedTier = tier
                                stagedYellowAgeGroup = nil
                                showTierPicker = false
                            }
                        }
                    }
                }
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
            }
            // Yellow-ball age-group sub-picker. Reached by tapping T5 or
            // T6 in the tier picker. Picking an age commits both the
            // tier (from `pendingYellowTier`) and the age group, then
            // closes the sub-picker. No "All ages" option - the split
            // is mandatory per spec.
            //
            // Title kept short ("Age Group") to avoid colliding with
            // the VoleeBackButton in the header. The tier context is
            // surfaced in the body via the colored dot on each row +
            // a small subtitle.
            .sheet(isPresented: $showAgePicker) {
                let yellowTier = pendingYellowTier ?? stagedTier ?? 5
                PickerSheet(
                    title: "Age Group",
                    selected: stagedYellowAgeGroup
                ) {
                    // Inline subtitle so the user knows which ball color
                    // they're sub-bucketing inside.
                    Text(TierMeta.name(for: yellowTier))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(TierMeta.color(for: yellowTier))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                        .padding(.bottom, 4)
                    ForEach(YellowAgeGroup.allCases) { g in
                        PickerOptionRow(
                            label: "\(g.displayLabel) · \(g.description)" + (myYellowAgeGroup == g.rawValue ? "  (Yours)" : ""),
                            color: TierMeta.color(for: yellowTier),
                            isSelected: stagedYellowAgeGroup == g.rawValue
                        ) {
                            stagedTier = yellowTier
                            stagedYellowAgeGroup = g.rawValue
                            showAgePicker = false
                        }
                    }
                }
                .presentationDetents([.height(420)])
                .presentationDragIndicator(.visible)
            }
            // Adult NTRP picker - 7 buckets, 2.0 → 5.0+. Junior ladders are
            // intentionally absent: cross-system browsing isn't meaningful
            // (different rating math) and would just confuse.
            .sheet(isPresented: $showNTRPPicker) {
                PickerSheet(title: "NTRP", selected: stagedNTRP) {
                    ForEach(allNTRPBuckets, id: \.self) { ntrp in
                        let isMine = (myNTRP.map { NTRP.sameBucket($0, ntrp) } ?? false)
                        PickerOptionRow(
                            label: "USTA \(NTRP.label(for: ntrp))" + (isMine ? "  (Yours)" : ""),
                            color: Theme.purple,
                            // sameBucket so a legacy stagedNTRP > 5.0 still
                            // shows the checkmark on the 5.0+ row.
                            isSelected: stagedNTRP.map { NTRP.sameBucket($0, ntrp) } ?? false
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

    /// Two-segment bracket toggle. Inline (not a sheet) because there are only
    /// two options and switching brackets fundamentally rearranges the rest of
    /// the form - the user should see the change instantly.
    private var bracketSection: some View {
        let off = (stagedAdult != myIsAdult)
        let activeTint: Color = off ? Theme.gold : Theme.purple
        return VStack(alignment: .leading, spacing: 8) {
            Text("BRACKET")
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(Theme.sub)
                .padding(.horizontal, 18)

            HStack(spacing: 0) {
                bracketSegment(label: "18+", isSelected: stagedAdult == true, tint: activeTint) {
                    if !stagedAdult { switchBracket(toAdult: true) }
                }
                Divider()
                    .frame(width: 1)
                    .background(Theme.gold.opacity(0.25))
                bracketSegment(label: "Under 18", isSelected: stagedAdult == false, tint: activeTint) {
                    if stagedAdult { switchBracket(toAdult: false) }
                }
            }
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Theme.gold.opacity(0.30), lineWidth: 1)
            )
            .padding(.horizontal, 18)

            if off {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.gold)
                    Text("Browsing the other bracket. Cross-bracket matches aren't allowed.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                }
                .padding(.horizontal, 18)
            }
        }
    }

    /// Single segment of the bracket toggle. Filled tint when selected.
    private func bracketSegment(label: String, isSelected: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isSelected ? .white : Theme.sub)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(isSelected ? tint : Color.clear)
        }
        .buttonStyle(.haptic)
    }

    /// Flip the staged bracket. Bucket pickers are mutually exclusive across
    /// brackets (NTRP for adults, tier for juniors), so we reset the inactive
    /// bucket and translate gender across naming conventions where possible.
    /// Stays in `staged*` only - nothing commits until Apply.
    private func switchBracket(toAdult: Bool) {
        stagedAdult = toAdult
        if toAdult {
            // Moving to 18+. Drop tier (juniors-only). Default NTRP to mine
            // when I'm an adult, else leave nil = "All NTRPs".
            stagedTier = nil
            if stagedNTRP == nil { stagedNTRP = myIsAdult ? myNTRP : nil }
        } else {
            // Moving to under-18. Drop NTRP (adults-only). Tier picker no
            // longer has "All Tiers" - must always commit to a real tier.
            // Default to my tier (juniors) or T1 (adults browsing under-18).
            stagedNTRP = nil
            if stagedTier == nil {
                stagedTier = (!myIsAdult ? myTier : nil) ?? 1
            }
        }
        // Translate gender labels when the underlying meaning carries over.
        if let g = stagedGender?.lowercased() {
            if toAdult {
                if g == "boys" { stagedGender = "Mens" }
                else if g == "girls" { stagedGender = "Womens" }
            } else {
                if g == "mens" { stagedGender = "Boys" }
                else if g == "womens" { stagedGender = "Girls" }
            }
        }
    }
}

// MARK: - Filter Row

/// Settings-style row used in the Browse sheet. Left icon + label, right
/// value + chevron. Tapping the whole row triggers `action`. All filters in
/// the Browse sheet use this so the form reads as one coherent list.
private struct FilterRow: View {
    let icon: String
    let iconColor: Color
    let label: String
    let value: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(iconColor)
                    .frame(width: 22, alignment: .center)
                Text(label)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                Text(value)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.sub.opacity(0.6))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Theme.gold.opacity(0.25), lineWidth: 1)
            )
        }
        .buttonStyle(.haptic)
    }
}

// MARK: - Browse City Picker Sheet (search + scrollable list)

/// Dedicated city picker for the Browse sheet. Owns its own search state -
/// clears every time you reopen, so search context never leaks across
/// sessions. Selecting a city commits and dismisses; the parent's stagedCity
/// binding is updated through the onPick callback.
///
/// Named "Browse" to avoid colliding with the city picker used during
/// onboarding (Views/CityPickerView.swift).
private struct BrowseCityPickerSheet: View {
    let allCities: [String]
    let myCity: String
    let selected: String?
    let onPick: (String?) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var searchQuery = ""

    private var filteredCities: [String] {
        let others = allCities.filter { $0.lowercased() != myCity.lowercased() }
        guard !searchQuery.isEmpty else { return others }
        return others.filter { $0.lowercased().contains(searchQuery.lowercased()) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "City",
                    leading: { VoleeBackButton { dismiss() } }
                )

                // Search bar - matches the search style used elsewhere in
                // the app (cream card, gold border, magnifying glass icon).
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Theme.sub)
                    TextField("Search cities…", text: $searchQuery)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.words)
                    if !searchQuery.isEmpty {
                        Button { searchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Theme.sub)
                        }
                        .buttonStyle(.haptic)
                    }
                }
                .padding(12)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 8)

                ScrollView {
                    LazyVStack(spacing: 8) {
                        // Home city pinned at top (only when not searching).
                        if !myCity.isEmpty && searchQuery.isEmpty {
                            CityBrowserSectionHeader(text: "YOUR CITY")
                            CityBrowserRow(
                                icon: "house.fill",
                                iconColor: Theme.purple,
                                title: myCity,
                                isSelected: selected == nil
                            ) {
                                onPick(nil)
                                dismiss()
                            }
                        }

                        if !filteredCities.isEmpty {
                            CityBrowserSectionHeader(text: searchQuery.isEmpty ? "ALL CITIES" : "RESULTS")
                                .padding(.top, 4)
                            ForEach(filteredCities, id: \.self) { city in
                                CityBrowserRow(
                                    icon: "mappin.circle.fill",
                                    iconColor: Theme.purple,
                                    title: city,
                                    isSelected: selected == city
                                ) {
                                    onPick(city)
                                    dismiss()
                                }
                            }
                        } else if !searchQuery.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 24))
                                    .foregroundStyle(Theme.sub.opacity(0.4))
                                Text("No cities found")
                                    .foregroundStyle(Theme.sub)
                                    .font(.system(size: 14))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                }
            }
            .background(Theme.bgGradient.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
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
    /// When true, the row shows a trailing chevron and SUPPRESSES the
    /// selected-checkmark. Used for "this row opens a sub-picker"
    /// rows (e.g., T5 / T6 in the tier picker drilling into age groups).
    var showsDisclosure: Bool = false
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
                if showsDisclosure {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                } else if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(color)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected && !showsDisclosure ? color.opacity(0.10) : Theme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke((isSelected && !showsDisclosure) ? color.opacity(0.5) : Theme.gold.opacity(0.5),
                            lineWidth: (isSelected && !showsDisclosure) ? 1.25 : 1)
            )
        }
        .buttonStyle(.haptic)
    }
}

// MARK: - Tier Info Sheet

private struct TierInfoSheet: View {
    let currentTier: Int
    @Environment(\.dismiss) private var dismiss

    // 2026-05-18 (Tara): collapsed 6 tier pairs -> 3 ball-color rows.
    // `lowTier` / `highTier` are kept so the active-group highlight can
    // still light up when the viewer's tier falls inside the pair (e.g.
    // current=2 lights Orange). Internal tiers 1-6 unchanged in DB.
    private let groups: [(lowTier: Int, highTier: Int, name: String, ball: String, who: String, color: Color)] = [
        (1, 2, "Orange", "🟠", "Beginner ball - usually ages 8-10",     Color(red: 166/255, green:  80/255, blue:  45/255)),
        (3, 4, "Green",  "🟢", "Intermediate ball - usually ages 10-12", Color(red: 122/255, green: 140/255, blue:  90/255)),
        (5, 6, "Yellow", "🎾", "Standard ball - all advanced play",     Color(red: 161/255, green: 106/255, blue:  46/255)),
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Ball Colors",
                    leading: { VoleeBackButton { dismiss() } }
                )
                ScrollView {
                    VStack(spacing: 16) {
                        Text("Challenge Eligibility")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)

                    Text("You can challenge any friend in your ball-color group. Adults can challenge any other adult.")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.sub)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    // One row per ball color
                    VStack(spacing: 8) {
                        ForEach(groups, id: \.lowTier) { group in
                            let active = (group.lowTier...group.highTier).contains(currentTier)
                            HStack(spacing: 10) {
                                Text(group.ball)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(group.name)
                                        .font(.system(size: 13, weight: active ? .bold : .medium))
                                        .foregroundStyle(active ? group.color : Theme.text)
                                    Text(group.who)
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
                                        .background(group.color)
                                        .clipShape(Capsule())
                                }
                            }
                            .padding(12)
                            .background(active ? group.color.opacity(0.10) : Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12)
                                .stroke(active ? group.color.opacity(0.4) : Theme.gold.opacity(0.25), lineWidth: active ? 1.5 : 1))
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
/// monospaced number. No emojis - the badge carries tournament feel while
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
