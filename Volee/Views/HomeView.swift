//
//  HomeView.swift
//  Volee
//
//  Created by John Dsouza on 2/25/26.
//

import SwiftUI

struct HomeView: View {
    @ObservedObject var auth: AuthViewModel

    @State private var profile: Profile?
    @State private var matches: [Match] = []
    @State private var ladderPosition: Int?
    @State private var challenges: [Challenge] = []
    @State private var challengeProfiles: [UUID: String] = [:]
    @State private var openChallenges: [Challenge] = []
    @State private var loading = true
    @State private var loadError: String?

    // Response sheet
    @State private var respondTarget: Challenge? = nil

    private let profileRepo = ProfileRepository()
    private let matchRepo = MatchRepository()
    private let challengeRepo = ChallengeRepository()

    private var currentChallenges: [Challenge] {
        challenges.filter { $0.isPending || $0.isAccepted || $0.isCounterOffered }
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

                            // MARK: Compact Profile Card
                            NavigationLink(value: profile.id) {
                                HStack(spacing: 14) {
                                    AvatarView(url: profile.avatar_url, size: 56, name: profile.display_name)
                                        .overlay(
                                            Circle()
                                                .stroke(.white.opacity(0.4), lineWidth: 2)
                                        )

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(profile.display_name)
                                            .font(.system(size: 20, weight: .bold, design: .serif))
                                            .foregroundStyle(.white)

                                        HStack(spacing: 8) {
                                            if let tier = profile.tier {
                                                TierPill(tier: tier)
                                            }
                                            VRatingPill(rating: profile.rating)
                                        }
                                    }

                                    Spacer()

                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.5))
                                }
                                .padding(14)
                                .background(Theme.headerBg)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            // MARK: Stats Row
                            HStack(spacing: 0) {
                                HomeStatColumn(value: "\(wins)", label: "WINS")
                                HomeGoldDivider()
                                HomeStatColumn(value: "\(losses)", label: "LOSSES")
                                HomeGoldDivider()
                                HomeStatColumn(value: streakText, label: "STREAK")
                                if let pos = ladderPosition {
                                    HomeGoldDivider()
                                    HomeStatColumn(value: ordinal(pos), label: "RANK")
                                }
                            }
                            .padding(.vertical, 14)
                            .background(Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Theme.gold.opacity(0.35), lineWidth: 1)
                            )

                            // MARK: Error
                            if let err = loadError {
                                Text(err)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.red)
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
                                }

                                ForEach(othersOpen.prefix(3)) { c in
                                    HomeOpenChallengeRow(
                                        challenge: c,
                                        posterName: challengeProfiles[c.from_user] ?? "Player"
                                    ) {
                                        Task { await acceptOpen(c) }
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
                                .filter { !$0.isAccepted && $0.to_user == auth.userId }
                            let sent = currentChallenges
                                .filter { !$0.isAccepted && $0.from_user == auth.userId }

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
            .task { await loadData() }
            .sheet(item: $respondTarget) { challenge in
                RespondToChallengeSheet(
                    challenge: challenge,
                    opponentName: challengeOpponentName(for: challenge)
                ) {
                    Task { await loadData() }
                }
            }
        }
    }

    // MARK: - Computed Properties

    private var wins: Int {
        guard let uid = auth.userId else { return 0 }
        return matches.filter { $0.winner == uid }.count
    }

    private var losses: Int {
        guard let uid = auth.userId else { return 0 }
        return matches.filter { $0.winner != uid }.count
    }

    private var streakText: String {
        guard let uid = auth.userId, !matches.isEmpty else { return "--" }
        let sorted = matches.sorted { ($0.played_at ?? .distantPast) > ($1.played_at ?? .distantPast) }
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

    private func challengeOpponentName(for challenge: Challenge) -> String {
        let opponentId: UUID
        if challenge.from_user == auth.userId {
            opponentId = challenge.to_user ?? challenge.from_user
        } else {
            opponentId = challenge.from_user
        }
        return challengeProfiles[opponentId] ?? "Player"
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

    private func loadData() async {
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
            let pos = ranked.firstIndex(where: { $0.id == uid }).map { $0 + 1 }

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

            profile = p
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
        default: return status.capitalized
        }
    }

    private var foregroundColor: Color {
        switch status {
        case "accepted":        return .green
        case "declined":        return .red
        case "completed":       return .blue
        case "counter_offered": return Theme.gold
        default:                return Theme.gold
        }
    }

    private var backgroundColor: Color {
        switch status {
        case "accepted":        return .green.opacity(0.12)
        case "declined":        return .red.opacity(0.12)
        case "completed":       return .blue.opacity(0.12)
        case "counter_offered": return Theme.gold.opacity(0.35)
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
