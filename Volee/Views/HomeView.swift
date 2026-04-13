//
//  HomeView.swift
//  Volee
//
//  Created by John Dsouza on 2/25/26.
//

import SwiftUI

struct HomeView: View {
    @ObservedObject var auth: AuthViewModel
    @EnvironmentObject private var notificationManager: InAppNotificationManager

    @State private var profile: Profile?
    @State private var matches: [Match] = []
    @State private var matchOpponentNames: [UUID: String] = [:]
    @State private var ladderPosition: Int?
    @State private var challenges: [Challenge] = []
    @State private var challengeProfiles: [UUID: String] = [:]
    @State private var openChallenges: [Challenge] = []
    @State private var loading = true
    @State private var loadError: String?
    @AppStorage("myAvatarUrl") private var cachedAvatarUrl: String = ""
    @AppStorage("requestedTab") private var requestedTab: Int = -1

    // Response sheet
    @State private var respondTarget: Challenge? = nil
    // Open challenge respond sheet
    @State private var openRespondTarget: Challenge? = nil
    // Score confirmation
    @State private var confirmTarget: Challenge? = nil
    @State private var isConfirming = false
    @State private var isDisputing = false

    private let profileRepo = ProfileRepository()
    private let matchRepo = MatchRepository()
    private let challengeRepo = ChallengeRepository()

    private var currentChallenges: [Challenge] {
        challenges.filter { $0.isPending || $0.isAccepted || $0.isCounterOffered || $0.isScorePending }
    }

    // Pending received challenges that need a response
    private var pendingReceived: [Challenge] {
        challenges.filter { $0.isPending && $0.to_user == auth.userId }
    }

    // Counter-offers that I sent and the opponent countered back — I need to respond
    private var counterOffersToMe: [Challenge] {
        guard let uid = auth.userId else { return [] }
        return challenges.filter { $0.isCounterOffered && $0.from_user == uid }
    }

    // Accepted challenges whose scheduled time has passed (by at least 10 min) — score needs to be entered
    private var scoreEntryNeeded: [Challenge] {
        challenges.filter { c in
            c.isAccepted
            && c.scheduled_for != nil
            && c.scheduled_for!.addingTimeInterval(10 * 60) < Date()
        }
    }

    // Challenges where the OTHER player proposed a score and I need to confirm
    private var scoreConfirmations: [Challenge] {
        guard let uid = auth.userId else { return [] }
        return challenges.filter { $0.isScorePending && $0.proposed_by != uid }
    }

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView("Loading...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let profile {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {

                            // MARK: Combined Season Card
                            combinedSeasonCard(profile: profile)

                            // MARK: Error
                            if let err = loadError {
                                Text(err)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.red)
                            }

                            // MARK: Action Required
                            let actionCount = pendingReceived.count + scoreConfirmations.count + counterOffersToMe.count + scoreEntryNeeded.count
                            if actionCount > 0 {
                                actionRequiredSection
                            }

                            // MARK: Recent Ranked Results
                            if !recentRankedResults.isEmpty {
                                SectionHeader(title: "Recent Results")

                                ForEach(recentRankedResults) { match in
                                    HomeMatchResultRow(
                                        match: match,
                                        myUserId: auth.userId,
                                        opponentName: matchOpponentName(for: match)
                                    )
                                }
                            }

                            // Gold divider
                            Rectangle()
                                .fill(Theme.gold.opacity(0.45))
                                .frame(height: 1)
                                .padding(.vertical, 2)

                            // MARK: Open Challenges (nearby, posted by others)
                            let othersOpen = openChallenges.filter { $0.from_user != auth.userId }
                            if !othersOpen.isEmpty {
                                HStack {
                                    SectionHeader(title: "Open Challenges Nearby")
                                    Spacer()
                                    if othersOpen.count > 3 {
                                        Button {
                                            requestedTab = 2
                                        } label: {
                                            Text("See All (\(othersOpen.count))")
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(Theme.purple)
                                        }
                                    }
                                }

                                ForEach(othersOpen.prefix(3)) { c in
                                    HomeOpenChallengeRow(
                                        challenge: c,
                                        posterName: challengeProfiles[c.from_user] ?? "Player"
                                    ) {
                                        openRespondTarget = c
                                    }
                                }

                                if othersOpen.count > 3 {
                                    Button {
                                        requestedTab = 2
                                    } label: {
                                        Text("See All \(othersOpen.count) Open Challenges →")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(Theme.purple)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 10)
                                            .background(Theme.purple.opacity(0.08))
                                            .clipShape(RoundedRectangle(cornerRadius: 10))
                                    }
                                }

                                // Gold divider
                                Rectangle()
                                    .fill(Theme.gold.opacity(0.45))
                                    .frame(height: 1)
                                    .padding(.vertical, 2)
                            }

                            // MARK: Matches
                            SectionHeader(title: "Matches")

                            let accepted = currentChallenges
                                .filter { $0.isAccepted }
                                .sorted { ($0.scheduled_for ?? .distantFuture) < ($1.scheduled_for ?? .distantFuture) }
                            let received = currentChallenges
                                .filter { !$0.isAccepted && !$0.isScorePending && $0.to_user == auth.userId }
                            let sent = currentChallenges
                                .filter { !$0.isAccepted && !$0.isScorePending && $0.from_user == auth.userId }

                            if accepted.isEmpty && received.isEmpty && sent.isEmpty {
                                VStack(spacing: 10) {
                                    Image(systemName: "bolt.slash")
                                        .font(.system(size: 32))
                                        .foregroundStyle(Theme.sub.opacity(0.4))
                                    Text("No active matches")
                                        .font(.system(size: 14))
                                        .foregroundStyle(Theme.sub.opacity(0.6))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 32)
                            } else {
                                if !accepted.isEmpty {
                                    HomeChallengeSection(title: "Accepted")
                                    ForEach(accepted) { c in
                                        NavigationLink {
                                            ChallengeDetailView(
                                                challenge: c,
                                                opponentName: challengeOpponentName(for: c),
                                                isReceived: c.to_user == auth.userId,
                                                myUserId: auth.userId,
                                                auth: auth,
                                                onAccept: {},
                                                onDecline: {},
                                                onReported: { Task { await loadData() } }
                                            )
                                        } label: {
                                            HomeChallengeRow(
                                                challenge: c,
                                                opponentName: challengeOpponentName(for: c),
                                                isReceived: c.to_user == auth.userId
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }

                                if !received.isEmpty {
                                    HomeChallengeSection(title: "Received")
                                    ForEach(received) { c in
                                        NavigationLink {
                                            ChallengeDetailView(
                                                challenge: c,
                                                opponentName: challengeOpponentName(for: c),
                                                isReceived: true,
                                                myUserId: auth.userId,
                                                auth: auth,
                                                onAccept: { Task { await accept(c) } },
                                                onDecline: { Task { await decline(c) } },
                                                onReported: { Task { await loadData() } },
                                                onRespond: { respondTarget = c }
                                            )
                                        } label: {
                                            HomeChallengeRow(
                                                challenge: c,
                                                opponentName: challengeOpponentName(for: c),
                                                isReceived: true,
                                                onRespond: c.isPending ? { respondTarget = c } : nil
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }

                                if !sent.isEmpty {
                                    HomeChallengeSection(title: "Sent")
                                    ForEach(sent) { c in
                                        NavigationLink {
                                            ChallengeDetailView(
                                                challenge: c,
                                                opponentName: challengeOpponentName(for: c),
                                                isReceived: false,
                                                myUserId: auth.userId,
                                                auth: auth,
                                                onAccept: {},
                                                onDecline: {},
                                                onCancel: { Task { await cancel(c) } },
                                                onReported: { Task { await loadData() } },
                                                onAcceptCounter: c.isCounterOffered ? { Task { await acceptCounter(c) } } : nil
                                            )
                                        } label: {
                                            HomeChallengeRow(
                                                challenge: c,
                                                opponentName: challengeOpponentName(for: c),
                                                isReceived: false
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            Spacer(minLength: 24)
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 8)
                    }
                    .refreshable { await loadData() }
                } else {
                    VStack(spacing: 12) {
                        Text("Could not load profile")
                            .foregroundStyle(Theme.sub)
                        Button("Retry") { Task { await loadData() } }
                            .foregroundStyle(Theme.purple)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Theme.bg)
            .navigationTitle("Home")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: UUID.self) { playerId in
                PlayerProfileView(playerId: playerId, auth: auth)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if let uid = auth.userId {
                        NavigationLink(value: uid) {
                            AvatarView(url: profile?.avatar_url ?? (cachedAvatarUrl.isEmpty ? nil : cachedAvatarUrl), size: 30, name: profile?.display_name)
                                .overlay(Circle().stroke(Theme.purple.opacity(0.4), lineWidth: 1.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .task { await loadData() }
            .task {
                // Poll for new challenges/scores every 20 seconds while view is active
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(20))
                    guard !Task.isCancelled else { break }
                    await silentRefresh()
                }
            }
            .sheet(item: $respondTarget) { challenge in
                RespondToChallengeSheet(
                    challenge: challenge,
                    opponentName: challengeOpponentName(for: challenge),
                    myUserId: auth.userId ?? UUID()
                ) {
                    Task { await loadData() }
                }
            }
            .sheet(item: $openRespondTarget) { challenge in
                OpenChallengeRespondSheet(
                    challenge: challenge,
                    posterName: challengeProfiles[challenge.from_user] ?? "Player",
                    onAccept: { Task { await acceptOpen(challenge) } }
                )
            }
            .sheet(item: $confirmTarget) { c in
                ScoreConfirmationSheet(
                    challenge: c,
                    opponentName: challengeOpponentName(for: c),
                    myUserId: auth.userId,
                    matchRepo: matchRepo,
                    challengeRepo: challengeRepo
                ) {
                    Task { await loadData() }
                }
            }
        }
    }

    // MARK: - Action Required Section

    @ViewBuilder
    private var actionRequiredSection: some View {
        let totalCount = pendingReceived.count + scoreConfirmations.count + counterOffersToMe.count + scoreEntryNeeded.count
        VStack(alignment: .leading, spacing: 10) {
            actionRequiredHeader(count: totalCount)
            actionRequiredScoreEntry
            actionRequiredPending
            actionRequiredConfirmations
            actionRequiredCounters
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.purple.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.purple.opacity(0.25), lineWidth: 1.5)
        )
    }

    @ViewBuilder
    private func actionRequiredHeader(count: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(Theme.purple)
            Text("Action Required")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Theme.text)
            Spacer()
            Text("\(count)")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Theme.purple)
                .clipShape(Capsule())
        }
    }

    @ViewBuilder
    private var actionRequiredScoreEntry: some View {
        ForEach(scoreEntryNeeded) { c in
            NavigationLink {
                ChallengeDetailView(
                    challenge: c,
                    opponentName: challengeOpponentName(for: c),
                    isReceived: c.to_user == auth.userId,
                    myUserId: auth.userId,
                    auth: auth,
                    onAccept: {},
                    onDecline: {},
                    onReported: { Task { await loadData() } }
                )
            } label: {
                ActionRequiredRow(
                    icon: "pencil.line",
                    color: .orange,
                    title: "Time to enter your score!",
                    subtitle: "Match vs \(challengeOpponentName(for: c)) should be done.",
                    actionLabel: "Score"
                ) {}
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var actionRequiredPending: some View {
        ForEach(pendingReceived) { c in
            let name = challengeOpponentName(for: c)
            let sub = c.sport.capitalized + (c.matchFormatEnum.map { " · " + $0.shortName } ?? "")
            ActionRequiredRow(
                icon: "bolt.fill",
                color: Theme.purple,
                title: "\(name) challenged you",
                subtitle: sub,
                actionLabel: "Respond"
            ) {
                respondTarget = c
            }
        }
    }

    @ViewBuilder
    private var actionRequiredConfirmations: some View {
        ForEach(scoreConfirmations) { c in
            let name = challengeOpponentName(for: c)
            let sub = c.proposed_score.map { "Proposed: \($0)" } ?? "Score proposed"
            ActionRequiredRow(
                icon: "flag.checkered",
                color: Theme.gold,
                title: "Confirm score vs \(name)",
                subtitle: sub,
                actionLabel: "Review"
            ) {
                confirmTarget = c
            }
        }
    }

    @ViewBuilder
    private var actionRequiredCounters: some View {
        ForEach(counterOffersToMe) { c in
            let name = challengeOpponentName(for: c)
            let sub = c.counter_offer_date.map { formatted($0) } ?? (c.counter_offer_message ?? "Counter offer received")
            ActionRequiredRow(
                icon: "calendar.badge.clock",
                color: Theme.gold,
                title: "\(name) proposed a new time",
                subtitle: sub,
                actionLabel: "Respond"
            ) {
                respondTarget = c
            }
        }
    }

    // MARK: - Season Helpers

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

    // MARK: - Combined Season Card

    @ViewBuilder
    private func combinedSeasonCard(profile: Profile) -> some View {
        let tier = profile.tier ?? 0
        let tierColor = tierColorFor(tier)

        VStack(spacing: 12) {
            // Header: Season + Tier + City
            HStack(spacing: 0) {
                HomeInfoChip(
                    icon: "calendar.badge.clock",
                    text: "Season \(currentSeasonNumber) · \(daysUntilReset)d left",
                    color: Theme.purple
                )
                if tier > 0 {
                    HomeInfoChip(
                        icon: tierIconFor(tier),
                        text: "T\(tier) · \(tierNameFor(tier))",
                        color: tierColor
                    )
                }
                Spacer()
            }

            if let city = profile.city, !city.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "mappin.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.purple)
                    Text(city)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    if let pos = ladderPosition {
                        Text("·")
                            .foregroundStyle(Theme.sub.opacity(0.5))
                        Text("#\(pos) in \(tier > 0 ? "\(tierNameFor(tier)) " : "")Ladder")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.sub)
                    }
                    Spacer()
                }
            }

            Rectangle()
                .fill(Theme.gold.opacity(0.35))
                .frame(height: 1)

            // Season label
            Text("Season \(currentSeasonNumber) Ranked Record")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .textCase(.uppercase)
                .tracking(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Stats row
            HStack(spacing: 0) {
                HomeStatColumn(value: "\(wins)", label: "WINS")
                HomeGoldDivider()
                HomeStatColumn(value: "\(losses)", label: "LOSSES")
                HomeGoldDivider()
                HomeStatColumn(value: streakText, label: "STREAK")
                HomeGoldDivider()
                HomeStatColumn(value: ladderPosition.map { ordinal($0) } ?? "--", label: "RANK")
            }
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.35), lineWidth: 1)
        )
    }

    private func tierNameFor(_ tier: Int) -> String {
        switch tier {
        case 6: return "Legend"
        case 5: return "Champion"
        case 4: return "Elite"
        case 3: return "Competitor"
        case 2: return "Contender"
        default: return "Challenger"
        }
    }

    private func tierColorFor(_ tier: Int) -> Color {
        switch tier {
        case 6: return Color(red: 0.96, green: 0.77, blue: 0.19)
        case 5: return Color(red: 0.47, green: 0.24, blue: 0.80)
        case 4: return Color(red: 0.22, green: 0.56, blue: 0.95)
        case 3: return Color(red: 0.18, green: 0.72, blue: 0.56)
        case 2: return Color(red: 0.97, green: 0.55, blue: 0.20)
        default: return Color(red: 0.58, green: 0.58, blue: 0.62)
        }
    }

    private func tierIconFor(_ tier: Int) -> String {
        switch tier {
        case 6: return "crown.fill"
        case 5: return "star.fill"
        case 4: return "bolt.fill"
        case 3: return "flame.fill"
        case 2: return "arrow.up.circle.fill"
        default: return "circle.fill"
        }
    }

    // MARK: - Computed Properties

    /// Start of the current season (for filtering ranked stats)
    private var seasonStartDate: Date {
        let cal = Calendar.current
        let start = DateComponents(calendar: cal, year: 2026, month: 3, day: 1).date!
        let monthsElapsed = cal.dateComponents([.month], from: start, to: Date()).month ?? 0
        let currentSeason = monthsElapsed / 4
        return cal.date(byAdding: .month, value: currentSeason * 4, to: start)!
    }

    /// Only ranked matches played in the current season
    private var seasonRankedMatches: [Match] {
        matches.filter { match in
            let isRanked = match.is_ranked != false
            let inSeason = (match.played_at ?? match.created_at ?? .distantPast) >= seasonStartDate
            return isRanked && inSeason
        }
    }

    /// Recent completed ranked matches (for "Recent Results" section)
    private var recentRankedResults: [Match] {
        seasonRankedMatches
            .sorted { ($0.played_at ?? .distantPast) > ($1.played_at ?? .distantPast) }
            .prefix(5)
            .map { $0 }
    }

    private var wins: Int {
        guard let uid = auth.userId else { return 0 }
        return seasonRankedMatches.filter { $0.winner == uid }.count
    }

    private var losses: Int {
        guard let uid = auth.userId else { return 0 }
        return seasonRankedMatches.filter { $0.winner != uid }.count
    }

    private var streakText: String {
        guard let uid = auth.userId, !seasonRankedMatches.isEmpty else { return "--" }
        let sorted = seasonRankedMatches.sorted { ($0.played_at ?? .distantPast) > ($1.played_at ?? .distantPast) }
        guard let first = sorted.first else { return "--" }
        let isWin = first.winner == uid
        var count = 0
        for match in sorted {
            if (match.winner == uid) == isWin {
                count += 1
            } else {
                break
            }
        }
        return count > 0 ? "\(isWin ? "W" : "L")\(count)" : "--"
    }

    private func matchOpponentName(for match: Match) -> String {
        guard let uid = auth.userId else { return "Player" }
        let oppId = match.p1 == uid ? match.p2 : match.p1
        return matchOpponentNames[oppId] ?? challengeProfiles[oppId] ?? "Player"
    }

    private func challengeOpponentName(for challenge: Challenge) -> String {
        let opponentId: UUID
        if challenge.from_user == auth.userId {
            opponentId = challenge.to_user ?? challenge.from_user
        } else {
            opponentId = challenge.from_user
        }
        return challengeProfiles[opponentId] ?? "Player"
    }

    private func formatted(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: date)
    }

    private func ordinal(_ n: Int) -> String {
        let ones = n % 10; let tens = (n / 10) % 10
        let suffix: String
        if tens == 1 { suffix = "th" }
        else if ones == 1 { suffix = "st" }
        else if ones == 2 { suffix = "nd" }
        else if ones == 3 { suffix = "rd" }
        else { suffix = "th" }
        return "\(n)\(suffix)"
    }

    // MARK: - Challenge Actions

    private func accept(_ challenge: Challenge) async {
        do {
            try await challengeRepo.acceptChallenge(id: challenge.id)
            await loadData()
        } catch { loadError = error.localizedDescription }
    }

    private func decline(_ challenge: Challenge) async {
        do {
            try await challengeRepo.declineChallenge(id: challenge.id)
            await loadData()
        } catch { loadError = error.localizedDescription }
    }

    private func cancel(_ challenge: Challenge) async {
        do {
            try await challengeRepo.cancelChallenge(id: challenge.id)
            await loadData()
        } catch { loadError = error.localizedDescription }
    }

    private func acceptCounter(_ challenge: Challenge) async {
        guard let date = challenge.counter_offer_date else { return }
        do {
            try await challengeRepo.acceptCounterOffer(id: challenge.id, counterDate: date)
            await loadData()
        } catch { loadError = error.localizedDescription }
    }

    // MARK: - Data Loading

    private func acceptOpen(_ challenge: Challenge) async {
        guard let uid = auth.userId else { return }
        do {
            try await challengeRepo.acceptOpenChallenge(id: challenge.id, acceptingUser: uid)
            await loadData()
        } catch { loadError = error.localizedDescription }
    }

    /// Refresh data silently (no loading spinner) — used by the background poll.
    private func silentRefresh() async {
        let previousChallengeIds = Set(challenges.map { $0.id })
        let previousScorePendingIds = Set(challenges.filter { $0.isScorePending }.map { $0.id })
        await loadData(showSpinner: false)
        // Fire in-app notifications for genuinely new events
        guard let uid = auth.userId else { return }
        let newPending = challenges.filter { $0.isPending && $0.to_user == uid && !previousChallengeIds.contains($0.id) }
        for ch in newPending {
            let name = challengeProfiles[ch.from_user] ?? "Someone"
            notificationManager.notifyNewChallenge(from: name)
        }
        let newScorePending = challenges.filter { $0.isScorePending && $0.proposed_by != uid && !previousScorePendingIds.contains($0.id) }
        for ch in newScorePending {
            let name = challengeProfiles[ch.from_user == uid ? (ch.to_user ?? ch.from_user) : ch.from_user] ?? "Your opponent"
            notificationManager.notifyScoreToConfirm(from: name)
        }
    }

    private func loadData() async {
        await loadData(showSpinner: true)
    }

    private func loadData(showSpinner: Bool) async {
        if showSpinner { loading = true }
        guard let uid = auth.userId else { loading = false; return }
        do {
            async let profileTask   = profileRepo.fetchMyProfile(userId: uid)
            async let matchesTask   = matchRepo.fetchMyMatches(userId: uid)
            async let challengesTask = challengeRepo.fetchMyChallenges(userId: uid)
            async let openTask      = challengeRepo.fetchOpenChallenges()

            let p  = try await profileTask
            let m  = try await matchesTask
            let c  = try await challengesTask
            let oc = try await openTask

            let ranked = try await profileRepo.fetchRankedProfiles(sport: p?.sport)
            // Tier-specific rank — filter to same city AND same tier
            let myCity = p?.city ?? ""
            let myTier = p?.tier
            let tierRanked = ranked
                .filter {
                    ($0.city ?? "").lowercased() == myCity.lowercased() && !myCity.isEmpty
                    && (myTier == nil || $0.tier == myTier)
                }
                .sorted { $0.rating > $1.rating }
            let pos = tierRanked.firstIndex(where: { $0.id == uid }).map { $0 + 1 }

            // Load names for challenge opponents + open challenge posters
            let directIds = Set(c.compactMap { ch -> UUID? in
                ch.from_user == uid ? ch.to_user : ch.from_user
            })
            let openIds = Set(oc.map { $0.from_user })
            for id in directIds.union(openIds) where challengeProfiles[id] == nil {
                if let prof = try? await profileRepo.fetchMyProfile(userId: id) {
                    challengeProfiles[id] = prof.display_name
                }
            }

            // Load names for match opponents (for Recent Results)
            let matchOppIds = Set(m.map { $0.p1 == uid ? $0.p2 : $0.p1 })
            for id in matchOppIds where matchOpponentNames[id] == nil && challengeProfiles[id] == nil {
                if let prof = try? await profileRepo.fetchMyProfile(userId: id) {
                    matchOpponentNames[id] = prof.display_name
                }
            }

            profile = p
            if let url = p?.avatar_url { cachedAvatarUrl = url }
            matches = m
            challenges = c
            openChallenges = oc
            ladderPosition = pos
            loadError = nil
        } catch {
            loadError = error.localizedDescription
            print("HomeView load error: \(error)")
        }
        loading = false
    }
}

// MARK: - Action Required Row

private struct ActionRequiredRow: View {
    let icon: String
    let color: Color
    let title: String
    let subtitle: String
    let actionLabel: String
    let onAction: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(color)
                .frame(width: 32, height: 32)
                .background(color.opacity(0.12))
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
            }

            Spacer()

            Button(action: onAction) {
                Text(actionLabel)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(color)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(color.opacity(0.2), lineWidth: 1)
        )
    }
}

// MARK: - Home Match Result Row

private struct HomeMatchResultRow: View {
    let match: Match
    let myUserId: UUID?
    let opponentName: String

    private var isWin: Bool { match.winner == myUserId }

    private var rankChange: (before: Int, after: Int)? {
        guard let uid = myUserId else { return nil }
        if uid == match.p1, let before = match.p1_rank_before, let after = match.p1_rank_after {
            return (before, after)
        } else if uid == match.p2, let before = match.p2_rank_before, let after = match.p2_rank_after {
            return (before, after)
        }
        return nil
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(isWin ? "W" : "L")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(isWin ? .green : .red)
                .frame(width: 28, height: 28)
                .background((isWin ? Color.green : Color.red).opacity(0.12))
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text("vs \(opponentName)")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.text)

                HStack(spacing: 6) {
                    if let score = match.score, !score.isEmpty {
                        Text(score)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.sub)
                    }
                    if let date = match.played_at {
                        Text(date, format: .dateTime.month(.abbreviated).day())
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                    }
                }
            }

            Spacer()

            // Ladder position change
            if let rc = rankChange {
                let improved = rc.after < rc.before
                let changed = rc.after != rc.before
                HStack(spacing: 4) {
                    if changed {
                        Image(systemName: improved ? "arrow.up" : "arrow.down")
                            .font(.system(size: 10, weight: .bold))
                    }
                    Text(ordinal(rc.before) + " → " + ordinal(rc.after))
                        .font(.system(size: 11, weight: .semibold))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .foregroundStyle(improved ? .green : changed ? .red : Theme.sub)
                .background((improved ? Color.green : changed ? Color.red : Theme.sub).opacity(0.12))
                .clipShape(Capsule())
            }
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.35), lineWidth: 1)
        )
    }

    private func ordinal(_ n: Int) -> String {
        let ones = n % 10
        let tens = (n / 10) % 10
        let suffix: String
        if tens == 1 { suffix = "th" }
        else if ones == 1 { suffix = "st" }
        else if ones == 2 { suffix = "nd" }
        else if ones == 3 { suffix = "rd" }
        else { suffix = "th" }
        return "\(n)\(suffix)"
    }
}

// MARK: - Score Confirmation Sheet

struct ScoreConfirmationSheet: View {
    let challenge: Challenge
    let opponentName: String
    let myUserId: UUID?
    let matchRepo: MatchRepository
    let challengeRepo: ChallengeRepository
    var onDone: () -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var notificationManager: InAppNotificationManager

    @State private var isConfirming = false
    @State private var isDisputing = false
    @State private var error: String?

    private var proposerName: String { opponentName }
    private var proposedScore: String { challenge.proposed_score ?? "—" }
    private var proposedWinnerIsMe: Bool {
        guard let uid = myUserId, let winner = challenge.proposed_winner else { return false }
        return winner == uid
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                VStack(spacing: 24) {
                    VStack(spacing: 8) {
                        Image(systemName: "flag.checkered")
                            .font(.system(size: 40))
                            .foregroundStyle(Theme.gold)
                        Text("Confirm Score")
                            .font(.title2.bold())
                            .foregroundStyle(Theme.text)
                        Text("\(proposerName) proposed a score")
                            .font(.subheadline)
                            .foregroundStyle(Theme.sub)
                    }
                    .padding(.top, 16)

                    VStack(spacing: 12) {
                        // Score display
                        VStack(spacing: 6) {
                            Text("Proposed Score")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.sub)
                                .textCase(.uppercase)
                                .tracking(1)
                            Text(proposedScore)
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(Theme.text)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(16)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14)
                                .stroke(Theme.gold.opacity(0.35), lineWidth: 1)
                        )

                        // Winner display
                        HStack(spacing: 8) {
                            Image(systemName: proposedWinnerIsMe ? "trophy.fill" : "xmark.circle")
                                .foregroundStyle(proposedWinnerIsMe ? .yellow : .red)
                            Text(proposedWinnerIsMe ? "Proposed winner: You" : "Proposed winner: \(opponentName)")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.text)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(12)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .padding(.horizontal, 20)

                    if let err = error {
                        Text(err)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    }

                    VStack(spacing: 12) {
                        // Confirm button
                        Button(action: { Task { await confirm() } }) {
                            HStack {
                                if isConfirming {
                                    ProgressView().tint(.white)
                                } else {
                                    Image(systemName: "checkmark.circle.fill")
                                    Text("Confirm Score")
                                        .font(.headline)
                                }
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(isConfirming ? .green.opacity(0.6) : Color.green)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .disabled(isConfirming || isDisputing)

                        // Dispute button
                        Button(action: { Task { await dispute() } }) {
                            HStack {
                                if isDisputing {
                                    ProgressView().tint(Theme.text)
                                } else {
                                    Image(systemName: "exclamationmark.triangle")
                                    Text("Dispute Score")
                                        .font(.headline)
                                }
                            }
                            .foregroundStyle(isDisputing ? Theme.sub : Theme.text)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Theme.bg)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .stroke(Theme.sub.opacity(0.3), lineWidth: 1)
                            )
                        }
                        .disabled(isConfirming || isDisputing)

                        Text("Confirming updates both players' rankings. Disputing lets you re-enter the score.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 20)

                    Spacer()
                }
            }
            .navigationTitle("Score Review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func confirm() async {
        guard let winner = challenge.proposed_winner,
              let score = challenge.proposed_score else { return }
        isConfirming = true
        defer { isConfirming = false }
        do {
            let profileRepo = ProfileRepository()

            // Run the RPC to record the result and update ratings
            try await matchRepo.reportResult(
                challengeId: challenge.id,
                winner: winner,
                score: score
            )
            notificationManager.notifyScoreConfirmed(score: score)

            // After RPC completes, check if our rating/tier changed and notify
            if let uid = myUserId,
               let updatedProfile = try? await profileRepo.fetchMyProfile(userId: uid) {
                // Update tier based on new rating
                let computedTier = ProfileRepository.tierFromRating(updatedProfile.rating)
                if computedTier != (updatedProfile.tier ?? 1) {
                    try? await profileRepo.updateTier(userId: uid, tier: computedTier)
                    let tierName = ProfileRepository.tierName(for: computedTier)
                    if computedTier > (updatedProfile.tier ?? 1) {
                        notificationManager.notifyTierPromotion(newTierName: tierName)
                    }
                }
            }

            onDone()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func dispute() async {
        isDisputing = true
        defer { isDisputing = false }
        do {
            try await challengeRepo.disputeScore(challengeId: challenge.id)
            notificationManager.notifyScoreDisputed()
            onDone()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Tier Pill

private struct TierPill: View {
    let tier: Int

    private var tierName: String {
        switch tier {
        case 1: return "Challenger"
        case 2: return "Competitor"
        case 3: return "Advanced"
        case 4: return "Elite"
        case 5: return "Performance"
        case 6: return "National"
        default: return "Tier \(tier)"
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Text("T\(tier)")
                .font(.system(size: 10, weight: .bold))
            Text(tierName)
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.white.opacity(0.2))
        .clipShape(Capsule())
    }
}

// MARK: - V-Rating Pill

private struct VRatingPill: View {
    let rating: Int

    var body: some View {
        HStack(spacing: 3) {
            Text("V")
                .font(.system(size: 10, weight: .black))
            Text("\(rating)")
                .font(.system(size: 10, weight: .bold))
        }
        .foregroundStyle(Theme.headerBg)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Theme.gold)
        .clipShape(Capsule())
    }
}

// MARK: - Home Stat Column

private struct HomeStatColumn: View {
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Theme.text)
            Text(label)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .tracking(1.2)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct HomeGoldDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.gold.opacity(0.35))
            .frame(width: 1, height: 36)
    }
}

// MARK: - Home Challenge Section Header

private struct HomeChallengeSection: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Theme.sub)
            .textCase(.uppercase)
            .tracking(1)
            .padding(.top, 4)
    }
}

// MARK: - Home Challenge Row

private struct HomeChallengeRow: View {
    let challenge: Challenge
    let opponentName: String
    let isReceived: Bool
    var onRespond: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(opponentName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.text)

                    Text(challenge.sport.capitalized)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.sub)
                }

                Spacer()

                HomeStatusBadge(status: challenge.status)
            }

            if let message = challenge.message, !message.isEmpty {
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text.opacity(0.8))
                    .lineLimit(2)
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

            // Counter offer info
            if challenge.isCounterOffered, let counterDate = challenge.counter_offer_date {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.gold)
                    Text("Counter:")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.gold)
                    Text(counterDate, style: .date)
                    Text("at")
                    Text(counterDate, style: .time)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.sub)
                .padding(8)
                .background(Theme.gold.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            // Respond button for received pending challenges
            if isReceived && challenge.isPending, let onRespond {
                Button(action: onRespond) {
                    Text("Respond")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .foregroundStyle(.white)
                        .background(Theme.purple)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(challenge.isCounterOffered ? Theme.gold.opacity(0.06) : Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(challenge.isCounterOffered
                        ? Theme.gold.opacity(0.3) : Theme.gold.opacity(0.35), lineWidth: 1)
        )
    }
}

// MARK: - Home Status Badge

private struct HomeStatusBadge: View {
    let status: String

    var body: some View {
        Text(statusLabel)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(foregroundColor)
            .background(backgroundColor)
            .clipShape(Capsule())
    }

    private var statusLabel: String {
        switch status {
        case "counter_offered": return "Counter"
        case "score_pending":   return "Score Pending"
        default: return status.capitalized
        }
    }

    private var foregroundColor: Color {
        switch status {
        case "accepted":        return .green
        case "declined":        return .red
        case "completed":       return .blue
        case "counter_offered": return Theme.gold
        case "score_pending":   return Theme.gold
        default:                return Theme.gold
        }
    }

    private var backgroundColor: Color {
        switch status {
        case "accepted":        return .green.opacity(0.12)
        case "declined":        return .red.opacity(0.12)
        case "completed":       return .blue.opacity(0.12)
        case "counter_offered": return Theme.gold.opacity(0.35)
        case "score_pending":   return Theme.gold.opacity(0.18)
        default:                return Theme.gold.opacity(0.14)
        }
    }
}

// MARK: - Home Open Challenge Row

private struct HomeOpenChallengeRow: View {
    let challenge: Challenge
    let posterName: String
    let onAccept: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "megaphone.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.gold)
                    Text(posterName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                }

                HStack(spacing: 6) {
                    if let fmt = challenge.matchFormatEnum {
                        Text(fmt.shortName)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.sub)
                        Text("·")
                            .foregroundStyle(Theme.sub.opacity(0.5))
                        Text(fmt.estimatedTime)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                    }
                    if let loc = challenge.city, !loc.isEmpty {
                        Text("·")
                            .foregroundStyle(Theme.sub.opacity(0.5))
                        Image(systemName: "mappin.circle")
                            .font(.system(size: 11))
                        Text(loc)
                    }
                }
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)

                if let date = challenge.scheduled_for {
                    HStack(spacing: 4) {
                        Image(systemName: "calendar")
                            .font(.system(size: 11))
                        Text(date, style: .date)
                        Text("at")
                        Text(date, style: .time)
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.sub.opacity(0.8))
                }
            }

            Spacer()

            Button(action: onAccept) {
                Text("Accept")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Theme.gold)
                    .clipShape(Capsule())
            }
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.25), lineWidth: 1)
        )
    }
}

// MARK: - Shared Components

struct EmptyStateView: View {
    let icon: String
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 32))
                .foregroundStyle(Theme.sub)
            Text(message)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.sub)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }
}

struct HomeInfoChip: View {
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

struct SectionHeader: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.sub)
            .textCase(.uppercase)
            .tracking(1.2)
            .padding(.top, 6)
    }
}
