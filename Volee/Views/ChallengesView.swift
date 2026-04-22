//
//  ChallengesView.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI
import MapKit
import UserNotifications

// MARK: - Balls Helper

private func formatBalls(_ raw: String, challengerName: String) -> String {
    switch raw {
    case "I'll bring": return "\(challengerName) will bring balls"
    case "Bring own":  return "Bring your own balls"
    case "At court":   return "Balls provided at court"
    default:           return raw
    }
}

struct ChallengesView: View {
    @ObservedObject var auth: AuthViewModel
    @EnvironmentObject private var notificationManager: InAppNotificationManager

    @State private var challenges: [Challenge] = []
    @State private var openChallenges: [Challenge] = []
    @State private var matches: [UUID: Match] = [:]  // challenge_id → Match
    @State private var profiles: [UUID: String] = [:]
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var selectedTab = 0  // 0=Upcoming, 1=Open, 2=Past

    // My profile (for avatar in toolbar)
    @State private var myProfile: Profile?

    // Response sheet
    @State private var respondTarget: Challenge? = nil
    // Open challenge respond sheet
    @State private var openRespondTarget: Challenge? = nil
    // Post open challenge
    @State private var showPostOpenChallenge = false
    // My profile sheet
    @State private var showMyProfile = false
    // Toast
    @State private var toast: ToastData? = nil

    // Open challenges sort/filter
    @State private var openSortOption: OpenSortOption = .soonest
    @State private var showOpenFilter = false
    @State private var showAlertConfig = false
    @State private var openRatingWindow: Int? = nil // nil = any, 50/100/200

    // Full profile cache for open challenge posters
    @State private var posterProfiles: [UUID: Profile] = [:]

    @AppStorage("myAvatarUrl") private var cachedAvatarUrl: String = ""
    @AppStorage("challengeAlertsEnabled") private var alertsEnabled = false
    @AppStorage("challengeAlertMiles") private var alertMiles: Double = 10
    @AppStorage("challengeAlertRatingWindow") private var alertRatingWindow: Int = 50
    @State private var knownOpenIds: Set<UUID> = []
    @State private var postChallengeCity: String = ""

    enum OpenSortOption: String, CaseIterable {
        case soonest = "Soonest"
        case newest = "Newest"
        case bestMatch = "Best Match"
    }

    private let repo = ChallengeRepository()
    private let profileRepo = ProfileRepository()
    private let matchRepo = MatchRepository()

    private var userId: UUID? { auth.userId }

    private var pendingChallenges: [Challenge] {
        challenges.filter { ($0.isPending || $0.isCounterOffered) && !$0.isOpenChallenge }
    }

    private var acceptedChallenges: [Challenge] {
        challenges.filter { c in
            guard c.isAccepted else { return false }
            // Move to past tab 5 minutes after scheduled time
            if let scheduledFor = c.scheduled_for {
                return scheduledFor.addingTimeInterval(5 * 60) > Date()
            }
            return true
        }
        .sorted { ($0.scheduled_for ?? .distantFuture) < ($1.scheduled_for ?? .distantFuture) }
    }

    private var pastChallenges: [Challenge] {
        let overdue = challenges.filter { c in
            guard c.isAccepted, let scheduledFor = c.scheduled_for else { return false }
            return scheduledFor.addingTimeInterval(5 * 60) <= Date()
        }
        let completed = challenges.filter { $0.isCompleted || $0.isDeclined || $0.isScorePending }
        return (overdue + completed).sorted { ($0.scheduled_for ?? $0.created_at ?? .distantPast) > ($1.scheduled_for ?? $1.created_at ?? .distantPast) }
    }

    private var openBadgeCount: Int {
        openChallenges.filter { $0.from_user != userId }.count
    }

    private var scorePendingBadgeCount: Int {
        pastChallenges.filter { $0.isScorePending && $0.proposed_by != userId }.count
    }

    private func sortedFilteredOpen(_ list: [Challenge]) -> [Challenge] {
        var result = list
        // Filter by rating window
        if let window = openRatingWindow, let myRating = myProfile?.rating {
            result = result.filter {
                let posterRating = posterProfiles[$0.from_user]?.rating ?? myRating
                return abs(posterRating - myRating) <= window
            }
        }
        // Sort
        switch openSortOption {
        case .soonest:
            result.sort { ($0.scheduled_for ?? .distantFuture) < ($1.scheduled_for ?? .distantFuture) }
        case .newest:
            result.sort { ($0.created_at ?? .distantPast) > ($1.created_at ?? .distantPast) }
        case .bestMatch:
            let myRating = myProfile?.rating ?? 300
            result.sort { abs((posterProfiles[$0.from_user]?.rating ?? myRating) - myRating) < abs((posterProfiles[$1.from_user]?.rating ?? myRating) - myRating) }
        }
        return result
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Tab bar with badge counts.
                // Upcoming is the combined Pending+Accepted tab — pendingChallenges
                // drive the red badge because they're the ones that need action.
                HStack(spacing: 8) {
                    let totalPendingCount = pendingChallenges.count
                    ForEach(Array([
                        ("Upcoming", totalPendingCount),
                        ("Open",     openBadgeCount),
                        ("Past",     scorePendingBadgeCount)
                    ].enumerated()), id: \.offset) { index, item in
                        let (label, count) = item
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) { selectedTab = index }
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                Text(label)
                                    .font(.system(size: 13, weight: selectedTab == index ? .semibold : .regular))
                                    .foregroundStyle(selectedTab == index ? Theme.purple : Theme.sub)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(
                                        selectedTab == index
                                            ? Theme.purple.opacity(0.10)
                                            : Theme.card
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                if count > 0 {
                                    Text("\(min(count, 99))")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 2)
                                        .background(Color.red)
                                        .clipShape(Capsule())
                                        .offset(x: 4, y: -4)
                                }
                            }
                        }
                        .buttonStyle(.haptic)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 4)

                ZStack {
                    Theme.bg.ignoresSafeArea()

                    if isLoading && challenges.isEmpty {
                        ProgressView("Loading challenges…")
                            .foregroundStyle(Theme.sub)
                    } else if selectedTab == 1 {
                        // Open tab — pinned "Post Open Challenge" button at top
                        VStack(spacing: 0) {
                            Button {
                                postChallengeCity = myProfile?.city ?? ""
                                showPostOpenChallenge = true
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "megaphone.fill")
                                        .font(.system(size: 16))
                                    Text("Post Open Challenge")
                                        .font(.system(size: 16, weight: .semibold))
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Theme.gold)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                            }
                            .buttonStyle(.haptic(.medium))
                            .padding(.horizontal, 18)
                            .padding(.top, 8)
                            .padding(.bottom, 4)

                            openTabContent
                        }
                    } else if selectedTab == 0 && pendingChallenges.isEmpty && acceptedChallenges.isEmpty && loadError == nil {
                        emptyState(icon: "calendar", message: "No upcoming matches")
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
                                case 0:
                                    // Combined: pending (needs response) above accepted (locked in)
                                    if !pendingChallenges.isEmpty {
                                        pendingTabContent
                                    }
                                    if !acceptedChallenges.isEmpty {
                                        acceptedTabContent
                                    }
                                case 2: pastTabContent
                                default: EmptyView()
                                }

                                Spacer(minLength: 24)
                            }
                            .padding(.horizontal, 18)
                            .padding(.top, 8)
                        }
                        .refreshableNonCancelling { await loadChallenges() }
                    }
                }
            }
            .background(Theme.bg)
            .navigationTitle("Challenges")
            .navigationBarTitleDisplayMode(.inline)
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
        .task { await loadChallenges() }
        .task {
            // Background poll — picks up new incoming challenges every 20s
            // Pauses while PostOpenChallengeView is open to prevent form resets.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled else { break }
                guard !showPostOpenChallenge else { continue }
                await loadChallenges()
            }
        }
        .sheet(isPresented: $showPostOpenChallenge) {
            if let uid = userId {
                PostOpenChallengeView(myUserId: uid, myCity: postChallengeCity) {
                    Task { await loadChallenges() }
                    withAnimation {
                        toast = ToastData(icon: "megaphone.fill", message: "Open challenge posted!", color: Theme.gold)
                    }
                }
            }
        }
        .sheet(isPresented: $showOpenFilter) {
            OpenFilterSheet(ratingWindow: $openRatingWindow)
        }
        .sheet(isPresented: $showAlertConfig) {
            MatchAlertConfigSheet(
                alertsEnabled: $alertsEnabled,
                alertMiles: $alertMiles,
                alertRatingWindow: $alertRatingWindow
            )
        }
        .sheet(item: $respondTarget) { challenge in
            RespondToChallengeSheet(
                challenge: challenge,
                opponentName: opponentName(for: challenge),
                myUserId: userId ?? UUID()
            ) {
                Task { await loadChallenges() }
            }
        }
        .sheet(item: $openRespondTarget) { challenge in
            OpenChallengeRespondSheet(
                challenge: challenge,
                posterName: profiles[challenge.from_user] ?? "Player",
                posterProfile: posterProfiles[challenge.from_user],
                auth: auth,
                onAccept: { await acceptOpen(challenge) }
            )
        }
        .toast($toast)
    }

    // MARK: - Pending Tab

    @ViewBuilder
    private var pendingTabContent: some View {
        let received = pendingChallenges.filter { isReceivedChallenge($0) }
        let sent = pendingChallenges.filter { !isReceivedChallenge($0) }

        if !received.isEmpty {
            challengeSection("Received")
            ForEach(received) { c in
                let acceptCB: (() -> Void)? = c.isCounterOffered ? { Task { await acceptCounter(c) } } : nil
                let declineCB: (() -> Void)? = c.isCounterOffered ? { Task { await declineCounter(c) } } : nil
                NavigationLink {
                    ChallengeDetailView(
                        challenge: c,
                        opponentName: opponentName(for: c),
                        isReceived: true,
                        myUserId: userId,
                        auth: auth,
                        onAccept: { Task { await accept(c) } },
                        onDecline: { Task { await decline(c) } },
                        onCancel: { Task { await cancel(c) } },
                        onReported: { Task { await loadChallenges() } },
                        onRespond: { respondTarget = c },
                        onAcceptCounter: acceptCB,
                        onDeclineCounter: declineCB
                    )
                } label: {
                    ChallengeRow(
                        challenge: c,
                        opponentName: opponentName(for: c),
                        isReceived: true,
                        onRespond: { respondTarget = c },
                        onAcceptCounter: acceptCB,
                        onDeclineCounter: declineCB
                    )
                }
                .buttonStyle(.haptic)
            }
        }

        if !sent.isEmpty {
            challengeSection("Sent")
            ForEach(sent) { c in
                if c.isCounterOffered {
                    // You sent this counter offer — show the challenge info with a
                    // "Waiting for response" label. No respond button since it's your counter.
                    VStack(spacing: 0) {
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
                                onReported: { Task { await loadChallenges() } }
                            )
                        } label: {
                            ChallengeRow(
                                challenge: c,
                                opponentName: opponentName(for: c),
                                isReceived: false
                            )
                        }
                        .buttonStyle(.haptic)

                        // Waiting label — not a button; opponent needs to respond
                        HStack(spacing: 6) {
                            Image(systemName: "clock")
                                .font(.system(size: 12))
                            Text("Waiting for \(opponentName(for: c)) to respond to your counter")
                                .font(.system(size: 13, weight: .medium))
                        }
                        .foregroundStyle(Theme.gold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 14)
                        .padding(.top, -4)
                        .background(
                            UnevenRoundedRectangle(bottomLeadingRadius: 16, bottomTrailingRadius: 16)
                                .fill(Theme.gold.opacity(0.06))
                        )
                        .overlay(
                            UnevenRoundedRectangle(bottomLeadingRadius: 16, bottomTrailingRadius: 16)
                                .stroke(Theme.gold.opacity(0.3), lineWidth: 1)
                        )
                    }
                } else {
                    VStack(spacing: 0) {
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
                                onReported: { Task { await loadChallenges() } }
                            )
                        } label: {
                            ChallengeRow(
                                challenge: c,
                                opponentName: opponentName(for: c),
                                isReceived: false,
                                hasFooter: true
                            )
                        }
                        .buttonStyle(.haptic)

                        // Hint button — brings sender into the detail view to edit/cancel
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
                                onReported: { Task { await loadChallenges() } }
                            )
                        } label: {
                            Text("View / Edit Details →")
                                .font(.system(size: 13, weight: .semibold))
                                .frame(maxWidth: .infinity, alignment: .center)
                                .multilineTextAlignment(.center)
                                .padding(.vertical, 9)
                                .foregroundStyle(Theme.purple)
                        }
                        .buttonStyle(.haptic)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                        .padding(.top, 4)
                        .background(
                            UnevenRoundedRectangle(bottomLeadingRadius: 16, bottomTrailingRadius: 16)
                                .fill(Theme.purple.opacity(0.06))
                        )
                        .overlay(
                            UnevenRoundedRectangle(bottomLeadingRadius: 16, bottomTrailingRadius: 16)
                                .stroke(Theme.purple.opacity(0.25), lineWidth: 1)
                        )
                    }
                }
            }
        }
    }

    // MARK: - Accepted Tab

    @ViewBuilder
    private var acceptedTabContent: some View {
        // Header only shown when pending exists too — keeps the single-bucket
        // case clean (no redundant "Confirmed" label sitting alone at top).
        if !pendingChallenges.isEmpty {
            challengeSection("Confirmed")
        }
        ForEach(acceptedChallenges) { c in
            let iReceived = c.to_user == userId
            NavigationLink {
                ChallengeDetailView(
                    challenge: c,
                    opponentName: opponentName(for: c),
                    isReceived: iReceived,
                    myUserId: userId,
                    auth: auth,
                    onAccept: {},
                    onDecline: {},
                    onCancel: { Task { await cancel(c) } },
                    onReported: { Task { await loadChallenges() } }
                )
            } label: {
                ChallengeRow(
                    challenge: c,
                    opponentName: opponentName(for: c),
                    isReceived: iReceived
                )
            }
            .buttonStyle(.haptic)
        }
    }

    // MARK: - Past Tab

    @ViewBuilder
    private var pastTabContent: some View {
        let overdueAccepted = pastChallenges.filter { $0.isAccepted }
        let scorePendingList = pastChallenges.filter { $0.isScorePending }
        let completedList = pastChallenges.filter { $0.isCompleted }
        let declinedList = pastChallenges.filter { $0.isDeclined }

        if !overdueAccepted.isEmpty {
            challengeSection("Enter Score")
            ForEach(overdueAccepted) { c in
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
                .buttonStyle(.haptic)
            }
        }

        if !scorePendingList.isEmpty {
            challengeSection("Awaiting Confirmation")
            ForEach(scorePendingList) { c in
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
                .buttonStyle(.haptic)
            }
        }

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
                .buttonStyle(.haptic)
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

    private func shouldAlert(for challenge: Challenge) -> Bool {
        guard alertsEnabled else { return false }
        if alertRatingWindow > 0, let myRating = myProfile?.rating {
            let posterRating = posterProfiles[challenge.from_user]?.rating ?? myRating
            if abs(posterRating - myRating) > alertRatingWindow { return false }
        }
        // Distance filtering would require location access; skipped for now
        return true
    }

    // MARK: - Open Tab

    @ViewBuilder
    private var openTabContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // My open challenges
                let myOpen = openChallenges.filter { $0.from_user == userId }
                let othersOpen = sortedFilteredOpen(openChallenges.filter { $0.from_user != userId })

                if !myOpen.isEmpty {
                    Text("Your Posts")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                        .textCase(.uppercase)
                        .tracking(1.2)
                        .padding(.top, 6)
                    ForEach(myOpen) { c in
                        OpenChallengeCard(
                            challenge: c,
                            posterName: "You",
                            posterProfile: nil,
                            isOwn: true,
                            onCancel: { Task { await cancel(c) } }
                        )
                    }
                }

                if openChallenges.filter({ $0.from_user != userId }).isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "megaphone")
                            .font(.system(size: 32))
                            .foregroundStyle(Theme.sub.opacity(0.4))
                        Text("No open challenges nearby")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.sub)
                        Text("Be the first to post one!")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sub.opacity(0.6))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                } else {
                    // Sort + filter bar
                    HStack(spacing: 8) {
                        // Sort picker
                        Menu {
                            ForEach(OpenSortOption.allCases, id: \.self) { opt in
                                Button {
                                    openSortOption = opt
                                } label: {
                                    HStack {
                                        Text(opt.rawValue)
                                        if openSortOption == opt {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up.arrow.down")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(openSortOption.rawValue)
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(Theme.purple)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Theme.purple.opacity(0.10))
                            .clipShape(Capsule())
                        }

                        // Filter button
                        Button {
                            showOpenFilter = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(openRatingWindow.map { "±\($0) V" } ?? "Filter")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(openRatingWindow != nil ? .white : Theme.purple)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(openRatingWindow != nil ? Theme.purple : Theme.purple.opacity(0.10))
                            .clipShape(Capsule())
                        }

                        Spacer()

                        Text("\(othersOpen.count) available")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                    }

                    HStack {
                        Text("Available Nearby")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .textCase(.uppercase)
                            .tracking(1.2)
                        Spacer()
                        // Tiny alert bell
                        Button { showAlertConfig = true } label: {
                            Image(systemName: alertsEnabled ? "bell.fill" : "bell")
                                .font(.system(size: 15))
                                .foregroundStyle(alertsEnabled ? Theme.purple : Theme.sub)
                        }
                    }
                    .padding(.top, 6)

                    if othersOpen.isEmpty {
                        Text("No challenges match your filters")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sub)
                            .padding(.vertical, 12)
                    } else {
                        ForEach(othersOpen) { c in
                            OpenChallengeCard(
                                challenge: c,
                                posterName: profiles[c.from_user] ?? "Player",
                                posterProfile: posterProfiles[c.from_user],
                                isOwn: false,
                                myRating: myProfile?.rating,
                                onRespond: { openRespondTarget = c }
                            )
                        }
                    }
                }

                Spacer(minLength: 24)
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
        }
        .refreshableNonCancelling { await loadChallenges() }
    }

    // MARK: - Helpers

    /// A challenge is "received" if we are to_user.
    /// For counter offers, the "receiver" is whoever did NOT send the counter.
    private func isReceivedChallenge(_ c: Challenge) -> Bool {
        if c.isCounterOffered {
            if let by = c.counter_offer_by { return by != userId }
            // Legacy fallback: assume to_user sent the counter, so from_user received it.
            return c.from_user == userId
        }
        return c.to_user == userId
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
        let opponentId: UUID
        if challenge.from_user == userId {
            opponentId = challenge.to_user ?? challenge.from_user
        } else {
            opponentId = challenge.from_user
        }
        return profiles[opponentId] ?? "Player"
    }

    // MARK: - Data

    private func loadChallenges() async {
        guard let uid = userId else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            if myProfile == nil {
                myProfile = try? await profileRepo.fetchMyProfile(userId: uid)
            }
            if let url = myProfile?.avatar_url { cachedAvatarUrl = url }
            challenges = try await repo.fetchMyChallenges(userId: uid)

            // Also load open challenges
            openChallenges = try await repo.fetchOpenChallenges()

            // Gather all profile IDs we need
            let directOpponentIds = Set(challenges.compactMap { c -> UUID? in
                guard let toUser = c.to_user else { return nil }
                return c.from_user == uid ? toUser : c.from_user
            })
            let openPosterIds = Set(openChallenges.map { $0.from_user })
            let allIds = directOpponentIds.union(openPosterIds)

            for id in allIds where profiles[id] == nil {
                if let profile = try? await profileRepo.fetchMyProfile(userId: id) {
                    profiles[id] = profile.display_name
                }
            }

            // Also cache full profiles for open challenge posters
            for id in openPosterIds where posterProfiles[id] == nil {
                if let profile = try? await profileRepo.fetchMyProfile(userId: id) {
                    posterProfiles[id] = profile
                }
            }

            let challengesNeedingMatch = challenges.filter { $0.isCompleted || $0.isScorePending }
            for c in challengesNeedingMatch where matches[c.id] == nil {
                if let match = try? await matchRepo.fetchMatchByChallengeId(c.id) {
                    matches[c.id] = match
                }
            }

            // Fire match alerts for newly appearing open challenges
            if alertsEnabled {
                let newOthers = openChallenges.filter { $0.from_user != uid && !knownOpenIds.contains($0.id) }
                for c in newOthers where shouldAlert(for: c) {
                    let name = profiles[c.from_user] ?? "Someone"
                    let format = c.matchFormatEnum?.shortName ?? "tennis"
                    let loc = c.city ?? c.location_name ?? "nearby"
                    notificationManager.show(
                        icon: "bell.fill",
                        title: "New Match Available",
                        message: "\(name) posted a \(format) match in \(loc)",
                        color: Theme.purple
                    )
                    break // alert once per refresh cycle
                }
            }
            knownOpenIds = Set(openChallenges.map { $0.id })

            loadError = nil
        } catch {
            // Swallow task cancellation (happens during pull-to-refresh, view churn,
            // background polling overlap) — otherwise the UI shows a bogus "cancelled"
            // banner and the refresh spinner appears to fail.
            if !isCancellationError(error) {
                loadError = error.localizedDescription
            }
        }
    }

    /// Returns true if `error` represents an in-flight task cancellation rather than
    /// a real failure. URLSession surfaces these as `URLError.cancelled`, Swift's
    /// structured concurrency uses `CancellationError`, and Supabase wraps both.
    private func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return true }
        let msg = error.localizedDescription.lowercased()
        return msg == "cancelled" || msg == "canceled" || msg.contains("was cancelled")
    }

    private func accept(_ challenge: Challenge) async {
        do {
            try await repo.acceptChallenge(id: challenge.id)
            await loadChallenges()
        } catch {
            if !isCancellationError(error) { loadError = error.localizedDescription }
        }
    }

    private func decline(_ challenge: Challenge) async {
        do {
            try await repo.declineChallenge(id: challenge.id)
            await loadChallenges()
        } catch {
            if !isCancellationError(error) { loadError = error.localizedDescription }
        }
    }

    private func cancel(_ challenge: Challenge) async {
        guard let uid = userId else { return }
        do {
            try await repo.cancelChallenge(id: challenge.id, cancelledBy: uid)
            // Remove all scheduled notifications for this challenge
            let ids = [
                "reminder_day_\(challenge.id.uuidString)",
                "reminder_morning_\(challenge.id.uuidString)",
                "reminder_hours_\(challenge.id.uuidString)",
                "match_reminder_\(challenge.id)",
                "score_reminder_\(challenge.id.uuidString)"
            ]
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
            await loadChallenges()
            await MainActor.run {
                withAnimation { toast = ToastData(icon: "xmark.circle.fill", message: "Challenge cancelled.", color: Theme.sub) }
            }
        } catch {
            if !isCancellationError(error) { loadError = error.localizedDescription }
        }
    }

    private func acceptCounter(_ challenge: Challenge) async {
        guard let date = challenge.counter_offer_date else { return }
        let opponentName = opponentName(for: challenge)
        do {
            try await repo.acceptCounterOffer(id: challenge.id, counterDate: date)
            await loadChallenges()
            notificationManager.show(icon: "checkmark.circle.fill",
                                     title: "New Time Confirmed",
                                     message: "Match with \(opponentName) is set.",
                                     color: Theme.purple)
        } catch {
            if !isCancellationError(error) { loadError = error.localizedDescription }
        }
    }

    private func declineCounter(_ challenge: Challenge) async {
        do {
            try await repo.declineCounterOffer(id: challenge.id)
            await loadChallenges()
            notificationManager.show(icon: "xmark.circle.fill",
                                     title: "Time Change Declined",
                                     message: "Keeping the original match time.",
                                     color: Theme.sub)
        } catch {
            if !isCancellationError(error) { loadError = error.localizedDescription }
        }
    }

    private func acceptOpen(_ challenge: Challenge) async {
        guard let uid = userId else { return }
        do {
            try await repo.acceptOpenChallenge(id: challenge.id, acceptingUser: uid)
            await loadChallenges()
            // Single notification — banner at top only (avoid toast + banner double-up)
            notificationManager.show(icon: "bolt.fill",
                                     title: "You're In!",
                                     message: "Open challenge accepted. Check your schedule.",
                                     color: Theme.purple)
        } catch {
            if !isCancellationError(error) { loadError = error.localizedDescription }
        }
    }
}

// MARK: - Completed Challenge Row (with ranking changes)

private struct CompletedChallengeRow: View {
    let challenge: Challenge
    let opponentName: String
    let match: Match?
    let myUserId: UUID?

    private var isWin: Bool {
        guard let match else {
            return challenge.proposed_winner == myUserId
        }
        return match.winner == myUserId
    }

    private var isRanked: Bool {
        match?.is_ranked != false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Row 1: Opponent name + Ranked/Unranked badge
            HStack {
                HStack(spacing: 4) {
                    Text("Opponent:")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.sub)
                    Text(opponentName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                }

                Spacer()

                if isRanked {
                    Text("Ranked")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.purple)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Theme.purple.opacity(0.12))
                        .clipShape(Capsule())
                } else {
                    Text("Unranked")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.gold)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Theme.gold.opacity(0.12))
                        .clipShape(Capsule())
                }
            }

            // Row 2: Won/Lost + Score
            HStack(spacing: 8) {
                Text(isWin ? "Won" : "Lost")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(isWin ? .green : .red)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((isWin ? Color.green : Color.red).opacity(0.12))
                    .clipShape(Capsule())

                let score = match?.score ?? challenge.proposed_score
                if let score, !score.isEmpty {
                    Text(score)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.sub)
                }
            }

            // Row 3: Date
            if let date = match?.played_at ?? challenge.scheduled_for {
                HStack(spacing: 4) {
                    Image(systemName: "calendar")
                        .font(.system(size: 11))
                    Text(date, style: .date)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.sub)
            }

            // Row 4: Ladder position change (only if ranked and data available)
            if isRanked, let rankChange = myRankChange {
                LadderPositionBadge(before: rankChange.before, after: rankChange.after)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.gold.opacity(0.35), lineWidth: 1)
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

// MARK: - Ladder Position Badge

private struct LadderPositionBadge: View {
    let before: Int
    let after: Int

    private var improved: Bool { after < before }
    private var changed: Bool  { after != before }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "list.number")
                .font(.system(size: 10, weight: .bold))
            Text("Ladder:")
                .font(.system(size: 11, weight: .medium))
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
}


// MARK: - Challenge Row

private struct ChallengeRow: View {
    let challenge: Challenge
    let opponentName: String
    let isReceived: Bool
    var onRespond: (() -> Void)? = nil
    var onAcceptCounter: (() -> Void)? = nil
    var onDeclineCounter: (() -> Void)? = nil
    /// When true, bottom corners are squared off to connect to a footer button below
    var hasFooter: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(opponentName)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.text)

                    HStack(spacing: 6) {
                        if let format = challenge.matchFormatEnum {
                            Text(format.shortName)
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .foregroundStyle(Theme.purple)
                                .background(Theme.purple.opacity(0.10))
                                .clipShape(Capsule())
                        }
                        if challenge.is_ranked == false {
                            Text("Unranked")
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .foregroundStyle(Theme.gold)
                                .background(Theme.gold.opacity(0.10))
                                .clipShape(Capsule())
                        }
                    }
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
                .buttonStyle(.haptic)
            }

            // Counter offer accept/decline — show to whoever received the counter (either player)
            if challenge.isCounterOffered && (onAcceptCounter != nil || onDeclineCounter != nil) {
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
                        .buttonStyle(.haptic)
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
                        .buttonStyle(.haptic)
                    }
                }
            }
        }
        .padding(14)
        .background(
            UnevenRoundedRectangle(
                topLeadingRadius: 16, bottomLeadingRadius: hasFooter ? 0 : 16,
                bottomTrailingRadius: hasFooter ? 0 : 16, topTrailingRadius: 16, style: .continuous
            )
            .fill(challenge.isCounterOffered ? Theme.gold.opacity(0.06) : Theme.card)
        )
        .overlay(
            UnevenRoundedRectangle(
                topLeadingRadius: 16, bottomLeadingRadius: hasFooter ? 0 : 16,
                bottomTrailingRadius: hasFooter ? 0 : 16, topTrailingRadius: 16, style: .continuous
            )
            .stroke(challenge.isCounterOffered
                    ? Theme.gold.opacity(0.3) : Theme.gold.opacity(0.35), lineWidth: 1)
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
        case "score_pending":   return "Score Pending"
        default: return status.replacingOccurrences(of: "_", with: " ").capitalized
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

// MARK: - Matchup Quality

private func matchupLabel(myRating: Int, theirRating: Int) -> (String, Color) {
    let diff = abs(myRating - theirRating)
    if diff <= 30 { return ("Great Match", Color.green) }
    if diff <= 60 { return ("Competitive", Color(red: 0.18, green: 0.72, blue: 0.56)) }
    if diff <= 100 { return ("Challenging", Color.orange) }
    return ("Skill Gap", Color.red.opacity(0.7))
}

// MARK: - Open Challenge Card

private struct OpenChallengeCard: View {
    let challenge: Challenge
    let posterName: String
    let posterProfile: Profile?
    let isOwn: Bool
    var myRating: Int? = nil
    var onCancel: (() -> Void)? = nil
    var onRespond: (() -> Void)? = nil

    private var locationText: String? {
        if let city = challenge.city, !city.isEmpty { return city }
        if let loc = challenge.location_name { return loc }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {

            // Top row: format + ranked/unranked + time
            HStack(spacing: 8) {
                if let format = challenge.matchFormatEnum {
                    HStack(spacing: 4) {
                        Image(systemName: format.icon)
                            .font(.system(size: 11))
                        Text(format.shortName)
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(Theme.purple)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Theme.purple.opacity(0.10))
                    .clipShape(Capsule())
                }

                if challenge.is_ranked == false && challenge.matchFormatEnum != .unstructured {
                    Text("Unranked")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Theme.sub.opacity(0.10))
                        .clipShape(Capsule())
                }

                Spacer()

                if let date = challenge.scheduled_for {
                    HStack(spacing: 4) {
                        Image(systemName: "calendar")
                            .font(.system(size: 11))
                        Text(date, style: .date)
                        Text(date, style: .time)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.sub)
                } else {
                    Text("Flexible time")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                }
            }

            // Location — big and prominent
            if let loc = locationText {
                HStack(spacing: 6) {
                    Image(systemName: challenge.location_name != nil ? "mappin.circle.fill" : "mappin.circle")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.gold)
                    Text(loc)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.text)
                }
            }

            // Poster info: V-rating + name + matchup
            HStack(spacing: 8) {
                if let tier = posterProfile?.tier {
                    let pos = TierMeta.shortLabel(tier: tier, rating: posterProfile?.rating ?? 300)
                    Text(pos)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(TierMeta.color(for: tier))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(TierMeta.color(for: tier).opacity(0.12))
                        .clipShape(Capsule())
                }

                if !isOwn, let myR = myRating, let theirR = posterProfile?.rating {
                    let (label, color) = matchupLabel(myRating: myR, theirRating: theirR)
                    Text(label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(color.opacity(0.12))
                        .clipShape(Capsule())
                }

                HStack(spacing: 4) {
                    Image(systemName: "megaphone.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub)
                    Text(posterName)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.sub)
                }
            }

            // Message
            if let message = challenge.message, !message.isEmpty {
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text.opacity(0.75))
                    .lineLimit(2)
            }

            // Match extras (fee, balls)
            let hasExtras = (challenge.guest_fee != nil && !(challenge.guest_fee ?? "").isEmpty)
                         || (challenge.balls_provided != nil && !(challenge.balls_provided ?? "").isEmpty)
            if hasExtras {
                HStack(spacing: 12) {
                    if let fee = challenge.guest_fee, !fee.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "dollarsign.circle").font(.system(size: 12))
                            Text(fee)
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.sub)
                    }
                    if let balls = challenge.balls_provided, !balls.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "circle.fill").font(.system(size: 9))
                            Text(formatBalls(balls, challengerName: posterName))
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.sub)
                    }
                }
            }

            // Actions
            if isOwn {
                if let onCancel {
                    Button(action: onCancel) {
                        Text("Cancel Challenge")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .foregroundStyle(.red)
                            .background(.red.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
            } else {
                if let onRespond {
                    Button(action: onRespond) {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right.circle.fill")
                                .font(.system(size: 13))
                            Text("Details")
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .foregroundStyle(.white)
                        .background(Theme.purple)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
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
                .stroke(Theme.gold.opacity(0.45), lineWidth: 1.5)
        )
    }
}

// MARK: - Open Challenge Respond Sheet

struct OpenChallengeRespondSheet: View {
    let challenge: Challenge
    let posterName: String
    let posterProfile: Profile?
    let auth: AuthViewModel
    let onAccept: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isAccepting = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {

                    // Poster info header — tappable to view profile
                    NavigationLink(destination: PlayerProfileView(playerId: challenge.from_user, auth: auth)) {
                        VStack(spacing: 8) {
                            AvatarView(
                                url: posterProfile?.avatar_url,
                                size: 64,
                                name: posterName
                            )
                            .overlay(Circle().stroke(Theme.gold.opacity(0.5), lineWidth: 2))

                            HStack(spacing: 6) {
                                Text(posterName)
                                    .font(.system(size: 22, weight: .bold))
                                    .foregroundStyle(Theme.text)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.sub)
                            }
                            Text("is looking for a match")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.sub)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                    }
                    .buttonStyle(.haptic)

                    // Match format
                    if let format = challenge.matchFormatEnum {
                        DetailRow2(icon: format.icon, label: "Format", value: "\(format.displayName) · \(format.estimatedTime)")
                    }

                    // Location — map if lat/lng available, otherwise plain text
                    if challenge.hasLocation, let lat = challenge.location_lat, let lng = challenge.location_lng {
                        VStack(alignment: .leading, spacing: 10) {
                            if let name = challenge.location_name {
                                HStack(spacing: 8) {
                                    Image(systemName: "mappin.circle.fill")
                                        .foregroundStyle(Theme.purple)
                                    Text(name)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(Theme.text)
                                }
                            } else if let city = challenge.city, !city.isEmpty {
                                HStack(spacing: 8) {
                                    Image(systemName: "mappin.circle.fill")
                                        .foregroundStyle(Theme.purple)
                                    Text(city)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(Theme.text)
                                }
                            }

                            let coord = CLLocationCoordinate2D(latitude: lat, longitude: lng)
                            Map(position: .constant(.region(MKCoordinateRegion(
                                center: coord,
                                latitudinalMeters: 2000,
                                longitudinalMeters: 2000
                            )))) {
                                Marker(challenge.location_name ?? "Location", coordinate: coord)
                                    .tint(Theme.purple)
                            }
                            .frame(height: 180)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .allowsHitTesting(false)

                            Button {
                                let mapItem = MKMapItem(placemark: MKPlacemark(coordinate: coord))
                                mapItem.name = challenge.location_name
                                mapItem.openInMaps(launchOptions: [
                                    MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving
                                ])
                            } label: {
                                HStack {
                                    Image(systemName: "arrow.triangle.turn.up.right.circle")
                                    Text("Open in Maps")
                                }
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.purple)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Theme.purple.opacity(0.10))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }
                        .padding(14)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    } else if let city = challenge.city, !city.isEmpty {
                        DetailRow2(icon: "mappin.circle.fill", label: "Location", value: city)
                    } else if let loc = challenge.location_name {
                        DetailRow2(icon: "mappin.circle.fill", label: "Location", value: loc)
                    }

                    // Date/time
                    if let date = challenge.scheduled_for {
                        DetailRow2(
                            icon: "calendar",
                            label: "Scheduled",
                            value: date.formatted(date: .abbreviated, time: .shortened)
                        )
                    }

                    // Guest fee
                    if let fee = challenge.guest_fee, !fee.isEmpty {
                        DetailRow2(icon: "dollarsign.circle", label: "Guest Fee", value: fee)
                    }

                    // Balls
                    if let balls = challenge.balls_provided, !balls.isEmpty {
                        DetailRow2(icon: "circle.fill", label: "Balls", value: formatBalls(balls, challengerName: posterName))
                    }

                    // Court info
                    if let court = challenge.court_info, !court.isEmpty {
                        DetailRow2(icon: "building.2", label: "Court", value: court)
                    }

                    // Message
                    if let msg = challenge.message, !msg.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("MESSAGE")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.sub)
                                .tracking(1)
                            Text(msg)
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(14)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.35), lineWidth: 1))
                    }

                    // Ranked/unranked notice
                    if challenge.is_ranked == false {
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle.fill")
                                .foregroundStyle(Theme.sub)
                            Text("This challenge won't affect your ladder ranking.")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.sub)
                        }
                        .padding(12)
                        .background(Theme.sub.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    // Accept button
                    Button {
                        isAccepting = true
                        Task {
                            await onAccept()
                            isAccepting = false
                            dismiss()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if isAccepting {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "hand.raised.fill")
                                Text("I'm In!")
                            }
                        }
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Theme.purple)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .disabled(isAccepting)

                    Button("Maybe Later") { dismiss() }
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.sub)

                    Spacer(minLength: 20)
                }
                .padding(20)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("Open Challenge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    BackButton { dismiss() }
                        .foregroundStyle(Theme.sub)
                }
            }
        }
    }
}

struct DetailRow2: View {
    let icon: String
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(Theme.purple)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(label.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                    .tracking(0.8)
                Text(value)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.text)
            }
            Spacer()
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.35), lineWidth: 1))
    }
}

// MARK: - Open Filter Sheet

private struct OpenFilterSheet: View {
    @Binding var ratingWindow: Int?
    @Environment(\.dismiss) private var dismiss

    private let options: [(label: String, value: Int?)] = [
        ("Any skill level", nil),
        ("Close match (±20)", 20),
        ("Similar level (±50)", 50),
        ("Nearby level (±100)", 100),
        ("Open range (±200)", 200),
    ]

    var body: some View {
        NavigationStack {
            List {
                Section("SKILL RANGE") {
                    ForEach(options, id: \.label) { option in
                        Button {
                            ratingWindow = option.value
                            dismiss()
                        } label: {
                            HStack {
                                Text(option.label)
                                    .foregroundStyle(Theme.text)
                                Spacer()
                                if ratingWindow == option.value {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Theme.purple)
                                        .font(.system(size: 13, weight: .semibold))
                                }
                            }
                        }
                        .listRowBackground(ratingWindow == option.value ? Theme.purple.opacity(0.06) : nil)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Filter Challenges")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Match Alert Config Sheet

private struct MatchAlertConfigSheet: View {
    @Binding var alertsEnabled: Bool
    @Binding var alertMiles: Double
    @Binding var alertRatingWindow: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Match Alerts", isOn: $alertsEnabled)
                        .tint(Theme.purple)
                        .sensoryFeedback(.selection, trigger: alertsEnabled)
                } footer: {
                    Text("Get notified when new open challenges match your criteria.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                }

                if alertsEnabled {
                    Section("DISTANCE") {
                        ForEach([(0.0, "Any distance"), (5.0, "Within 5 miles"), (15.0, "Within 15 miles"), (50.0, "Within 50 miles")], id: \.0) { (miles, label) in
                            Button { alertMiles = miles } label: {
                                HStack {
                                    Text(label).foregroundStyle(Theme.text)
                                    Spacer()
                                    if alertMiles == miles {
                                        Image(systemName: "checkmark").foregroundStyle(Theme.purple).font(.system(size: 13, weight: .semibold))
                                    }
                                }
                            }
                            .listRowBackground(alertMiles == miles ? Theme.purple.opacity(0.06) : nil)
                        }
                    }

                    Section("SKILL RANGE") {
                        ForEach([(0, "Any skill level"), (20, "Close match (±20)"), (50, "Similar level (±50)"), (100, "Nearby level (±100)")], id: \.0) { (window, label) in
                            Button { alertRatingWindow = window } label: {
                                HStack {
                                    Text(label).foregroundStyle(Theme.text)
                                    Spacer()
                                    if alertRatingWindow == window {
                                        Image(systemName: "checkmark").foregroundStyle(Theme.purple).font(.system(size: 13, weight: .semibold))
                                    }
                                }
                            }
                            .listRowBackground(alertRatingWindow == window ? Theme.purple.opacity(0.06) : nil)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Match Alerts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
