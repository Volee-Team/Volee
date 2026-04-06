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
    @State private var openChallenges: [OpenChallenge] = []
    @State private var matches: [UUID: Match] = [:]  // challenge_id → Match
    @State private var profiles: [UUID: String] = [:]
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var selectedTab = 0
    @State private var showPostOpenChallenge = false
    @State private var myDisplayName = ""

    // Response sheet
    @State private var respondTarget: Challenge? = nil

    private let repo = ChallengeRepository()
    private let openRepo = OpenChallengeRepository()
    private let profileRepo = ProfileRepository()
    private let matchRepo = MatchRepository()

    private var userId: UUID? { auth.userId }

    private var pendingChallenges: [Challenge] {
        challenges.filter { $0.isPending || $0.isCounterOffered }
    }

    private var acceptedChallenges: [Challenge] {
        challenges.filter { $0.isAccepted }
            .sorted { ($0.scheduled_for ?? .distantFuture) < ($1.scheduled_for ?? .distantFuture) }
    }

    private var pastChallenges: [Challenge] {
        challenges.filter { $0.isCompleted || $0.isDeclined }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Segmented picker
                Picker("", selection: $selectedTab) {
                    Text("Pending").tag(0)
                    Text("Accepted").tag(1)
                    Text("Past").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 4)

                ZStack {
                    Theme.bg.ignoresSafeArea()

                    if isLoading && challenges.isEmpty {
                        ProgressView("Loading challenges…")
                            .foregroundStyle(Theme.sub)
                    } else if selectedTab == 0 && pendingChallenges.isEmpty && loadError == nil {
                        emptyState(icon: "bolt.slash", message: "No pending challenges")
                    } else if selectedTab == 1 && acceptedChallenges.isEmpty && loadError == nil {
                        emptyState(icon: "checkmark.circle", message: "No accepted challenges")
                    } else if selectedTab == 2 && pastChallenges.isEmpty && loadError == nil {
                        emptyState(icon: "clock", message: "No past challenges yet")
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                if let err = loadError {
                                    Text(err)
                                        .font(.footnote)
                                        .foregroundStyle(.red)
                                        .padding(.horizontal)
                                }

                                switch selectedTab {
                                case 0: pendingTabContent
                                case 1: acceptedTabContent
                                case 2: pastTabContent
                                default: EmptyView()
                                }

                                Spacer(minLength: 24)
                            }
                            .padding(.horizontal, 18)
                            .padding(.top, 8)
                        }
                        .refreshable { await loadChallenges() }
                    }
                }
            }
            .background(Theme.bg)
            .navigationTitle("Challenges")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 4) {
                        Button(action: { showPostOpenChallenge = true }) {
                            Image(systemName: "megaphone.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.purple)
                                .frame(width: 44, height: 44)
                        }
                        Button(action: sendTestChallenge) {
                            Image(systemName: "hammer.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.purple)
                                .frame(width: 44, height: 44)
                        }
                    }
                }
            }
        }
        .task { await loadChallenges() }
        .sheet(item: $respondTarget) { challenge in
            RespondToChallengeSheet(
                challenge: challenge,
                opponentName: opponentName(for: challenge)
            ) {
                Task { await loadChallenges() }
            }
        }
        .sheet(isPresented: $showPostOpenChallenge) {
            PostOpenChallengeView(
                myUserId: userId ?? UUID(),
                myDisplayName: myDisplayName
            ) {
                Task { await loadOpenChallenges() }
            }
        }
    }

    // MARK: - Pending Tab

    @ViewBuilder
    private var pendingTabContent: some View {
        myOpenChallengesContent

        let received = pendingChallenges.filter { isReceivedChallenge($0) }
        let sent = pendingChallenges.filter { !isReceivedChallenge($0) }

        if !received.isEmpty {
            challengeSection("Received")
            ForEach(received) { c in
                NavigationLink {
                    ChallengeDetailView(
                        challenge: c,
                        opponentName: opponentName(for: c),
                        isReceived: true,
                        myUserId: userId,
                        auth: auth,
                        onAccept: { Task { await accept(c) } },
                        onDecline: { Task { await decline(c) } },
                        onReported: { Task { await loadChallenges() } },
                        onRespond: { respondTarget = c },
                        onDeclineCounter: { Task { await declineCounterAction(c) } }
                    )
                } label: {
                    ChallengeRow(
                        challenge: c,
                        opponentName: opponentName(for: c),
                        isReceived: true,
                        onRespond: { respondTarget = c }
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
                        myUserId: userId,
                        auth: auth,
                        onAccept: {},
                        onDecline: {},
                        onCancel: { Task { await cancel(c) } },
                        onReported: { Task { await loadChallenges() } },
                        onAcceptCounter: c.isCounterOffered ? { Task<Void, Never> { await acceptCounter(c) } } : nil,
                        onDeclineCounter: c.isCounterOffered ? { Task<Void, Never> { await declineCounterAction(c) } } : nil
                    )
                } label: {
                    let acceptCounterAction: (() -> Void)? = c.isCounterOffered
                        ? { Task<Void, Never> { await acceptCounter(c) } }
                        : nil
                    let declineCounterAction: (() -> Void)? = c.isCounterOffered
                        ? { Task<Void, Never> { await decline(c) } }
                        : nil
                    ChallengeRow(
                        challenge: c,
                        opponentName: opponentName(for: c),
                        isReceived: false,
                        onAcceptCounter: acceptCounterAction,
                        onDeclineCounter: declineCounterAction
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - My Open Challenges section (within pending tab)

    @ViewBuilder
    private var myOpenChallengesContent: some View {
        let mine = openChallenges.filter { $0.isOpen }
        if !mine.isEmpty {
            challengeSection("Open (Anyone Can Accept)")
            ForEach(mine) { oc in
                OpenChallengeRow(openChallenge: oc) {
                    Task {
                        try? await openRepo.cancelOpenChallenge(id: oc.id)
                        await loadOpenChallenges()
                    }
                }
            }
        }
    }

    // MARK: - Accepted Tab

    @ViewBuilder
    private var acceptedTabContent: some View {
        ForEach(acceptedChallenges) { c in
            NavigationLink {
                ChallengeDetailView(
                    challenge: c,
                    opponentName: opponentName(for: c),
                    isReceived: c.to_user == userId,
                    myUserId: userId,
                    auth: auth,
                    onAccept: {},
                    onDecline: {},
                    onReported: { Task { await loadChallenges() } }
                )
            } label: {
                ChallengeRow(
                    challenge: c,
                    opponentName: opponentName(for: c),
                    isReceived: c.to_user == userId
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Past Tab

    @ViewBuilder
    private var pastTabContent: some View {
        let completedList = pastChallenges.filter { $0.isCompleted }
        let declinedList = pastChallenges.filter { $0.isDeclined }

        if !completedList.isEmpty {
            challengeSection("Completed")
            ForEach(completedList) { c in
                NavigationLink {
                    ChallengeDetailView(
                        challenge: c,
                        opponentName: opponentName(for: c),
                        isReceived: c.to_user == userId,
                        myUserId: userId,
                        auth: auth,
                        onAccept: {},
                        onDecline: {}
                    )
                } label: {
                    CompletedChallengeRow(
                        challenge: c,
                        opponentName: opponentName(for: c),
                        match: matches[c.id],
                        myUserId: userId
                    )
                }
                .buttonStyle(.plain)
            }
        }

        if !declinedList.isEmpty {
            challengeSection("Declined")
            ForEach(declinedList) { c in
                ChallengeRow(
                    challenge: c,
                    opponentName: opponentName(for: c),
                    isReceived: c.to_user == userId
                )
            }
        }
    }

    // MARK: - Helpers

    /// A challenge is "received" if we are to_user, OR if we are from_user on a counter_offered challenge
    /// (the receiver sent a counter, so we now need to respond).
    private func isReceivedChallenge(_ c: Challenge) -> Bool {
        if c.to_user == userId { return true }
        return false
    }

    private func emptyState(icon: String, message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 32))
                .foregroundStyle(Theme.sub)
            Text(message)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.sub)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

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

    private func loadOpenChallenges() async {
        guard let uid = userId else { return }
        do {
            openChallenges = try await openRepo.fetchMyOpenChallenges(userId: uid)
        } catch {
            // non-critical, silent fail
        }
    }

    private func loadChallenges() async {
        guard let uid = userId else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            challenges = try await repo.fetchMyChallenges(userId: uid)

            // Also load my display name for open challenge posting
            if myDisplayName.isEmpty, let profile = try? await profileRepo.fetchMyProfile(userId: uid) {
                myDisplayName = profile.display_name
            }

            await loadOpenChallenges()

            let opponentIds = Set(challenges.map { $0.from_user == uid ? $0.to_user : $0.from_user })
            for id in opponentIds where profiles[id] == nil {
                if let profile = try? await profileRepo.fetchMyProfile(userId: id) {
                    profiles[id] = profile.display_name
                }
            }

            let completedChallenges = challenges.filter { $0.isCompleted }
            for c in completedChallenges where matches[c.id] == nil {
                if let match = try? await matchRepo.fetchMatchByChallengeId(c.id) {
                    matches[c.id] = match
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

    private func acceptCounter(_ challenge: Challenge) async {
        guard let date = challenge.counter_offer_date else { return }
        do {
            try await repo.acceptCounterOffer(id: challenge.id, counterDate: date)
            await loadChallenges()
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func declineCounterAction(_ challenge: Challenge) async {
        do {
            try await repo.declineChallenge(id: challenge.id)
            await loadChallenges()
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func sendTestChallenge() {
        guard let uid = userId else { return }
        Task {
            do {
                try await repo.sendChallenge(
                    fromUser: uid,
                    toUser: uid,
                    sport: "Tennis",
                    message: "Test challenge 🧪",
                    scheduledFor: Date().addingTimeInterval(86400),
                    locationName: nil,
                    locationLat: nil,
                    locationLng: nil
                )
                await loadChallenges()
            } catch {
                loadError = error.localizedDescription
            }
        }
    }
}

// MARK: - Completed Challenge Row (with ranking changes)

private struct CompletedChallengeRow: View {
    let challenge: Challenge
    let opponentName: String
    let match: Match?
    let myUserId: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(opponentName)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.text)

                    if let match, let score = match.score {
                        HStack(spacing: 6) {
                            if match.winner == myUserId {
                                Text("Won")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(.green)
                            } else {
                                Text("Lost")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(.red)
                            }
                            Text(score)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.sub)
                        }
                    } else {
                        Text(challenge.sport.capitalized)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.sub)
                    }
                }

                Spacer()

                if let rankChange = myRankChange {
                    RankChangeBadge(before: rankChange.before, after: rankChange.after)
                } else {
                    StatusBadge(status: challenge.status)
                }
            }

            if let date = match?.played_at ?? challenge.scheduled_for {
                HStack(spacing: 4) {
                    Image(systemName: "calendar")
                        .font(.system(size: 11))
                    Text(date, style: .date)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.sub)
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

    private var myRankChange: (before: Int, after: Int)? {
        guard let match, let uid = myUserId else { return nil }
        if uid == match.p1, let before = match.p1_rank_before, let after = match.p1_rank_after {
            return (before, after)
        } else if uid == match.p2, let before = match.p2_rank_before, let after = match.p2_rank_after {
            return (before, after)
        }
        return nil
    }
}

// MARK: - Rank Change Badge

private struct RankChangeBadge: View {
    let before: Int
    let after: Int

    private var improved: Bool { after < before }
    private var changed: Bool  { after != before }

    var body: some View {
        HStack(spacing: 4) {
            if changed {
                Image(systemName: improved ? "arrow.up" : "arrow.down")
                    .font(.system(size: 10, weight: .bold))
            }
            Text(ordinal(before) + " → " + ordinal(after))
                .font(.system(size: 11, weight: .semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(improved ? .green : changed ? .red : Theme.sub)
        .background((improved ? Color.green : changed ? Color.red : Theme.sub).opacity(0.12))
        .clipShape(Capsule())
    }

    private func ordinal(_ n: Int) -> String {
        let ones = n % 10
        let tens = (n / 10) % 10
        let suffix: String
        if tens == 1        { suffix = "th" }
        else if ones == 1   { suffix = "st" }
        else if ones == 2   { suffix = "nd" }
        else if ones == 3   { suffix = "rd" }
        else                { suffix = "th" }
        return "\(n)\(suffix)"
    }
}

// MARK: - Challenge Row

private struct ChallengeRow: View {
    let challenge: Challenge
    let opponentName: String
    let isReceived: Bool
    var onRespond: (() -> Void)? = nil
    var onAcceptCounter: (() -> Void)? = nil
    var onDeclineCounter: (() -> Void)? = nil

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

            // Counter offer details
            if challenge.isCounterOffered, let counterDate = challenge.counter_offer_date {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.gold)
                        Text("Counter offer proposed")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.gold)
                    }
                    HStack(spacing: 4) {
                        Image(systemName: "calendar")
                            .font(.system(size: 11))
                        Text(counterDate, style: .date)
                        Text("at")
                        Text(counterDate, style: .time)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.sub)

                    if let msg = challenge.counter_offer_message, !msg.isEmpty {
                        Text(msg)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.text.opacity(0.75))
                    }
                }
                .padding(10)
                .background(Theme.gold.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            // Action buttons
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

            // Counter offer accept/decline for the original challenger
            if !isReceived && challenge.isCounterOffered {
                HStack(spacing: 10) {
                    if let onAcceptCounter {
                        Button(action: onAcceptCounter) {
                            Text("Accept new time")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .foregroundStyle(.white)
                                .background(Theme.purple)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                    if let onDeclineCounter {
                        Button(action: onDeclineCounter) {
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
                        .buttonStyle(.plain)
                    }
                }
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
                        ? Theme.gold.opacity(0.3) : Theme.gold.opacity(0.12), lineWidth: 1)
        )
    }
}

// MARK: - Status Badge

private struct StatusBadge: View {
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
        case "counter_offered": return Theme.gold.opacity(0.18)
        default:                return Theme.gold.opacity(0.14)
        }
    }
}


// MARK: - Open Challenge Row

private struct OpenChallengeRow: View {
    let openChallenge: OpenChallenge
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "megaphone.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.purple)
                    Text("Open Challenge")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.purple)
                        .textCase(.uppercase)
                        .tracking(0.8)
                }

                Text(openChallenge.matchFormatDisplay)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)

                HStack(spacing: 4) {
                    Image(systemName: "location.circle")
                        .font(.system(size: 11))
                    Text("Within \(Int(openChallenge.radius_miles)) miles")
                        .font(.system(size: 12))
                }
                .foregroundStyle(Theme.sub)

                if let scheduled = openChallenge.scheduled_for {
                    HStack(spacing: 4) {
                        Image(systemName: "calendar")
                            .font(.system(size: 11))
                        Text(scheduled.formatted(date: .abbreviated, time: .shortened))
                            .font(.system(size: 12))
                    }
                    .foregroundStyle(Theme.sub)
                }
            }

            Spacer()

            Button(action: onCancel) {
                Text("Cancel")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.red.opacity(0.1))
                    .clipShape(Capsule())
            }
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.purple.opacity(0.2), lineWidth: 1)
        )
    }
}
