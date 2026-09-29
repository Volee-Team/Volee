//
//  HomeView.swift
//  Volee
//
//  Created by John Dsouza on 2/25/26.
//

import SwiftUI
import UserNotifications
import Supabase


struct HomeView: View {
    @ObservedObject var auth: AuthViewModel
    @EnvironmentObject private var notificationManager: InAppNotificationManager
    // Tara 2026-06-04 / App Review 2.1(a): observe SubscriptionManager
    // so the expired banner reactively disappears the moment the user's
    // entitlement flips (purchase completes, restore succeeds, webhook
    // updates family_groups). Previously the @Published changes fired
    // but HomeView wasn't observing, so the banner stayed even after a
    // successful purchase — which Apple flagged as a bug.
    @ObservedObject private var subscriptions = SubscriptionManager.shared

    @State private var profile: Profile?
    @State private var matches: [Match] = []
    @State private var matchOpponentNames: [UUID: String] = [:]
    @State private var ladderPosition: Int?
    @State private var challenges: [Challenge] = []
    @State private var challengeProfiles: [UUID: String] = [:]
    /// Poster home cities, keyed by user id. Used to evaluate "is this open
    /// challenge actually nearby?" when the challenge itself has no city or
    /// location set - we fall back to the poster's home city as a proxy.
    /// Without this, the home screen's "Open Challenges Nearby" section
    /// happily showed posts from other cities.
    @State private var posterCities: [UUID: String] = [:]
    /// Poster bracket (true = adult, false = junior), keyed by user id.
    /// Drives the cross-bracket filter on the "Nearby" section per the
    /// hard-isolation rule (CLAUDE.md). Adults have ntrp set, juniors don't.
    @State private var posterIsAdult: [UUID: Bool] = [:]
    @State private var openChallenges: [Challenge] = []
    /// Doubles on Home (REQ-X2). The enrollment model answers "what's my
    /// team state", the ladder model supplies standings and the challenges
    /// waiting on my team. Both load AFTER the singles data, off the main
    /// load path, so a slow doubles fetch never delays the screen.
    @StateObject private var doublesVM = DoublesEnrollmentViewModel()
    @StateObject private var doublesLadderVM = DoublesLadderViewModel()
    @State private var doublesPollTick = 0
    @State private var doublesRatingTarget: DoublesPendingRating?
    @State private var loading = true
    @State private var loadError: String?
    @AppStorage("myAvatarUrl") private var cachedAvatarUrl: String = ""
    @AppStorage("requestedTab") private var requestedTab: Int = -1

    // Response sheet
    @State private var respondTarget: Challenge? = nil
    // Open challenge respond sheet
    @State private var openRespondTarget: Challenge? = nil
    /// Range-challenge accept flow: when the user taps Accept on an open
    /// challenge that has a time range, the respond sheet dismisses itself
    /// and we present this sheet instead so the accepter can pick a
    /// specific moment within the poster's window.
    @State private var pickTimeTarget: Challenge? = nil
    /// Captured at the moment the user taps Accept inside the respond
    /// sheet. The sheet then dismisses itself; the parent's `onDismiss`
    /// reads this and presents `pickTimeTarget`. This avoids the
    /// sheet-on-sheet race that arose when we tried to swap
    /// `openRespondTarget` and `pickTimeTarget` simultaneously.
    @State private var pendingPickTimeChallenge: Challenge? = nil
    // Score confirmation
    @State private var confirmTarget: Challenge? = nil
    /// Tara 2026-05-22: set when the user disputes a proposed score.
    /// Presents ReportMatchView so they can submit their counter-score.
    @State private var disputeReportTarget: Challenge? = nil
    @State private var isConfirming = false
    @State private var isDisputing = false

    // Hero header: family picker + settings
    @State private var showFamilyPicker = false
    // Managing-parent home: open the management sheet from the home
    // dashboard card so a non-playing owner doesn't have to dig into
    // Settings → Family every time they want to add a kid.
    @State private var showFamilyManagement = false

    private let profileRepo = ProfileRepository()
    private let matchRepo = MatchRepository()
    private let challengeRepo = ChallengeRepository()

    private var currentChallenges: [Challenge] {
        challenges.filter { $0.isPending || $0.isAccepted || $0.isCounterOffered || $0.isScorePending }
        // isCancelled is intentionally excluded - those go to cancelledByOpponent action items
    }

    // Pending received challenges that need a response
    private var pendingReceived: [Challenge] {
        challenges.filter { $0.isPending && $0.to_user == auth.userId }
    }

    // Counter-offered challenges where I need to respond - only shown to the person who did NOT send the counter.
    private var counterOffersToMe: [Challenge] {
        guard let uid = auth.userId else { return [] }
        return challenges.filter { c in
            guard c.isCounterOffered else { return false }
            // Use counter_offer_by if available; fall back to: from_user received the (first) counter
            if let by = c.counter_offer_by { return by != uid }
            return c.from_user == uid
        }
    }

    // Accepted matches that still need a score entered. Covers two cases:
    //   1. Has a scheduled_for that's passed by 10+ minutes - traditional case.
    //   2. No scheduled_for (flexible match) but accepted more than a day ago -
    //      assume it got played and needs to be scored.
    // Either way, while it sits in "accepted" status, it's a score-pending action.
    private var scoreEntryNeeded: [Challenge] {
        let now = Date()
        return challenges.filter { c in
            guard c.isAccepted else { return false }
            if let scheduled = c.scheduled_for {
                // 5-min grace matches the Past-tab move threshold
                // (`ChallengesView.acceptedChallenges`). Was 10 min, which
                // created a 5-min window where the match was in Past but
                // NOT yet in Home → Action Required, so the user could
                // miss the prompt. Tara 2026-05-17.
                return scheduled.addingTimeInterval(5 * 60) < now
            }
            if let created = c.created_at {
                return created.addingTimeInterval(24 * 3600) < now
            }
            return false
        }
    }

    // Matches that the opponent cancelled - I need to be aware
    private var cancelledByOpponent: [Challenge] {
        guard let uid = auth.userId else { return [] }
        return challenges.filter { c in
            c.isCancelled && c.cancelled_by != uid
        }
    }

    // Challenges where the OTHER player proposed a score and I need to confirm
    private var scoreConfirmations: [Challenge] {
        guard let uid = auth.userId else { return [] }
        return challenges.filter { $0.isScorePending && $0.proposed_by != uid }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Mauve hero header. Replaces the old "Home"
                // VoleeHeader so the home screen feels like a personal
                // dashboard (Tara reference 2026-05-11): user name
                // prominently centered with avatar, tagline below,
                // profile-switcher + settings buttons tucked top-right.
                // Background extends into the top safe area so the
                // status bar reads on mauve.
                homeHeroHeader

                Group {
                    if loading {
                        ProgressView("Loading...")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let profile, profile.is_managing_parent == true {
                        // Managing parent: no tennis identity → skip the
                        // tier card / matches / open-challenges sections
                        // entirely. They get a single "Manage your family"
                        // dashboard with quick access to the management
                        // sheet + the user picker. See ContentView's
                        // finalizeManagingFamily for how a profile ends up
                        // in this state.
                        managingParentDashboard(profile: profile)
                    } else if let profile {
                        ScrollView {
                        VStack(alignment: .leading, spacing: 14) {

                            // MARK: Expired-subscription banner
                            // Tara 2026-05-30 / Apple Review 2.1: when
                            // the user's subscription has ended, surface
                            // a persistent banner at the very top of the
                            // home screen with a direct path to the
                            // subscription manager. Stays visible until
                            // they resubscribe.
                            if !Subscription.isActiveSync {
                                expiredSubscriptionBanner
                            }

                            // MARK: Combined Season Card
                            combinedSeasonCard(profile: profile)

                            // MARK: Doubles track choice (REQ-E4 / X6)
                            // Anyone not on a team yet, until they choose.
                            if let uid = auth.userId, doublesVM.stage.team == nil {
                                DoublesTrackCard(userId: uid)
                            }

                            // MARK: Doubles team
                            doublesTeamSection

                            // MARK: Error
                            if let err = loadError {
                                Text(err)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.red)
                            }

                            // MARK: Action Required
                            let actionCount = pendingReceived.count + scoreConfirmations.count + counterOffersToMe.count + scoreEntryNeeded.count + cancelledByOpponent.count + doublesActionCount
                            if actionCount > 0 {
                                actionRequiredSection
                            }

                            // MARK: Upcoming Matches (accepted, soonest first, max 3)
                            let upcomingAccepted = currentChallenges
                                .filter { c in
                                    guard c.isAccepted else { return false }
                                    if let t = c.scheduled_for { return t.addingTimeInterval(5 * 60) > Date() }
                                    return true
                                }
                                .sorted { ($0.scheduled_for ?? .distantFuture) < ($1.scheduled_for ?? .distantFuture) }

                            if !upcomingAccepted.isEmpty {
                                HStack {
                                    SectionHeader(title: "Upcoming Matches")
                                    Spacer()
                                    if upcomingAccepted.count > 3 {
                                        Button("See All (\(upcomingAccepted.count))") {
                                            requestedTab = 2
                                        }
                                        .buttonStyle(.voleeChip())
                                    }
                                }
                                ForEach(upcomingAccepted.prefix(3)) { c in
                                    NavigationLink {
                                        ChallengeDetailView(
                                            challenge: c,
                                            opponentName: challengeOpponentName(for: c),
                                            isReceived: c.to_user == auth.userId,
                                            myUserId: auth.userId,
                                            auth: auth,
                                            onAccept: {},
                                            onDecline: {},
                                            onCancel: { Task { await cancel(c) } },
                                            onReported: { Task { await loadData() } }
                                        )
                                    } label: {
                                        HomeChallengeRow(
                                            challenge: c,
                                            opponentName: challengeOpponentName(for: c),
                                            isReceived: c.to_user == auth.userId
                                        )
                                    }
                                    .buttonStyle(.haptic)
                                }
                            }

                            // MARK: Open Challenges Nearby (max 3)
                            // Filtered by nearbyOpenChallenges() - see that
                            // method for the city-matching rules. Inlining
                            // the closure here was tripping the SwiftUI
                            // ViewBuilder type-checker.
                            let othersOpen = nearbyOpenChallenges()
                            if !othersOpen.isEmpty {
                                Rectangle()
                                    .fill(Theme.gold.opacity(0.5))
                                    .frame(height: 1)
                                    .padding(.vertical, 2)

                                HStack {
                                    SectionHeader(title: "Open Challenges Nearby")
                                    Spacer()
                                    if othersOpen.count > 3 {
                                        Button("See All (\(othersOpen.count))") {
                                            requestedTab = 2
                                        }
                                        .buttonStyle(.voleeChip())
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
                                    Button("See All \(othersOpen.count) Open Challenges →") {
                                        requestedTab = 2
                                    }
                                    .buttonStyle(.voleeTinted(.neutral))
                                }
                            }

                            // MARK: Last Match
                            // Show only the SINGLE most recent ranked
                            // result (Tara 2026-05-11). Used to show
                            // up to 3, which made the home feed feel
                            // like a history log - the full record
                            // lives on the profile, the home screen
                            // should answer "what just happened?".
                            // Tappable into ChallengeDetailView via
                            // the match's challenge_id when we have
                            // that challenge cached (everything except
                            // self-logged casual matches without a
                            // challenge row).
                            if let lastMatch = recentRankedResults.first {
                                Rectangle()
                                    .fill(Theme.gold.opacity(0.5))
                                    .frame(height: 1)
                                    .padding(.vertical, 2)

                                SectionHeader(title: "Last Match")

                                let linkedChallenge: Challenge? = lastMatch.challenge_id.flatMap { cid in
                                    challenges.first(where: { $0.id == cid })
                                }

                                if let c = linkedChallenge {
                                    NavigationLink {
                                        ChallengeDetailView(
                                            challenge: c,
                                            opponentName: challengeOpponentName(for: c),
                                            isReceived: c.to_user == auth.userId,
                                            myUserId: auth.userId,
                                            auth: auth,
                                            onAccept: {},
                                            onDecline: {},
                                            onCancel: {},
                                            onReported: { Task { await loadData() } }
                                        )
                                    } label: {
                                        HomeMatchResultRow(
                                            match: lastMatch,
                                            myUserId: auth.userId,
                                            opponentName: matchOpponentName(for: lastMatch)
                                        )
                                    }
                                    .buttonStyle(.haptic)
                                } else {
                                    HomeMatchResultRow(
                                        match: lastMatch,
                                        myUserId: auth.userId,
                                        opponentName: matchOpponentName(for: lastMatch)
                                    )
                                }
                            }

                            // MARK: Empty state
                            // Nothing to do? Tell the user what this screen WILL show
                            // so they don't think the app is broken.
                            let nothingToShow = actionCount == 0
                                && upcomingAccepted.isEmpty
                                && othersOpen.isEmpty
                                && recentRankedResults.isEmpty
                            if nothingToShow {
                                VStack(spacing: 12) {
                                    Image(systemName: "tennisball.fill")
                                        .font(.system(size: 32))
                                        .foregroundStyle(Theme.purple.opacity(0.55))
                                    Text("All quiet for now")
                                        .font(.system(size: 17, weight: .semibold))
                                        .foregroundStyle(Theme.text)
                                    Text("Upcoming matches, requests, and recent results will show up here.")
                                        .font(.system(size: 13))
                                        .foregroundStyle(Theme.sub)
                                        .multilineTextAlignment(.center)
                                    Button { requestedTab = 2 } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "megaphone.fill")
                                                .font(.system(size: 12))
                                            Text("Browse open challenges")
                                        }
                                    }
                                    .buttonStyle(.voleeChip())
                                    .padding(.top, 4)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 28)
                                .padding(.horizontal, 16)
                                .background(Theme.card)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14)
                                    .stroke(Theme.gold.opacity(0.5), lineWidth: 1))
                                .padding(.top, 8)
                            }

                            Spacer(minLength: 100)
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 8)
                    }
                    .refreshableNonCancelling { await loadData() }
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
            }
            .background(homePageGradient.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .fullScreenCover(isPresented: $showFamilyPicker) {
                // Family picker - fullScreenCover so the tab bar (and
                // the current Home view underneath) are completely
                // hidden during the switch. Wrapped in its own
                // NavigationStack because FamilyPickerView no longer
                // wraps itself. Same pattern as PlayerProfileView's
                // switch icon.
                NavigationStack {
                    FamilyPickerView(auth: auth) {
                        showFamilyPicker = false
                    }
                }
            }
            // Managing-parent dashboard CTA - opens the same
            // FamilyManagementView that SettingsView opens. Sheet (not
            // fullScreenCover) so dismissing returns to home naturally.
            .sheet(isPresented: $showFamilyManagement) {
                FamilyManagementView(auth: auth)
            }
            .navigationDestination(for: UUID.self) { playerId in
                PlayerProfileView(playerId: playerId, auth: auth)
            }
            .task { await loadData() }
            .onReceive(NotificationCenter.default.publisher(for: .challengesChanged)) { _ in
                Task { await loadData(showSpinner: false) }
            }
            .sheet(item: $doublesRatingTarget) { pending in
                DoublesRateMatchView(pending: pending) {
                    Task { await doublesVM.loadPendingRatings() }
                }
            }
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
            .sheet(item: $openRespondTarget,
                   // After the respond sheet finishes dismissing, if the user
                   // tapped Accept on a range challenge, hand off to the
                   // pick-time sheet. Doing this in onDismiss (rather than
                   // racing two .sheet bindings) is what makes the second
                   // sheet actually appear.
                   onDismiss: {
                       if let pending = pendingPickTimeChallenge {
                           pendingPickTimeChallenge = nil
                           pickTimeTarget = pending
                       }
                   }) { challenge in
                OpenChallengeRespondSheet(
                    challenge: challenge,
                    posterName: challengeProfiles[challenge.from_user] ?? "Player",
                    posterProfile: nil,
                    auth: auth,
                    // ALL open accepts go through PickAcceptTimeSheet so
                    // the accepted match always has a concrete time —
                    // both range and time-less opens. Tara 2026-05-22.
                    onAccept: {
                        pendingPickTimeChallenge = challenge
                    }
                )
            }
            .sheet(item: $pickTimeTarget) { challenge in
                PickAcceptTimeSheet(
                    challenge: challenge,
                    posterName: challengeProfiles[challenge.from_user] ?? "Player",
                    acceptingUserId: auth.userId ?? UUID(),
                    onCompleted: { err in
                        if let err {
                            loadError = err
                        } else {
                            loadError = nil
                            Task { await loadData() }
                        }
                    }
                )
            }
            .sheet(item: $confirmTarget) { c in
                ScoreConfirmationSheet(
                    challenge: c,
                    opponentName: challengeOpponentName(for: c),
                    myUserId: auth.userId,
                    matchRepo: matchRepo,
                    challengeRepo: challengeRepo,
                    onDone: { Task { await loadData() } },
                    // Open ReportMatchView so the disputer enters their
                    // counter-score immediately.
                    onDispute: { disputeReportTarget = c }
                )
            }
            .sheet(item: $disputeReportTarget) { c in
                if let uid = auth.userId {
                    ReportMatchView(
                        challenge: c,
                        myUserId: uid,
                        opponentName: challengeOpponentName(for: c)
                    ) {
                        Task { await loadData() }
                    }
                }
            }
        }
    }

    // MARK: - Managing-parent dashboard
    //
    // Shown when profile.is_managing_parent == true. The user has no
    // tennis identity (no tier/ntrp/rating), so every section of the
    // playing-user dashboard is meaningless. We replace the entire
    // body with a small card that fronts the family management sheet
    // and the user picker. The hero header (avatar + name + family
    // picker icon) still renders above this since that lives outside
    // the conditional.

    @ViewBuilder
    private func managingParentDashboard(profile: Profile) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Identity card - no rating chip, no ladder rank.
                VStack(alignment: .leading, spacing: 8) {
                    Text("MANAGING PARENT")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                        .tracking(1.2)
                    Text("You're set up to manage your family - no tennis profile, no ladder rank, just billing and kids")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))

                // Primary CTA - open the management sheet inline so the
                // parent doesn't have to dig into Settings → Family.
                Button { showFamilyManagement = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "person.3.fill")
                            .font(.system(size: 16, weight: .semibold))
                        Text("Manage Family")
                            .font(.system(size: 15, weight: .semibold))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                .buttonStyle(.voleePrimary)

                // Secondary CTA - switch into a kid account. Reuses the
                // existing showFamilyPicker state on this view so the
                // hero header's people icon and this button surface the
                // same picker.
                Button { showFamilyPicker = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "person.2.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.purple)
                        Text("Switch to a Kid")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sub)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
                }
                .buttonStyle(.haptic)

                Text("Adults playing tennis sign up under their own account. The family plan covers up to 5 playing members including up to 2 parents.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.sub.opacity(0.85))
                    .padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
        }
    }

    // MARK: - Action Required Section

    @ViewBuilder
    private var actionRequiredSection: some View {
        let totalCount = pendingReceived.count + scoreConfirmations.count + counterOffersToMe.count + scoreEntryNeeded.count + cancelledByOpponent.count + doublesActionCount
        VStack(alignment: .leading, spacing: 10) {
            actionRequiredHeader(count: totalCount)
            actionRequiredCancelled
            actionRequiredScoreEntry
            actionRequiredPending
            actionRequiredConfirmations
            actionRequiredCounters
            actionRequiredDoubles
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.purple.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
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
    private var actionRequiredCancelled: some View {
        ForEach(cancelledByOpponent) { c in
            ActionRequiredRow(
                icon: "xmark.circle.fill",
                color: .red,
                title: "\(challengeOpponentName(for: c)) cancelled the match",
                subtitle: c.scheduled_for.map { "Was scheduled \(formatted($0))" } ?? "Match cancelled",
                actionLabel: "Dismiss"
            ) {
                Task { await dismissCancelled(c) }
            }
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
                // Score entry rows get a bigger, urgent card - ochre tint so it
                // reads in-palette but is clearly the most attention-grabbing item.
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Theme.ochre)
                            .frame(width: 42, height: 42)
                        Image(systemName: "flag.checkered")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Enter Your Score")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Theme.text)
                        Text("vs \(challengeOpponentName(for: c))")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sub)
                    }
                    Spacer()
                    Text("Enter")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Theme.ochre)
                        .clipShape(Capsule())
                }
                .padding(12)
                .background(Theme.ochre.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.ochre.opacity(0.6), lineWidth: 1.5))
            }
            .buttonStyle(.haptic)
        }
    }

    @ViewBuilder
    private var actionRequiredPending: some View {
        ForEach(pendingReceived) { c in
            let name = challengeOpponentName(for: c)
            NavigationLink {
                ChallengeDetailView(
                    challenge: c,
                    opponentName: name,
                    isReceived: true,
                    myUserId: auth.userId,
                    auth: auth,
                    onAccept: { Task { await loadData() } },
                    onDecline: { Task { await loadData() } },
                    onReported: { Task { await loadData() } },
                    onRespond: { respondTarget = c }
                )
            } label: {
                let sub = c.sport.capitalized + (c.matchFormatEnum.map { " · " + $0.shortName } ?? "")
                ActionRequiredRowLabel(
                    icon: "bolt.fill",
                    color: Theme.purple,
                    title: "\(name) challenged you",
                    subtitle: sub,
                    actionLabel: "View"
                )
            }
            .buttonStyle(.haptic)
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
            NavigationLink {
                ChallengeDetailView(
                    challenge: c,
                    opponentName: name,
                    isReceived: c.to_user == auth.userId,
                    myUserId: auth.userId,
                    auth: auth,
                    onAccept: { Task { await loadData() } },
                    onDecline: { Task { await loadData() } },
                    onReported: { Task { await loadData() } },
                    onRespond: { respondTarget = c }
                )
            } label: {
                let sub = c.counter_offer_date.map { formatted($0) } ?? (c.counter_offer_message ?? "Counter offer received")
                ActionRequiredRowLabel(
                    icon: "calendar.badge.clock",
                    color: Theme.gold,
                    title: "\(name) proposed a new time",
                    subtitle: sub,
                    actionLabel: "View"
                )
            }
            .buttonStyle(.haptic)
        }
    }

    // MARK: - Doubles (REQ-X2)

    /// Items on the doubles side that need this player to do something:
    /// an invite to answer, a challenge to my team to answer, a score to
    /// confirm. Mirrors the singles definition of "action required".
    private var doublesActionCount: Int {
        var n = 0
        if case .inviteReceived = doublesVM.stage { n += 1 }
        n += doublesLadderVM.incomingPending.count
        n += doublesScoresToConfirm.count
        n += doublesVM.pendingRatings.count
        return n
    }

    private var doublesScoresToConfirm: [DoublesChallenge] {
        guard let uid = auth.userId else { return [] }
        return doublesLadderVM.challenges.filter {
            doublesLadderVM.matchAwaitingMyConfirmation($0, userId: uid) != nil
        }
    }

    /// The card, or nothing. Hidden for juniors, unrated adults, a closed
    /// season with no team, and while loading — Home is a feed, not a place
    /// to explain why a feature doesn't apply.
    @ViewBuilder
    private var doublesTeamSection: some View {
        if let uid = auth.userId, DoublesTeamCard.showsCard(for: doublesVM.stage) {
            let myStanding = doublesLadderVM.standings.first { $0.team_id == doublesLadderVM.myTeamId }
            let next = doublesLadderVM.challenges
                .filter { ($0.stateEnum == .accepted || $0.stateEnum == .scheduled) && $0.scheduled_for.map { $0 > Date() } ?? false }
                .sorted { ($0.scheduled_for ?? .distantFuture) < ($1.scheduled_for ?? .distantFuture) }
                .first
            NavigationLink {
                DoublesEnrollmentView(userId: uid)
            } label: {
                DoublesTeamCard(
                    stage: doublesVM.stage,
                    userId: uid,
                    standing: myStanding,
                    nextMatch: next,
                    nextOpponent: next.map { doublesOpponentNames(for: $0) },
                    name: { doublesVM.name(for: $0) }
                )
            }
            .buttonStyle(.haptic)
            .accessibilityIdentifier("home_doubles_card")
        }
    }

    /// Doubles rows inside the Action Required box. An invite opens the team
    /// screen, where accepting lives; challenges and scores go to the
    /// Challenges tab, where the doubles rows carry their own buttons.
    @ViewBuilder
    private var actionRequiredDoubles: some View {
        if let uid = auth.userId, case .inviteReceived(let team, _, _) = doublesVM.stage {
            NavigationLink {
                DoublesEnrollmentView(userId: uid)
            } label: {
                ActionRequiredRowLabel(
                    icon: "person.2.fill",
                    color: Theme.doubles,
                    title: "\(doublesVM.name(for: team.created_by)) invited you to a doubles team",
                    subtitle: team.name ?? "Doubles team",
                    actionLabel: "View"
                )
            }
            .buttonStyle(.haptic)
        }
        ForEach(doublesLadderVM.incomingPending) { c in
            ActionRequiredRow(
                icon: "person.2.fill",
                color: Theme.doubles,
                title: "\(doublesOpponentNames(for: c)) challenged your team",
                subtitle: c.scheduled_for.map { "Doubles · " + formatted($0) } ?? "Doubles",
                actionLabel: "View"
            ) {
                requestedTab = 2
            }
        }
        ForEach(doublesScoresToConfirm) { c in
            ActionRequiredRow(
                icon: "flag.checkered",
                color: Theme.gold,
                title: "Confirm doubles score vs \(doublesOpponentNames(for: c))",
                subtitle: "They reported a result",
                actionLabel: "Review"
            ) {
                requestedTab = 2
            }
        }
        ForEach(doublesVM.pendingRatings.prefix(3)) { p in
            ActionRequiredRow(
                icon: "star.bubble.fill",
                color: Theme.gold,
                title: p.title ?? "Rate your match",
                subtitle: p.isFlex ? "Flex doubles" : "Doubles",
                actionLabel: "Rate"
            ) {
                doublesRatingTarget = p
            }
        }
    }

    private func doublesOpponentNames(for c: DoublesChallenge) -> String {
        guard let mine = doublesLadderVM.myTeamId else { return "Opponent" }
        let other = c.challenger_team_id == mine ? c.challenged_team_id : c.challenger_team_id
        return doublesLadderVM.rosterNames(for: other)
    }

    /// Runs after the singles load so the screen never waits on it. Adults
    /// only: doubles v1 is an adult bracket, and a junior's load would be
    /// three queries to learn "ineligible" every poll.
    private func loadDoubles(_ uid: UUID) async {
        guard profile?.canPlayDoubles == true else { return }
        await doublesVM.load(userId: uid)
        // REQ-F1: pending ratings surface here for everyone, including a
        // Flex-only player with no ladder, who otherwise never reaches the
        // team screen where the prompt used to live.
        await doublesVM.loadPendingRatings()
        if let ladder = doublesVM.stage.ladder {
            await doublesLadderVM.load(ladderId: ladder.id, userId: uid, seasonId: ladder.season_id)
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

    /// Soft dusty-rose tint that brands the top of the home page
    /// without creating a hard color block. Only a few shades off
    /// the cream `bgGradientTop`, so when it sits at the top of the
    /// page gradient there's no visible seam - just a subtle warm
    /// wash that fades into the existing cream gradient by ~30%.
    private static let homeTopTint = Color(red: 232/255, green: 201/255, blue: 204/255)

    /// Page background gradient for HomeView. Differs from the
    /// app-wide `Theme.bgGradient` by adding a dusty-rose tint at
    /// the very top. The cream stops match `Theme.bgGradient`'s
    /// values so when the hero ends and the rest of the scroll
    /// flows, it visually continues the same palette.
    private var homePageGradient: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: Self.homeTopTint,        location: 0.00),
                .init(color: Theme.bgGradientTop,     location: 0.30),
                .init(color: Theme.bgGradientBottom,  location: 1.00)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// Hero header - no background of its own anymore. Sits on the
    /// dusty-rose top of `homePageGradient` so there's no hard color
    /// transition. Text + icons use dark/purple tones since the
    /// background is now light.
    private var homeHeroHeader: some View {
        VStack(spacing: 8) {
            // Top utility row - icon-only switch + settings.
            HStack(spacing: 18) {
                Spacer()

                Button { showFamilyPicker = true } label: {
                    Image(systemName: "person.2.fill")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Theme.purple)
                }
                .buttonStyle(.haptic)

                NavigationLink {
                    SettingsView(auth: auth)
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Theme.purple)
                }
                .buttonStyle(.haptic)
                // An SF Symbol with no label is invisible to VoiceOver and
                // unaddressable in UI tests, which left automation guessing at
                // "the last hittable button" and tapping a tab instead.
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("settings_button")
            }

            // Avatar + name. Not tappable - see comment on
            // SettingsView's Edit Profile row for why the
            // self-profile screen was retired.
            VStack(spacing: 6) {
                AvatarView(
                    url: profile?.avatar_url ?? (cachedAvatarUrl.isEmpty ? nil : cachedAvatarUrl),
                    size: 64,
                    name: profile?.display_name
                )
                .overlay(Circle().stroke(Theme.purple.opacity(0.45), lineWidth: 2))

                Text(profile?.display_name ?? "")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.bottom, 6)
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
    }

    /// Persistent banner shown at the top of the home screen when the
    /// user's subscription has ended. Direct CTA to the iOS subscription
    /// manager so they can resubscribe in one tap. Apple Review 2.1
    /// (Tara 2026-05-30): the expired state needs to be obvious AND
    /// reachable — not buried at submit time.
    private var expiredSubscriptionBanner: some View {
        // Tara 2026-05-30: non-interactive informational banner. The
        // earlier link variant deep-linked to Settings → Apple ID →
        // Subscriptions but the URL behaviour was inconsistent
        // (Simulator vs device, with/without iCloud signed in), so the
        // banner is now read-only. The body text spells out the path
        // ("Settings → Family Plan") so the user knows where to go.
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(Subscription.expiredBannerTitle)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                Text(Subscription.expiredBannerBody)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(Theme.terracotta)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 18)
        .padding(.top, 4)
    }

    private func combinedSeasonCard(profile: Profile) -> some View {
        let tier = profile.tier ?? 0
        let tierColor = TierMeta.color(for: tier)

        return VStack(spacing: 12) {
            // Header: Season + Bucket + City
            HStack(spacing: 0) {
                HomeInfoChip(
                    icon: "calendar.badge.clock",
                    text: "Season \(currentSeasonNumber) · \(daysUntilReset)d left",
                    color: Theme.purple
                )
                // Bucket chip - NTRP for adults, tier for juniors. Adults
                // never carry a junior tier so the adult branch wins on
                // any profile with ntrp set.
                if let n = profile.ntrp {
                    HomeInfoChip(
                        icon: "figure.tennis",
                        text: "NTRP \(NTRP.label(for: n))",
                        color: Theme.purple
                    )
                        .lineLimit(1)
                } else if tier > 0 {
                    HomeInfoChip(
                        icon: TierMeta.icon(for: tier),
                        text: TierMeta.name(for: tier),   // 2026-05-18: ball-color name, not raw tier
                        color: tierColor
                    )
                        .lineLimit(1)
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
                        Text("Ladder #\(pos)")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.sub)
                    }
                    Spacer()
                }
            }

            Rectangle()
                .fill(Theme.gold.opacity(0.5))
                .frame(height: 1)

            // Season label
            Text("Season \(currentSeasonNumber) Ladder Record")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .textCase(.uppercase)
                .tracking(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Stats row - wins, losses, ladder rank only. No streak (per CLAUDE.md).
            HStack(spacing: 0) {
                HomeStatColumn(value: "\(wins)",   label: "WINS",   accent: Theme.sage)
                HomeGoldDivider()
                HomeStatColumn(value: "\(losses)", label: "LOSSES", accent: Theme.terracotta)
                HomeGoldDivider()
                HomeStatColumn(value: ladderPosition.map { ordinal($0) } ?? "--", label: "RANK", accent: Theme.purple)
            }
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            // Tier-colored border only - no fill wash. Enough to carry "this is
            // your tier" without tinting the whole card.
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(tierColor.opacity(0.55), lineWidth: 1.25)
        )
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

    /// Only ranked, non-casual matches played in the current season - used
    /// to compute the season W/L tile. Self-logged casual matches are
    /// off-record and excluded explicitly (they're also `is_ranked = false`
    /// by insertion convention, but we double-belt-it here).
    private var seasonRankedMatches: [Match] {
        matches.filter { match in
            !match.isSelfLogged
            && match.is_ranked != false
            && (match.played_at ?? match.created_at ?? .distantPast) >= seasonStartDate
        }
    }

    /// Recent completed match results for the home feed. Includes BOTH
    /// real ranked matches AND self-logged casual matches so the user
    /// can see their full activity. The row UI distinguishes casuals
    /// with a "Casual" pill (no rank delta).
    private var recentRankedResults: [Match] {
        matches
            .filter { match in
                let inSeason = (match.played_at ?? match.created_at ?? .distantPast) >= seasonStartDate
                let included = match.isSelfLogged || (match.is_ranked != false)
                return inSeason && included
            }
            .sorted { ($0.played_at ?? .distantPast) > ($1.played_at ?? .distantPast) }
            .prefix(5)
            .map { $0 }
    }

    private var wins: Int {
        guard let uid = auth.userId else { return 0 }
        return seasonRankedMatches.filter { $0.winner == uid }.count
    }

    /// Losses count: same strict filter as `wins`. Avoids the
    /// `winner != uid` trap that would also pick up self-logged losses
    /// (winner is NULL there).
    private var losses: Int {
        guard let uid = auth.userId else { return 0 }
        return seasonRankedMatches.filter { m in
            m.winner != nil && m.winner != uid
        }.count
    }


    private func matchOpponentName(for match: Match) -> String {
        guard let uid = auth.userId else { return "Player" }
        // Self-logged matches store opponent as free text - they don't
        // have a real Volee account on the other side, so the cache maps
        // are irrelevant.
        if match.isSelfLogged {
            return match.opponent_name?.isEmpty == false ? match.opponent_name! : "Friendly"
        }
        guard let oppId = (match.p1 == uid ? match.p2 : match.p1) else { return "Player" }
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

    /// Action-item subtitle formatter - delegates to VoleeDate so action
    /// rows match the rest of the app ("Today at 3:00 PM" / "Mon, Apr 29
    /// at 3:00 PM"; never includes year).
    private func formatted(_ date: Date) -> String {
        VoleeDate.dayAndTime(date)
    }


    // MARK: - Challenge Actions

    private func accept(_ challenge: Challenge) async {
        guard let uid = auth.userId else { return }
        if !(await Subscription.isActive(forUserId: uid)) {
            loadError = Subscription.expiredBody
            return
        }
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
        guard let uid = auth.userId else { return }
        do {
            try await challengeRepo.cancelChallenge(id: challenge.id, cancelledBy: uid)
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
            await loadData()
        } catch { loadError = error.localizedDescription }
    }

    /// Dismiss a cancellation notice - mark as declined so it leaves the action items.
    /// Uses update (not delete) to avoid RLS issues on rows the user doesn't own.
    private func dismissCancelled(_ challenge: Challenge) async {
        // Clear any leftover notifications for this cancelled challenge
        let ids = [
            "reminder_day_\(challenge.id.uuidString)",
            "reminder_morning_\(challenge.id.uuidString)",
            "reminder_hours_\(challenge.id.uuidString)",
            "match_reminder_\(challenge.id)",
            "score_reminder_\(challenge.id.uuidString)"
        ]
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
        do {
            try await challengeRepo.declineChallenge(id: challenge.id)
            await loadData()
        } catch {
            // Fallback: try hard-delete if decline also fails
            do {
                try await challengeRepo.deleteChallenge(id: challenge.id)
                await loadData()
            } catch {
                loadError = error.localizedDescription
            }
        }
    }

    private func acceptCounter(_ challenge: Challenge) async {
        guard let date = challenge.counter_offer_date,
              let uid = auth.userId else { return }
        if !(await Subscription.isActive(forUserId: uid)) {
            loadError = Subscription.expiredBody
            return
        }
        do {
            try await challengeRepo.acceptCounterOffer(id: challenge.id, counterDate: date)
            await loadData()
        } catch { loadError = error.localizedDescription }
    }

    // MARK: - Data Loading

    private func acceptOpen(_ challenge: Challenge) async {
        guard let uid = auth.userId else { return }
        if !(await Subscription.isActive(forUserId: uid)) {
            loadError = Subscription.expiredBody
            return
        }
        do {
            try await challengeRepo.acceptOpenChallenge(id: challenge.id, acceptingUser: uid)
            loadError = nil
            await loadData()
        } catch { loadError = error.localizedDescription }
    }

    // Range-open-challenge accept now happens inside PickAcceptTimeSheet
    // directly - the sheet calls the repository and reports success/failure
    // via its onCompleted callback (see `.sheet(item: $pickTimeTarget)`).

    /// Refresh data silently (no loading spinner) - used by the background poll.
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

    /// Open challenges to surface in the home screen's "Nearby" section.
    /// Four filters layered:
    ///   1. Not mine.
    ///   2. End time > 1h from now - sub-hour windows are unlikely to
    ///      actually get a match arranged and clutter the home screen.
    ///   3. Same bracket as me (Tara hard rule, see CLAUDE.md). Posters
    ///      whose bracket hasn't been resolved yet are hidden rather than
    ///      shown - fail closed on the safety rule.
    ///   4. Same city as me. Source priority: `challenge.city` →
    ///      `location_name` (parsed via LadderView.normalizeCity) →
    ///      poster's home city. If none resolves OR I have no city set,
    ///      hide rather than mislabel as nearby.
    /// Extracted from the body to keep the SwiftUI ViewBuilder type-checker
    /// happy - inline it and the body stops compiling in reasonable time.
    private func nearbyOpenChallenges() -> [Challenge] {
        let oneHourFromNow = Date().addingTimeInterval(3600)
        let myCityNorm = LadderView.normalizeCity(profile?.city ?? "").lowercased()
        guard !myCityNorm.isEmpty else { return [] }
        let myAdult = profile?.isAdult ?? false
        return openChallenges.filter { c in
            if c.from_user == auth.userId { return false }
            if let endTime = c.scheduled_for_end ?? c.scheduled_for,
               endTime < oneHourFromNow { return false }
            // Bracket gate - fail closed if poster's bracket isn't cached
            // yet (rare race; resolves on the next loadData).
            guard let theirAdult = posterIsAdult[c.from_user],
                  theirAdult == myAdult else { return false }
            let cityNorm: String
            if let cc = c.city, !cc.isEmpty {
                cityNorm = LadderView.normalizeCity(cc).lowercased()
            } else if let loc = c.location_name, !loc.isEmpty {
                cityNorm = LadderView.normalizeCity(loc).lowercased()
            } else if let pc = posterCities[c.from_user], !pc.isEmpty {
                cityNorm = LadderView.normalizeCity(pc).lowercased()
            } else {
                return false
            }
            return cityNorm == myCityNorm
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
            // Bucket + gender specific rank. Adults filter by ntrp (which
            // implicitly excludes juniors since juniors have ntrp NULL);
            // juniors filter by tier as before.
            let myCity = p?.city ?? ""
            let myTier = p?.tier
            let myNTRP = p?.ntrp
            let myGender = p?.gender
            // Bucket match: adults filter by ntrp (which excludes juniors,
            // who have ntrp NULL); juniors filter by tier.
            let bucketMatches: (Profile) -> Bool = { player in
                if let n = myNTRP {
                    // 5.0+ ceiling: anyone ≥5.0 lives in the same bucket.
                    return (player.ntrp).map { NTRP.sameBucket($0, n) } ?? false
                }
                if let t = myTier { return player.tier == t }
                return true
            }
            let tierRanked = ranked
                .filter {
                    ($0.city ?? "").lowercased() == myCity.lowercased() && !myCity.isEmpty
                    && (myGender == nil || ($0.gender ?? "") == (myGender ?? ""))
                    && bucketMatches($0)
                }
                .ladderSorted()
            let pos = tierRanked.firstIndex(where: { $0.id == uid }).map { $0 + 1 }

            // Batch-load opponent names for challenges + matches in one query
            let directIds = Set(c.compactMap { ch -> UUID? in
                ch.from_user == uid ? ch.to_user : ch.from_user
            })
            let openIds = Set(oc.map { $0.from_user })
            // p2 is now optional (self-logged casual matches have a free-text
            // opponent and a NULL p2). compactMap drops the nils so we don't
            // try to fetch a profile for a non-existent opponent.
            let matchOppIds = Set(m.compactMap { m -> UUID? in
                m.p1 == uid ? m.p2 : m.p1
            })
            let allNeededIds = directIds.union(openIds).union(matchOppIds)
                .subtracting(Set(challengeProfiles.keys))
                .subtracting(Set(matchOpponentNames.keys))
            if !allNeededIds.isEmpty {
                let profiles = try await profileRepo.fetchProfiles(ids: Array(allNeededIds))
                for (id, prof) in profiles {
                    if directIds.contains(id) || openIds.contains(id) {
                        challengeProfiles[id] = prof.display_name
                    }
                    // Cache each open-challenge poster's home city + bracket
                    // so the "Nearby" filter can (a) fall back to poster's
                    // city when the post has no location and (b) hard-block
                    // any cross-bracket post per the safety rule.
                    if openIds.contains(id) {
                        if let c = prof.city, !c.isEmpty { posterCities[id] = c }
                        posterIsAdult[id] = prof.isAdult
                    }
                    if matchOppIds.contains(id) {
                        matchOpponentNames[id] = prof.display_name
                    }
                }
            }

            profile = p
            if let url = p?.avatar_url { cachedAvatarUrl = url }
            matches = m
            challenges = c
            // Apply skill-window + bracket filter. Uses `ranked` (already
            // fetched above) to look up poster ratings AND isAdult without
            // an extra DB call. Bracket gate is the Tara hard rule
            // (CLAUDE.md): cross-bracket posts never reach the home feed.
            let posterRatings = Dictionary(uniqueKeysWithValues: ranked.map { ($0.id, $0.rating) })
            let posterAdults  = Dictionary(uniqueKeysWithValues: ranked.map { ($0.id, $0.isAdult) })
            openChallenges = ChallengeRepository.visibleOpenChallenges(
                oc,
                viewerId: uid,
                viewerRating: p?.rating ?? 0,
                posterRatings: posterRatings,
                viewerIsAdult: p?.isAdult,
                posterIsAdult: posterAdults
            )
            ladderPosition = pos
            loadError = nil
        } catch {
            loadError = error.localizedDescription
            #if DEBUG
            print("HomeView load error: \(error)")
            #endif
        }
        loading = false

        // Doubles rides after, never on, the main load — and on the silent
        // 20 s poll only every third time: the chain is ~12 queries, and the
        // change notifications now cover this player's own actions.
        doublesPollTick += 1
        if showSpinner || doublesPollTick % 3 == 1 {
            Task { await loadDoubles(uid) }
        }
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
            .buttonStyle(.haptic)
        }
        .padding(10)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(color.opacity(0.2), lineWidth: 1)
        )
    }
}

// MARK: - Action Required Row Label (for NavigationLink)

private struct ActionRequiredRowLabel: View {
    let icon: String
    let color: Color
    let title: String
    let subtitle: String
    let actionLabel: String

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

            Text(actionLabel)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(color)
                .clipShape(Capsule())
        }
        .padding(10)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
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
        // Self-logged casual matches have no rank delta - they don't
        // touch the ladder. Bail early so the pill doesn't render at all
        // and the row reads cleanly as "off-record."
        if match.isSelfLogged { return nil }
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
                .foregroundStyle(isWin ? Theme.sage : Theme.terracotta)
                .frame(width: 28, height: 28)
                .background((isWin ? Theme.sage : Theme.terracotta).opacity(0.12))
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("vs \(opponentName)")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    // Casual-match indicator. Pinned next to opponent so
                    // the user can tell at a glance the row is off-record
                    // without having to look for a missing rank delta.
                    if match.isSelfLogged {
                        Text("FRIENDLY")
                            .font(.system(size: 9, weight: .heavy))
                            .tracking(0.6)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.gold)
                            .clipShape(Capsule())
                    }
                }

                HStack(spacing: 6) {
                    if let score = match.score, !score.isEmpty {
                        Text(score)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.sub)
                    }
                    if let date = match.played_at {
                        Text(VoleeDate.day(date))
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
                    // Ladder emoji - `Image(systemName: "ladder")` rendered
                    // as missing on every iOS we ship to (no SF Symbol with
                    // that name), which is why the pill looked like just an
                    // arrow. The 🪜 emoji ships in iOS 14.5+ and renders
                    // crisp at this size.
                    Text("🪜")
                        .font(.system(size: 11))
                    if changed {
                        Image(systemName: improved ? "arrow.up" : "arrow.down")
                            .font(.system(size: 10, weight: .bold))
                    }
                    Text(ordinal(rc.before) + " → " + ordinal(rc.after))
                        .font(.system(size: 11, weight: .semibold))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .foregroundStyle(improved ? Theme.sage : changed ? Theme.terracotta : Theme.sub)
                .background((improved ? Theme.sage : changed ? Theme.terracotta : Theme.sub).opacity(0.12))
                .clipShape(Capsule())
            }
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
        )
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
    /// Tara 2026-05-22: called when the user disputes the proposed
    /// score. Parent should present ReportMatchView so the disputer
    /// can submit THEIR version of the score; that counter-proposal
    /// then goes to the original proposer as a new score_pending.
    var onDispute: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var notificationManager: InAppNotificationManager

    @State private var isConfirming = false
    @State private var isDisputing = false
    @State private var error: String?
    // Once true, the sheet swaps to the "Match Confirmed → Add to UTR" success
    // panel with the rating explainer. Set after confirm() succeeds.
    @State private var didConfirm = false

    private var proposerName: String { opponentName }
    private var proposedScore: String { challenge.proposed_score ?? "-" }
    private var proposedWinnerIsMe: Bool {
        guard let uid = myUserId, let winner = challenge.proposed_winner else { return false }
        return winner == uid
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: didConfirm ? "Match Confirmed" : "Score Review",
                    leading: { VoleeBackButton { dismiss() } }
                )
                ZStack {
                    Theme.bgGradient.ignoresSafeArea()
                    if didConfirm {
                        MatchConfirmedPanel(
                            score: proposedScore,
                            opponentName: opponentName,
                            iWon: proposedWinnerIsMe,
                            format: challenge.matchFormatEnum,
                            // Tara 2026-05-22 (round 2): panel was
                            // flashing away before the user could
                            // press Done. Root cause: confirm() was
                            // calling parent.onDone() right after
                            // didConfirm=true, which kicked off a
                            // loadData refresh that re-rendered the
                            // parent and racey-dismissed the sheet.
                            // Now: confirm() only flips didConfirm;
                            // the parent refresh + dismiss both fire
                            // here when the user taps Done.
                            onDone: {
                                onDone()
                                dismiss()
                            }
                        )
                    } else {
                        reviewContent
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    // Pre-confirmation review of the opponent's proposed score. The big
    // success state replaces this once the user taps Confirm.
    @ViewBuilder
    private var reviewContent: some View {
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
                        .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
                )

                // Winner display
                HStack(spacing: 8) {
                    Image(systemName: proposedWinnerIsMe ? "trophy.fill" : "xmark.circle")
                        .foregroundStyle(proposedWinnerIsMe ? Theme.ochre : Theme.terracotta)
                    Text(proposedWinnerIsMe ? "Proposed winner: You" : "Proposed winner: \(opponentName)")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(12)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
            }
            .padding(.horizontal, 20)

            if let err = error {
                Text(err)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }

            // 24-hour auto-accept warning. Loud on purpose - a player
            // who ignores this loses their chance to dispute.
            HStack(spacing: 10) {
                Image(systemName: "clock.badge.exclamationmark")
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.gold)
                Text("Auto-accepts in 24 hours if you don't respond.")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Spacer()
            }
            .padding(12)
            .background(Theme.gold.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1))
            .padding(.horizontal, 20)

            VStack(spacing: 12) {
                // Confirm button - solid sage (positive CTA)
                Button {
                    Task { await confirm() }
                } label: {
                    HStack {
                        if isConfirming {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "checkmark.circle.fill")
                            Text("Confirm Score")
                        }
                    }
                }
                .buttonStyle(.voleePrimary(.positive))
                .disabled(isConfirming || isDisputing)
                .opacity((isConfirming || isDisputing) ? 0.6 : 1.0)

                // Dispute button - tinted warning (ochre, matches pending/re-enter feel)
                Button {
                    Task { await dispute() }
                } label: {
                    HStack {
                        if isDisputing {
                            ProgressView().tint(Theme.ochre)
                        } else {
                            Image(systemName: "exclamationmark.triangle")
                            Text("Dispute Score")
                        }
                    }
                }
                .buttonStyle(.voleeTinted(.warning))
                .disabled(isConfirming || isDisputing)
                .opacity((isConfirming || isDisputing) ? 0.6 : 1.0)

                Text("Confirm to lock in the score. Dispute to submit your version — \(opponentName) will then confirm or dispute that.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 20)

            Spacer()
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

            // Push notify the proposer that their score was confirmed
            if let proposedBy = challenge.proposed_by {
                try? await supabase.functions
                    .invoke("send-push", options: .init(body: [
                        "recipientUserId": proposedBy.uuidString,
                        "title": "Score Confirmed!",
                        "body": "Your match score was confirmed: \(score)"
                    ] as [String: String]))
            }

            // After RPC completes, check if our rating/tier changed and
            // notify. Gated on `tier != nil` so this ONLY runs for
            // juniors - adults use NTRP (tier is nil) and would
            // otherwise hit `?? 1` and silently get a fake "promoted
            // to Green" notification. Tara 2026-05-16.
            //
            // 2026-05-18: tier display collapsed from 6 names to 3 ball
            // colors. The promotion notification now fires ONLY when the
            // visible color bucket changes (T1->T2 is invisible to the
            // user and shouldn't produce "you've advanced to Orange").
            // The internal tier is still updated either way so ladder
            // segmentation stays correct.
            if let uid = myUserId,
               let updatedProfile = try? await profileRepo.fetchMyProfile(userId: uid),
               let currentTier = updatedProfile.tier {
                let computedTier = ProfileRepository.tierFromRating(updatedProfile.rating)
                if computedTier != currentTier {
                    try? await profileRepo.updateTier(userId: uid, tier: computedTier)
                    let oldColor = ProfileRepository.tierName(for: currentTier)
                    let newColor = ProfileRepository.tierName(for: computedTier)
                    if computedTier > currentTier && oldColor != newColor {
                        notificationManager.notifyTierPromotion(newTierName: newColor)
                    }
                }
            }

            // Swap to the success panel and STAY there until the user
            // taps Done. Tara 2026-05-22 (round 2): the earlier fix
            // moved onDone() AFTER didConfirm but the parent refresh
            // still raced the sheet. Now onDone() is wired to the
            // panel's Done button — confirm() only flips the swap.
            withAnimation(.easeOut(duration: 0.25)) { didConfirm = true }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func dispute() async {
        isDisputing = true
        defer { isDisputing = false }
        do {
            // Clears the prior proposal + marks score_disputed_at so
            // both players see the dispute pill until a new score is
            // proposed.
            try await challengeRepo.disputeScore(challengeId: challenge.id)
            notificationManager.notifyScoreDisputed()

            // Tara 2026-05-22 (round 2): push-notify the original
            // proposer so the match never silently vanishes from their
            // dashboard. They'll see the dispute pill on the card and
            // know the disputer is about to submit their version.
            if let proposedBy = challenge.proposed_by {
                try? await supabase.functions
                    .invoke("send-push", options: .init(body: [
                        "recipientUserId": proposedBy.uuidString,
                        "title": "Score Disputed",
                        "body": "\(opponentName) disputed your score. They'll submit their version."
                    ] as [String: String]))
            }

            // Tara 2026-05-22: the disputer needs an immediate path to
            // enter THEIR version of the score. We dismiss this sheet,
            // signal the parent, and let the parent present
            // ReportMatchView. Without this, the disputed match
            // appeared to "vanish" — it was just buried in the
            // accepted-matches list with no clear CTA.
            onDispute?()
            onDone()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Match Confirmed Panel
//
// Shown inside ScoreConfirmationSheet after the user taps Confirm.
//
// Tara 2026-05-22 launch fix: stripped the "Add to UTR" external CTA
// and the "How Ratings Work" explainer. For adult matches Tara
// specifically wants the screen to just say "Match Confirmed, you beat
// X 6-4, 6-2 Best of 3" with nothing else. We extend that to junior
// matches too — the explainer was generic and the external UTR link
// also raised an App Review question about driving traffic to a
// competitor. If we want a junior-specific rating explainer back, add
// it conditionally in v1.1 keyed off Profile.isAdult.

private struct MatchConfirmedPanel: View {
    let score: String
    let opponentName: String
    let iWon: Bool
    let format: MatchFormat?
    let onDone: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {

                // Headline
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 52))
                        .foregroundStyle(Theme.sage)
                    Text("Match Confirmed")
                        .font(.title2.bold())
                        .foregroundStyle(Theme.text)
                    Text(iWon ? "You beat \(opponentName)" : "Loss to \(opponentName)")
                        .font(.subheadline)
                        .foregroundStyle(Theme.sub)
                }
                .padding(.top, 16)

                // Score + format recap
                VStack(spacing: 6) {
                    Text(score)
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(Theme.text)
                    if let format {
                        Text(format.shortName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .textCase(.uppercase)
                            .tracking(1)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(18)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
                )
                .padding(.horizontal, 20)

                // Done - closes the sheet. Home has already refreshed in the
                // background by the time we get here.
                Button("Done", action: onDone)
                    .buttonStyle(.voleeTinted(.neutral))
                    .padding(.horizontal, 20)

                Spacer(minLength: 12)
            }
        }
    }

    // (explainerRow helper + UTR link removed 2026-05-22 — see file comment.)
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
    /// Optional accent for the big number. Nil falls back to Theme.text.
    var accent: Color? = nil

    var body: some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(accent ?? Theme.text)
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
            .fill(Theme.gold.opacity(0.5))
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

    /// Prefers a specific venue name, falls back to city, else nil.
    private var locationLabel: String? {
        if let name = challenge.location_name, !name.isEmpty { return name }
        if let city = challenge.city, !city.isEmpty { return city }
        return nil
    }

    /// "Fast4 vs. John D." or just "vs. John D." if no format set.
    private var titleLabel: String {
        if let format = challenge.matchFormatEnum {
            return "\(format.shortName) vs. \(opponentName)"
        }
        return "vs. \(opponentName)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                // Line 1 - "<Format> vs. <Opponent>"
                Text(titleLabel)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)

                Spacer()

                HomeStatusBadge(challenge: challenge)
            }

            // Line 2 - Location (venue or city; "No location set" if neither)
            HStack(spacing: 6) {
                Image(systemName: "mappin.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(locationLabel == nil ? Theme.sub.opacity(0.5) : Theme.purple)
                if let loc = locationLabel {
                    Text(loc)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.sub)
                        .lineLimit(1)
                } else {
                    Text("No location set")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.sub.opacity(0.6))
                        .italic()
                }
            }

            // Line 3 - Date, then "in X hours/minutes" (only for future accepted matches)
            if let date = challenge.scheduled_for {
                HStack(spacing: 6) {
                    Image(systemName: "calendar")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.purple)
                    Text(VoleeDate.dayAndTime(date))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.sub)
                    if challenge.isAccepted && date > Date() {
                        Text("·")
                            .foregroundStyle(Theme.sub.opacity(0.6))
                        Text(relativeTime(to: date))
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Theme.purple)
                    }
                }
            }

            if let message = challenge.message, !message.isEmpty {
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text.opacity(0.8))
                    .lineLimit(2)
            }

            // Counter offer info
            if challenge.isCounterOffered, let counterDate = challenge.counter_offer_date {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.gold)
                    Text("Updated:")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.gold)
                    Text(VoleeDate.day(counterDate))
                    Text("at")
                    Text(counterDate, style: .time)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.sub)
                .padding(8)
                .background(Theme.gold.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            // Respond button for received pending challenges.
            // Tara 2026-05-22: hit-testing disabled so taps fall through
            // to the parent NavigationLink → ChallengeDetailView, which
            // already has Respond + Message buttons at the bottom.
            // Both surfaces (row and button) now route to the same
            // destination.
            if isReceived && challenge.isPending, onRespond != nil {
                Button("Respond") {}
                    .buttonStyle(.voleePrimary)
                    .allowsHitTesting(false)
            }
        }
        .padding(14)
        .voleeCard()
    }

    private func relativeTime(to date: Date) -> String {
        let now = Date()
        let seconds = date.timeIntervalSince(now)
        guard seconds > 0 else { return "now" }

        let minutes = Int(seconds) / 60
        let hours = minutes / 60
        let days = hours / 24

        if days > 0 {
            return days == 1 ? "in 1 day" : "in \(days) days"
        } else if hours > 0 {
            return hours == 1 ? "in 1 hour" : "in \(hours) hours"
        } else {
            return minutes <= 1 ? "in 1 min" : "in \(minutes) min"
        }
    }
}

// MARK: - Home Status Badge

private struct HomeStatusBadge: View {
    let challenge: Challenge

    var body: some View {
        Text(statusLabel)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(foregroundColor)
            .background(backgroundColor)
            .clipShape(Capsule())
    }

    /// Disputed beats the underlying status - both players see "Score Disputed"
    /// until someone proposes a fresh score (which clears score_disputed_at).
    private var statusLabel: String {
        if challenge.isScoreDisputed { return "Score Disputed" }
        switch challenge.status {
        case "counter_offered": return "Counter"
        case "score_pending":   return "Score Pending"
        default: return challenge.status.capitalized
        }
    }

    private var pillColor: Color {
        challenge.isScoreDisputed ? Theme.terracotta : Theme.statusColor(for: challenge.status)
    }
    private var foregroundColor: Color { pillColor }
    private var backgroundColor: Color { pillColor.opacity(0.14) }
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
                        Text(VoleeDate.day(date))
                        // Range form: "10:00 AM – 2:00 PM". Single point: "at 10:00 AM".
                        if let endDate = challenge.scheduled_for_end {
                            Text(date, style: .time)
                            Text("–")
                            Text(endDate, style: .time)
                        } else {
                            Text("at")
                            Text(date, style: .time)
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.sub.opacity(0.8))
                    // Force the row to fit - shrink slightly before truncating
                    // so a "Sat Apr 27, 10:00 AM – 2:00 PM" range never pushes
                    // past the right edge into the Accept button.
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                }
            }

            Spacer()

            // "Details" instead of "Accept" - tapping opens the open
                // challenge respond sheet where the user reviews the post
                // and then commits via "Select Match Time". Accept here
                // was misleading; you don't actually accept until the
                // pick-time step.
            Button(action: onAccept) {
                Text("Details")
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
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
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
        // Uppercased in the string, not via .textCase, so the accessibility
        // label (what VoiceOver reads and the UI tests match) is the same
        // text the eye sees.
        Text(title.uppercased())
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.sub)
            .tracking(1.2)
            .padding(.top, 6)
    }
}
