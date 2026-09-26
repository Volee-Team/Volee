//
//  MainView.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI
import Combine

struct MainView: View {
    /// How often the recipient-side badge/notification poll runs. See the
    /// `.task` loop below for why this is 10s and not 30s.
    static let badgePollSeconds: Int = 10

    @ObservedObject var auth: AuthViewModel
    @EnvironmentObject private var blockManager: BlockManager
    @State private var hasSeenTutorial = true  // default true to prevent flash
    @AppStorage("requestedTab") private var requestedTab: Int = -1
    @State private var selectedTab = 0
    @State private var pendingBadgeCount = 0
    @State private var unreadMessageCount = 0
    @State private var friendRequestCount = 0
    @State private var previousUnreadCount = 0
    @State private var previousPendingCount = -1
    @State private var previousAcceptedCount = -1
    @State private var previousAcceptedFriendsCount = -1
    @State private var previousScoreConfirmedCount = -1
    @State private var playerDisplayName = ""
    /// Cached profile fields. Previously used to filter open challenges
    /// in refreshBadges() for the bottom-tab Challenges badge, but the
    /// open-challenge contribution was removed 2026-05-13 (the bottom
    /// badge now counts actionable items only - see refreshBadges). The
    /// state stays cached because `myIsAdult` is still used for the
    /// tutorial bracket selection in the fullScreenCover below.
    @State private var myRating: Int? = nil
    @State private var myIsAdult: Bool? = nil
    @State private var myPollsDoubles = false
    // Per-challenge ID diffs. We track sets (not just counts) so we can fire a
    // banner the moment a NEW challenge arrives or a score I proposed gets
    // disputed by the opponent - without firing on the very first poll after
    // sign-in (hasInitializedDiffs gate).
    @State private var previousIncomingPendingIds: Set<UUID> = []
    @State private var previousMyProposalAwaitingIds: Set<UUID> = []
    /// IDs of challenges I sent that were still pending on the previous
    /// poll. If any drop into `declined` status on the next poll, that's
    /// "my challenge got declined" → notification.
    @State private var previousMyOutgoingPendingIds: Set<UUID> = []
    /// IDs of challenges where I posted the counter offer. If any flip to
    /// `accepted` (counter accepted) or `declined` (counter declined) on
    /// the next poll, fire the corresponding notification.
    @State private var previousMyCounterOfferIds: Set<UUID> = []
    /// IDs of challenges currently in counter_offered state where the
    /// counter was sent by SOMEONE ELSE (i.e. a counter waiting on me).
    /// Used to detect newly-arrived counters per-challenge.
    @State private var previousIncomingCounterIds: Set<UUID> = []
    /// Score-pending challenges where the OTHER player proposed a
    /// score - i.e. I need to confirm or dispute. Tracked across
    /// polls so a newly-arrived one fires a banner + push (Tara
    /// 2026-05-19 bug report: "someone enters a score, the other
    /// person doesnt get a push notification to confirm").
    @State private var previousScoreToConfirmIds: Set<UUID> = []
    @State private var hasInitializedDiffs = false

    @StateObject private var notificationManager = InAppNotificationManager.shared

    private let challengeRepo = ChallengeRepository()
    private let messageRepo = MessageRepository()
    private let profileRepo = ProfileRepository()
    private let familyRepo = FamilyRepository()
    private let friendshipRepo = FriendshipRepository()
    private let doublesRepo = DoublesRepository()
    /// Doubles notifications already bannered. The server keeps read state,
    /// but a poll can land before the mark-read round-trip completes and the
    /// same row would banner twice.
    @State private var banneredDoublesNotificationIds: Set<UUID> = []
    @State private var transferPending: FamilyTransferPending?
    /// A junior whose season ended after they turned 18 picks an NTRP level
    /// before anything else (2026_09_25_junior_to_adult_at_season_end.sql).
    @State private var adultTransitionDue = false

    // Per-tab reset tokens. When the user switches AWAY from a tab, that tab's
    // token is bumped. The next time the user returns, SwiftUI sees a new .id
    // and rebuilds the tab from scratch - fresh NavigationStack, empty filters,
    // back at the tab's default landing state. This is the "reset on return"
    // behavior the user asked for.
    @State private var tabResetTokens: [Int: Int] = [0: 0, 1: 0, 2: 0, 3: 0]

    var body: some View {
        // Hide iOS 26's Liquid Glass tab bar entirely and inject a custom
        // bordered cream bar via .safeAreaInset so content respects its height.
        // Each tab content hides the system tab bar with .toolbar(.hidden, ...).
        TabView(selection: $selectedTab) {
            HomeView(auth: auth)
                .toolbar(.hidden, for: .tabBar)
                .tag(0)
                .id(tabResetTokens[0] ?? 0)

            LadderView(auth: auth)
                .toolbar(.hidden, for: .tabBar)
                .tag(1)
                .id(tabResetTokens[1] ?? 0)

            ChallengesView(auth: auth)
                .toolbar(.hidden, for: .tabBar)
                .tag(2)
                .id(tabResetTokens[2] ?? 0)

            SocialView(auth: auth)
                .toolbar(.hidden, for: .tabBar)
                .tag(3)
                .id(tabResetTokens[3] ?? 0)
        }
        .tint(Theme.purple)
        .onChange(of: selectedTab) { oldTab, newTab in
            // When the user leaves a tab, bump its reset token so the next
            // visit starts from the tab's default state (no pushed views,
            // no active filters, back on the main screen).
            guard oldTab != newTab else { return }
            tabResetTokens[oldTab, default: 0] += 1
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VoleeTabBar(
                selection: $selectedTab,
                challengesBadge: pendingBadgeCount,
                socialBadge: unreadMessageCount + friendRequestCount
            )
        }
        .sensoryFeedback(.selection, trigger: selectedTab)
        .environmentObject(notificationManager)
        .notificationBannerOverlay()
        .onAppear {
            if let uid = auth.userId {
                // Tutorial gating is INTENTIONALLY deferred until we've
                // loaded the profile - otherwise a managing parent sees
                // the tutorial cover flash for ~200ms between the
                // synchronous UserDefaults read (returns false for a
                // brand-new account) and the async profile fetch
                // confirming is_managing_parent=true (Tara 2026-05-17 bug
                // report). hasSeenTutorial defaults to `true` (line 14)
                // so we never flash; we only flip it to false BELOW,
                // after we know the user isn't managing.
                //
                // We also do NOT pre-mark the tutorial as seen here. An
                // earlier version did "to prevent re-showing on crash
                // during tutorial," but that race-condition'd the family
                // signup flow: ContentView routes briefly to MainView
                // between hasProfile=true and finalizingFamily=true, so
                // .onAppear fired and pre-set the flag, then the cover
                // never got a chance to present before MainView was
                // unmounted by the "Setting up your family..." screen.
                // The fullScreenCover's `set` callback (below) writes the
                // flag when the user actually dismisses the tutorial.
                Task { await loadProfileAndGateTutorial(uid: uid) }
                Task { await blockManager.load(userId: uid) }
            }
            Task { await refreshBadges() }
            // Drain any deep-link buffered by AppDelegate during a cold
            // launch (notification tap from a killed app). The
            // .deepLinkRoute publisher only fires for live taps; cold
            // launches arrive before MainView's onReceive is wired.
            consumePendingDeepLink()
        }
        .task(id: auth.userId) {
            // Defect 03b: a member signing in with the email their family
            // manager gave them is shown "this account is yours now" first.
            transferPending = try? await FamilyTransferRepository().pending()
            // The transfer screen asks for NTRP itself when it's due.
            if transferPending == nil {
                adultTransitionDue = (try? await AdultTransitionRepository().status())?.due ?? false
            }
        }
        .fullScreenCover(item: $transferPending) { pending in
            FamilyTransferAcceptView(pending: pending) {
                transferPending = nil
                NotificationCenter.default.post(name: .challengesChanged, object: nil)
            }
        }
        .fullScreenCover(isPresented: $adultTransitionDue) {
            AdultTransitionView {
                adultTransitionDue = false
                if let uid = auth.userId { Task { await loadProfileAndGateTutorial(uid: uid) } }
                NotificationCenter.default.post(name: .challengesChanged, object: nil)
            }
            .interactiveDismissDisabled()
        }
        .task(id: auth.userId) {
            // A code typed at sign-up is claimed here, on the first launch
            // that has a profile (MainView only renders once one exists).
            if let uid = auth.userId { await InviteRepository().claimPendingIfAny(userId: uid) }
        }
        .onChange(of: auth.userId) { _, uid in
            // Mirror the .onAppear rule: defer the hasSeenTutorial flip
            // until profile load confirms non-managing, otherwise a
            // family-picker switch into a managing-parent tile briefly
            // shows the tutorial cover. Default stays `true` between
            // sign-ins so we never flash.
            guard let uid else { return }
            Task { await loadProfileAndGateTutorial(uid: uid) }
            Task { await blockManager.load(userId: uid) }
        }
        .onChange(of: requestedTab) { _, t in
            if t >= 0 {
                withAnimation { selectedTab = t }
                requestedTab = -1
            }
        }
        .fullScreenCover(isPresented: Binding(
            get: { !hasSeenTutorial },
            set: { newValue in
                if !newValue {
                    hasSeenTutorial = true
                    if let uid = auth.userId {
                        UserDefaults.standard.set(true, forKey: "hasSeenTutorial_\(uid.uuidString)")
                    }
                }
            }
        )) {
            TutorialView(isPresented: Binding(
                get: { !hasSeenTutorial },
                set: { newValue in
                    if !newValue {
                        hasSeenTutorial = true
                        if let uid = auth.userId {
                            UserDefaults.standard.set(true, forKey: "hasSeenTutorial_\(uid.uuidString)")
                        }
                    }
                }
            ),
            playerName: playerDisplayName,
            // Drops TutorialRatingPage (the orange/green/yellow tier
            // list) for adult users - that page is for the junior
            // ladder. Tara 2026-05-12.
            isAdult: myIsAdult ?? false)
        }
        .task {
            while !Task.isCancelled {
                await refreshBadges()
                // Recipient-side notifications (incoming challenge / score /
                // DM) have NO local trigger — the sender's device refreshes
                // instantly via .challengesChanged, but the recipient only
                // learns of a new row when this poll runs. 30s made it feel
                // like "only the sender gets notified" (tester report
                // 2026-06-20). 10s closes that gap. For a beta the extra read
                // load is negligible; if this app scales, replace the poll
                // with Supabase Realtime (subscribe → call refreshBadges()).
                try? await Task.sleep(for: .seconds(Self.badgePollSeconds))
            }
        }
        // Also refresh immediately when app comes back to foreground
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            Task { await refreshBadges() }
        }
        // Refresh badges immediately when messages are marked as read
        .onReceive(NotificationCenter.default.publisher(for: .messagesRead)) { _ in
            Task { await refreshBadges() }
        }
        // Refresh badges immediately on any challenge mutation (accept, decline,
        // counter, score propose, etc.) so the bottom badge reflects state without
        // waiting for the 30s poll.
        .onReceive(NotificationCenter.default.publisher(for: .challengesChanged)) { _ in
            Task { await refreshBadges() }
        }
        // Notification-tap routing. AppDelegate posts .deepLinkRoute with a
        // `type` string when the user taps a system notification (push or
        // local). Map the type to a tab so the user lands where the
        // notification originated instead of wherever they last left the
        // app.
        .onReceive(NotificationCenter.default.publisher(for: .deepLinkRoute)) { note in
            guard let type = note.userInfo?["type"] as? String else { return }
            let target: Int? = {
                switch type {
                case "challenge", "challenge_accepted", "challenge_cancelled",
                     "counter_offer", "counter_accepted", "challenge_declined",
                     "score_pending", "score_disputed":
                    return 2  // Challenges
                case "friend_request", "friend_accepted", "message":
                    return 3  // Friends/Social
                case "doubles":
                    return 0  // Home — the team card and Action Required
                case "score_confirmed", "rating_update":
                    return 0  // Home - recent results live here
                default:
                    return nil
                }
            }()
            if let target {
                withAnimation { selectedTab = target }
                // Force the destination tab to rebuild so it lands on its
                // root view (not whatever sub-screen was open before).
                tabResetTokens[target, default: 0] += 1
                // Sub-route hint for the Social tab so message notifs
                // open ConversationListView and friend_request notifs
                // open the Requests sub-tab - Tara 2026-05-19 bug fix
                // where messages landed on Nearby with "nothing there".
                if target == 3 {
                    let socialTarget: String = {
                        switch type {
                        case "message": return "messages"
                        case "friend_request", "friend_accepted": return "requests"
                        default: return ""
                        }
                    }()
                    if !socialTarget.isEmpty {
                        NotificationCenter.default.post(
                            name: .socialDeepLink,
                            object: nil,
                            userInfo: ["target": socialTarget]
                        )
                    }
                }
                Task { await refreshBadges() }
            }
        }
        // Tap anywhere outside a text field to dismiss keyboard
        .onTapGesture {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                            to: nil, from: nil, for: nil)
        }
    }

    /// Challenges sent TO one of my teams that nobody has answered — the
    /// doubles half of "pending received". Two reads, the second only for
    /// someone actually on a team.
    private func doublesIncomingChallengeCount(uid: UUID) async -> Int {
        guard let memberships = try? await doublesRepo.fetchMyMemberships(userId: uid) else { return 0 }
        let myTeams = Set(memberships.filter { $0.statusEnum == .accepted }.map(\.team_id))
        guard !myTeams.isEmpty,
              let challenges = try? await doublesRepo.fetchChallenges(forTeamIds: Array(myTeams))
        else { return 0 }
        return challenges.filter { myTeams.contains($0.challenged_team_id) && $0.stateEnum == .sent }.count
    }

    /// Loads the profile and decides whether the tutorial cover presents.
    ///
    /// Shared by `.onAppear` and `.onChange(of: auth.userId)`, which held
    /// two copies of this before 2026-08-20 -- the family-member rule below
    /// would have had to be written into both.
    ///
    /// Tutorial gating is INTENTIONALLY deferred until the profile has
    /// loaded. Otherwise a managing parent sees the cover flash for ~200ms
    /// between the synchronous UserDefaults read (false for a brand-new
    /// account) and the async fetch confirming is_managing_parent=true
    /// (Tara 2026-05-17 bug report). `hasSeenTutorial` defaults to `true`
    /// so we never flash; it is only ever flipped to false down here.
    ///
    /// We also do NOT pre-mark the tutorial seen. An earlier version did,
    /// "to prevent re-showing on crash during tutorial", but that raced the
    /// family signup flow: ContentView routes briefly to MainView between
    /// hasProfile=true and finalizingFamily=true, so .onAppear fired and
    /// pre-set the flag, then the cover never got a chance to present
    /// before MainView was unmounted by "Setting up your family...". The
    /// fullScreenCover's `set` callback writes the flag when the user
    /// actually dismisses.
    @MainActor
    private func loadProfileAndGateTutorial(uid: UUID) async {
        guard let profile = try? await profileRepo.fetchMyProfile(userId: uid) else { return }
        playerDisplayName = profile.display_name
        myRating = profile.rating
        myIsAdult = profile.isAdult
        myPollsDoubles = profile.canPlayDoubles

        // Managing parents don't get the tutorial. They have no tennis
        // identity → the ladder/challenge content doesn't apply, and the
        // junior-flavoured tier explainer (TutorialRatingPage) would
        // otherwise show because `myIsAdult` is false for a managing
        // parent (ntrp is nil too).
        if profile.is_managing_parent == true {
            markTutorialSeen(uid)
            return
        }

        // Already dismissed it: nothing else to work out.
        if UserDefaults.standard.bool(forKey: "hasSeenTutorial_\(uid.uuidString)") {
            hasSeenTutorial = true
            return
        }

        // The cover WOULD present, so it's worth one read to find out
        // whether this is somebody's kid. Kat 07/28: drop the tour from
        // the family flow -- a parent who has just built three profiles
        // back to back does not want eight more screens per child, and
        // they have already seen the tour on their own account.
        //
        // Non-owner members only: a playing OWNER is doing their own
        // signup and still gets it. This costs one query at most a couple
        // of times per account, since either branch persists the flag.
        if await isSubordinateFamilyMember(uid: uid) {
            markTutorialSeen(uid)
        } else {
            hasSeenTutorial = false
        }
    }

    /// True when this user is on a family plan but doesn't own it.
    private func isSubordinateFamilyMember(uid: UUID) async -> Bool {
        guard let family = try? await familyRepo.myFamily(userId: uid) else { return false }
        return family.owner_id != uid
    }

    @MainActor
    private func markTutorialSeen(_ uid: UUID) {
        hasSeenTutorial = true
        UserDefaults.standard.set(true, forKey: "hasSeenTutorial_\(uid.uuidString)")
    }

    /// Cold-launch deep-link drain. AppDelegate writes the notification's
    /// `type` to UserDefaults("pendingDeepLinkType") so we can route AFTER
    /// MainView is on screen. NotificationCenter.post in AppDelegate is
    /// useless on cold launch because no listener exists yet.
    private func consumePendingDeepLink() {
        guard let type = UserDefaults.standard.string(forKey: "pendingDeepLinkType") else { return }
        UserDefaults.standard.removeObject(forKey: "pendingDeepLinkType")
        let target: Int? = {
            switch type {
            case "challenge", "challenge_accepted", "challenge_cancelled",
                 "counter_offer", "counter_accepted", "challenge_declined",
                 "score_pending", "score_disputed":
                return 2
            case "friend_request", "friend_accepted", "message":
                return 3
            case "doubles":
                return 0  // Home — the team card and Action Required
            case "score_confirmed", "rating_update":
                return 0
            default:
                return nil
            }
        }()
        if let target {
            // Defer so the TabView is fully laid out before we change tabs;
            // avoids a no-op selection change during initial mount.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                withAnimation { selectedTab = target }
                tabResetTokens[target, default: 0] += 1
                // Mirror the live-tap path: post a social sub-route hint
                // so the kid notif lands on the right surface inside
                // SocialView instead of Nearby (the default selectedTab).
                if target == 3 {
                    let socialTarget: String = {
                        switch type {
                        case "message": return "messages"
                        case "friend_request", "friend_accepted": return "requests"
                        default: return ""
                        }
                    }()
                    if !socialTarget.isEmpty {
                        // Tiny extra delay so SocialView has mounted its
                        // onReceive subscription before we fire.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                            NotificationCenter.default.post(
                                name: .socialDeepLink,
                                object: nil,
                                userInfo: ["target": socialTarget]
                            )
                        }
                    }
                }
            }
        }
    }

    private func refreshBadges() async {
        guard let uid = auth.userId else { return }
        do {
            async let challengesFetch = challengeRepo.fetchMyChallenges(userId: uid)
            async let messageFetch = messageRepo.fetchUnreadCount(userId: uid)
            async let friendsFetch = friendshipRepo.fetchPendingRequests(userId: uid)
            // Use outgoing-only so "they accepted your request" notification doesn't
            // fire when the current user accepts an INCOMING request.
            async let acceptedFriendsFetch = friendshipRepo.fetchMyAcceptedOutgoingRequests(userId: uid)

            // Doubles (REQ-X2, John 2026-08-26: "one notification system").
            // Adults only — v1 is an adult bracket, and a junior's poll would
            // be three queries every ten seconds to learn nothing.
            let pollsDoubles = myPollsDoubles
            async let doublesInvitesFetch = pollsDoubles ? doublesRepo.fetchPendingInvites(userId: uid) : []
            async let doublesNotesFetch   = pollsDoubles ? doublesRepo.fetchNotifications(limit: 50) : []
            async let doublesIncomingFetch = pollsDoubles ? doublesIncomingChallengeCount(uid: uid) : 0

            let challenges = try await challengesFetch

            // ----- Bottom-tab Challenges badge -----
            //
            // 2026-05-13 (Tara): the badge counted "upcoming + open +
            // score-to-confirm" - i.e. all stuff on every inner tab.
            // Problem: the Open count was computed WITHOUT the
            // bracket/city/skill gates that ChallengesView applies, so
            // bottom said "2" while the visible Open tab showed 0.
            // Off-by-one mismatch reported in Tara's screenshot.
            //
            // Re-scoped: the bottom badge now reflects ACTION-REQUIRED
            // items only (pending received, counter offers to me,
            // scores to confirm). Open challenges are browse content,
            // not actions - they don't belong in a "you have N things
            // waiting" badge. The user's mental model matches this:
            // "if I see a 2, I expect 2 things needing my response."
            //
            // The upcoming sent-by-me tab still shows live state inside
            // ChallengesView; this just stops it being mirrored on the
            // bottom tab.

            // Score-pending matches where the opponent proposed and I need to confirm.
            let scoreToConfirm = challenges.filter { $0.isScorePending && $0.proposed_by != uid }.count

            // Pending challenges I received - I need to accept / decline.
            let pendingReceived   = challenges.filter { $0.isPending && $0.to_user == uid }.count

            // Counter offers waiting on my response.
            let counterOffersToMe = challenges.filter { c in
                guard c.isCounterOffered else { return false }
                if let by = c.counter_offer_by { return by != uid }
                return c.from_user == uid
            }.count

            let actionRequired  = pendingReceived + counterOffersToMe + scoreToConfirm

            // A team invite and a challenge to my team are both "things
            // waiting on me", which is exactly what the bottom badge counts.
            let doublesInvites  = (try? await doublesInvitesFetch)?.count ?? 0
            let doublesIncoming = await doublesIncomingFetch
            // Invites are answered on Home, not in the Challenges tab, so they
            // count on the app icon but not on the tab (the tab badge would
            // point at a list that can't show them).
            pendingBadgeCount   = actionRequired + doublesIncoming

            // The old generic "New Activity - You have N actions waiting"
            // notification was removed 2026-05-19 (Tara): each action
            // type already fires its OWN specific notification with the
            // opponent name (see below: "[name] challenged you",
            // "[name] proposed a new time", "[name] disputed your
            // score", etc.), so the generic count notif was always a
            // duplicate. We still track previousPendingCount so the
            // badge math stays consistent.
            previousPendingCount = actionRequired

            // Detect newly accepted challenges (I sent, they accepted)
            let newlyAccepted = challenges.filter { $0.isAccepted && $0.from_user == uid }.count
            if newlyAccepted > previousAcceptedCount && previousAcceptedCount >= 0 {
                notificationManager.show(icon: "checkmark.circle.fill", title: "Challenge Accepted!",
                    message: "Your challenge has been accepted. Check your schedule.",
                    color: .green)
                notificationManager.scheduleLocalNotification(
                    title: "Challenge Accepted!",
                    body: "Your challenge has been accepted. Check your schedule.",
                    identifier: "challenge_accepted_\(newlyAccepted)",
                    type: "challenge_accepted")
            }
            previousAcceptedCount = newlyAccepted

            // Detect newly confirmed scores (I proposed a score, opponent confirmed).
            // These roll from score_pending → completed, so count my proposed+completed
            // challenges. Growth = opponent just confirmed.
            let scoreConfirmedByOpponent = challenges.filter {
                $0.isCompleted && $0.proposed_by == uid
            }.count
            if scoreConfirmedByOpponent > previousScoreConfirmedCount && previousScoreConfirmedCount >= 0 {
                notificationManager.show(
                    icon: "flag.checkered",
                    title: "Score Confirmed!",
                    message: "Your opponent confirmed the score. Rankings have been updated.",
                    color: Theme.sage
                )
                notificationManager.scheduleLocalNotification(
                    title: "Score Confirmed!",
                    body: "Your opponent confirmed the score. Your ladder position has been updated.",
                    identifier: "score_confirmed_\(scoreConfirmedByOpponent)",
                    type: "score_confirmed"
                )
                Haptics.notification(.success)
            }
            previousScoreConfirmedCount = scoreConfirmedByOpponent

            let newUnread = (try? await messageFetch) ?? 0
            if newUnread > previousUnreadCount && previousUnreadCount >= 0 {
                notificationManager.show(icon: "bubble.left.fill", title: "New Message",
                    message: "You have \(newUnread) unread message\(newUnread == 1 ? "" : "s")",
                    color: Theme.purple)
                notificationManager.scheduleLocalNotification(
                    title: "New Message",
                    body: "You have \(newUnread) unread message\(newUnread == 1 ? "" : "s") in Volee.",
                    identifier: "unread_messages",
                    type: "message"
                )
            }
            previousUnreadCount = newUnread
            unreadMessageCount = newUnread

            let pendingFriendRequests = (try? await friendsFetch)?.count ?? 0
            friendRequestCount = pendingFriendRequests

            // Detect newly accepted friend requests (I sent a request, they accepted)
            let acceptedFriendsCount = (try? await acceptedFriendsFetch)?.count ?? 0
            if acceptedFriendsCount > previousAcceptedFriendsCount && previousAcceptedFriendsCount >= 0 {
                notificationManager.show(icon: "person.2.fill", title: "Friend Request Accepted!",
                    message: "Someone accepted your friend request.",
                    color: Color(red: 0.20, green: 0.65, blue: 0.35))
                notificationManager.scheduleLocalNotification(
                    title: "Friend Request Accepted!",
                    body: "Someone accepted your friend request on Volee.",
                    identifier: "friend_accepted_\(acceptedFriendsCount)",
                    type: "friend_accepted")
            }
            previousAcceptedFriendsCount = acceptedFriendsCount

            notificationManager.updateBadge(count: pendingBadgeCount + doublesInvites + newUnread + pendingFriendRequests)

            // ----- Doubles banners -----
            // The server writes a row for every doubles event (invite, accept,
            // challenge, score, Flex) and tracks read state, so unlike the
            // singles diffs above there is no first-poll gate: an unread row
            // IS a new event, including anything that arrived while the app
            // was closed. Capped so a long absence surfaces the latest three
            // rather than a minute of banners; everything is marked read
            // either way, since the inbox those rows used to live in is gone.
            let doublesNotes = (try? await doublesNotesFetch) ?? []
            let unreadNotes  = doublesNotes
                .filter { $0.isUnread && !banneredDoublesNotificationIds.contains($0.id) }
                .sorted { $0.created_at > $1.created_at }
            // Only what was actually shown is marked read; the rest banner on
            // the next polls, so a week away drains rather than vanishes.
            let shown = Array(unreadNotes.prefix(3))
            if !shown.isEmpty {
                for n in shown {
                    notificationManager.show(icon: n.icon, title: n.title, message: n.body, color: Theme.doubles)
                    notificationManager.scheduleLocalNotification(
                        title: n.title,
                        body: n.body,
                        identifier: "doubles_\(n.id.uuidString)",
                        type: "doubles"
                    )
                }
                banneredDoublesNotificationIds.formUnion(shown.map(\.id))
                try? await doublesRepo.markNotificationsRead(ids: shown.map(\.id))
            }

            // ----- Per-challenge banners (new challenge / score disputed) -----
            // Diff against the IDs we saw on the previous poll. Skip the first
            // run so existing pending items don't all banner at once on launch.
            let currentIncomingPending = challenges.filter {
                $0.isPending && $0.to_user == uid && !$0.isOpenChallenge
            }
            let currentIncomingIds = Set(currentIncomingPending.map(\.id))

            // "I proposed a score and it's awaiting confirmation"
            let currentMyProposals = challenges.filter {
                $0.isScorePending && $0.proposed_by == uid
            }
            let currentMyProposalIds = Set(currentMyProposals.map(\.id))

            // "Challenges I sent that are still pending" - used to detect
            // when one of them transitions to declined (sender needs the
            // notification, recipient doesn't).
            let currentMyOutgoingPendingIds = Set(
                challenges.filter { $0.isPending && $0.from_user == uid && !$0.isOpenChallenge }
                          .map(\.id)
            )

            // "Challenges where I posted the counter" - when one of these
            // flips to accepted or declined, the counter sender (me) needs
            // a notification. After decline, counter_offer_by gets cleared
            // server-side (see ChallengeRepository.declineCounterOffer),
            // so we can ONLY detect via the prior-poll snapshot - not from
            // current state. That's why this is a Set tracked across polls.
            let currentMyCounterOfferIds = Set(
                challenges.filter { $0.isCounterOffered && $0.counter_offer_by == uid }
                          .map(\.id)
            )

            // "Counter offers waiting on me" - somebody else's counter on
            // a challenge I'm a participant in. Fires the per-challenge
            // banner when a new one arrives.
            let currentIncomingCounters = challenges.filter { c in
                guard c.isCounterOffered else { return false }
                guard c.from_user == uid || c.to_user == uid else { return false }
                if let by = c.counter_offer_by { return by != uid }
                return c.from_user == uid    // legacy rows w/o counter_offer_by
            }
            let currentIncomingCounterIds = Set(currentIncomingCounters.map(\.id))

            // "A score was proposed against me and I need to confirm
            // or dispute it" - score_pending challenges where the
            // OTHER player proposed. Fires the per-challenge banner
            // + push when a new one arrives so the user doesn't have
            // to wait for the 20s home-poll to surface it.
            let currentScoreToConfirm = challenges.filter {
                $0.isScorePending && $0.proposed_by != uid
                    && ($0.from_user == uid || $0.to_user == uid)
            }
            let currentScoreToConfirmIds = Set(currentScoreToConfirm.map(\.id))

            if hasInitializedDiffs {
                // 1. New incoming pending challenges
                let newIncomingIds = currentIncomingIds.subtracting(previousIncomingPendingIds)
                if !newIncomingIds.isEmpty {
                    let newIncoming = currentIncomingPending.filter { newIncomingIds.contains($0.id) }
                    let challengerIds = Array(Set(newIncoming.map(\.from_user)))
                    let nameMap = (try? await profileRepo.fetchProfiles(ids: challengerIds)) ?? [:]
                    for c in newIncoming {
                        let name = nameMap[c.from_user]?.display_name ?? "Someone"
                        notificationManager.notifyNewChallenge(from: name)
                        notificationManager.scheduleLocalNotification(
                            title: "New Challenge",
                            body: "\(name) challenged you on Volee.",
                            identifier: "new_challenge_\(c.id.uuidString)",
                            type: "challenge",
                            extraInfo: ["challengeId": c.id.uuidString]
                        )
                    }
                }

                // 2. Score I proposed got disputed: previously in
                //    "myProposalAwaiting", now gone from that set AND
                //    score_disputed_at is set on the same row.
                let droppedFromAwaiting = previousMyProposalAwaitingIds.subtracting(currentMyProposalIds)
                if !droppedFromAwaiting.isEmpty {
                    let disputedRows = challenges.filter {
                        droppedFromAwaiting.contains($0.id) && $0.isScoreDisputed
                    }
                    if !disputedRows.isEmpty {
                        let opponentIds = Array(Set(disputedRows.map { $0.from_user == uid ? $0.to_user : $0.from_user }.compactMap { $0 }))
                        let nameMap = (try? await profileRepo.fetchProfiles(ids: opponentIds)) ?? [:]
                        for c in disputedRows {
                            let opponentId = (c.from_user == uid ? c.to_user : c.from_user) ?? UUID()
                            let name = nameMap[opponentId]?.display_name ?? "Your opponent"
                            notificationManager.notifyScoreDisputedByOpponent(opponentName: name)
                            notificationManager.scheduleLocalNotification(
                                title: "Score Disputed",
                                body: "\(name) disputed your score. Submit a new one.",
                                identifier: "score_disputed_\(c.id.uuidString)",
                                type: "score_disputed",
                                extraInfo: ["challengeId": c.id.uuidString]
                            )
                        }
                    }
                }

                // 3. My pending challenge got declined. Anything that was
                //    in `previousMyOutgoingPendingIds` and is now declined
                //    means the recipient declined while I was waiting.
                //    Works for declines at any depth in the counter chain
                //    too - once declined, the row no longer shows pending,
                //    so it falls out of the previous set.
                let droppedFromMyPending = previousMyOutgoingPendingIds
                    .subtracting(currentMyOutgoingPendingIds)
                if !droppedFromMyPending.isEmpty {
                    let declinedRows = challenges.filter {
                        droppedFromMyPending.contains($0.id) && $0.isDeclined
                    }
                    if !declinedRows.isEmpty {
                        let opponentIds = Array(Set(declinedRows.compactMap(\.to_user)))
                        let nameMap = (try? await profileRepo.fetchProfiles(ids: opponentIds)) ?? [:]
                        for c in declinedRows {
                            let opponentId = c.to_user ?? UUID()
                            let name = nameMap[opponentId]?.display_name ?? "Your opponent"
                            notificationManager.notifyChallengeDeclined(by: name)
                            notificationManager.scheduleLocalNotification(
                                title: "Challenge Declined",
                                body: "\(name) declined your challenge.",
                                identifier: "challenge_declined_\(c.id.uuidString)",
                                type: "challenge_declined",
                                extraInfo: ["challengeId": c.id.uuidString]
                            )
                        }
                    }
                }

                // 3b. NEW score proposed by opponent - I need to confirm
                //     or dispute it. Was silent before Tara 2026-05-19
                //     bug report ("someone enters a score, the other
                //     person doesnt get a push notification to confirm").
                let newScoreToConfirmIds = currentScoreToConfirmIds
                    .subtracting(previousScoreToConfirmIds)
                if !newScoreToConfirmIds.isEmpty {
                    let newScoreRows = currentScoreToConfirm.filter {
                        newScoreToConfirmIds.contains($0.id)
                    }
                    let proposerIds = Array(Set(newScoreRows.compactMap(\.proposed_by)))
                    let nameMap = (try? await profileRepo.fetchProfiles(ids: proposerIds)) ?? [:]
                    for c in newScoreRows {
                        let proposerId = c.proposed_by ?? UUID()
                        let name = nameMap[proposerId]?.display_name ?? "Your opponent"
                        notificationManager.notifyScoreToConfirm(from: name)
                        notificationManager.scheduleLocalNotification(
                            title: "Score to Confirm",
                            body: "\(name) reported a score. Tap to confirm or dispute.",
                            identifier: "score_to_confirm_\(c.id.uuidString)",
                            type: "score_pending",
                            extraInfo: ["challengeId": c.id.uuidString]
                        )
                    }
                }

                // 4. NEW counter offer waiting on me. Per-challenge banner
                //    so the user sees who countered and on which match.
                let newIncomingCounterIds = currentIncomingCounterIds
                    .subtracting(previousIncomingCounterIds)
                if !newIncomingCounterIds.isEmpty {
                    let newCounters = currentIncomingCounters.filter {
                        newIncomingCounterIds.contains($0.id)
                    }
                    let counterByIds = Array(Set(newCounters.compactMap(\.counter_offer_by)))
                    let nameMap = (try? await profileRepo.fetchProfiles(ids: counterByIds)) ?? [:]
                    for c in newCounters {
                        let byId = c.counter_offer_by ?? UUID()
                        let name = nameMap[byId]?.display_name ?? "Your opponent"
                        notificationManager.show(
                            icon: "arrow.triangle.2.circlepath",
                            title: "Match Details Updated",
                            message: "\(name) suggested a change. Tap to review.",
                            color: Theme.ochre
                        )
                        notificationManager.scheduleLocalNotification(
                            title: "Match Details Updated",
                            body: "\(name) suggested a change to your match.",
                            identifier: "counter_offered_\(c.id.uuidString)",
                            type: "counter_offer",
                            extraInfo: ["challengeId": c.id.uuidString]
                        )
                    }
                }

                // 5. My counter got accepted/declined. Same prior-snapshot
                //    trick: the row used to be in previousMyCounterOfferIds
                //    and now it's accepted (good) or declined (sad), with
                //    counter_offer_by potentially nulled by the server.
                let droppedFromMyCounters = previousMyCounterOfferIds
                    .subtracting(currentMyCounterOfferIds)
                if !droppedFromMyCounters.isEmpty {
                    let droppedRows = challenges.filter { droppedFromMyCounters.contains($0.id) }
                    let acceptedCounter = droppedRows.filter { $0.isAccepted }
                    let declinedCounter = droppedRows.filter { $0.isDeclined }

                    if !acceptedCounter.isEmpty {
                        let oppIds = Array(Set(acceptedCounter.map { $0.from_user == uid ? $0.to_user : $0.from_user }.compactMap { $0 }))
                        let nameMap = (try? await profileRepo.fetchProfiles(ids: oppIds)) ?? [:]
                        for c in acceptedCounter {
                            let oppId = (c.from_user == uid ? c.to_user : c.from_user) ?? UUID()
                            let name = nameMap[oppId]?.display_name ?? "Your opponent"
                            notificationManager.show(
                                icon: "checkmark.circle.fill",
                                title: "Match Details Confirmed",
                                message: "\(name) accepted your suggested change.",
                                color: Theme.sage
                            )
                            notificationManager.scheduleLocalNotification(
                                title: "Match Details Confirmed",
                                body: "\(name) accepted your suggested change.",
                                identifier: "counter_accepted_\(c.id.uuidString)",
                                type: "counter_accepted",
                                extraInfo: ["challengeId": c.id.uuidString]
                            )
                        }
                    }

                    if !declinedCounter.isEmpty {
                        let oppIds = Array(Set(declinedCounter.map { $0.from_user == uid ? $0.to_user : $0.from_user }.compactMap { $0 }))
                        let nameMap = (try? await profileRepo.fetchProfiles(ids: oppIds)) ?? [:]
                        for c in declinedCounter {
                            let oppId = (c.from_user == uid ? c.to_user : c.from_user) ?? UUID()
                            let name = nameMap[oppId]?.display_name ?? "Your opponent"
                            notificationManager.notifyChallengeDeclined(by: name)
                            notificationManager.scheduleLocalNotification(
                                title: "Match Declined",
                                body: "\(name) declined your suggested change.",
                                identifier: "counter_declined_\(c.id.uuidString)",
                                type: "challenge_declined",
                                extraInfo: ["challengeId": c.id.uuidString]
                            )
                        }
                    }
                }
            }

            previousIncomingPendingIds = currentIncomingIds
            previousMyProposalAwaitingIds = currentMyProposalIds
            previousMyOutgoingPendingIds = currentMyOutgoingPendingIds
            previousMyCounterOfferIds = currentMyCounterOfferIds
            previousIncomingCounterIds = currentIncomingCounterIds
            previousScoreToConfirmIds = currentScoreToConfirmIds
            hasInitializedDiffs = true
        } catch {
            #if DEBUG
            print("Badge count error: \(error)")
            #endif
        }
    }
}

// MARK: - Volee Tab Bar
//
// Custom bordered cream bar that replaces iOS 26's Liquid Glass TabView bar.
// Fits the earth palette, matches the card border language, and gives us full
// control over selected state, badge pill, and haptic feel.

struct VoleeTabBar: View {
    @Binding var selection: Int
    let challengesBadge: Int
    let socialBadge: Int

    var body: some View {
        HStack(spacing: 0) {
            tabButton(tag: 0, icon: "house.fill",    label: "Home",       badge: 0)
            tabButton(tag: 1, icon: "list.number",   label: "Ladder",     badge: 0)
            tabButton(tag: 2, icon: "bolt.fill",     label: "Challenges", badge: challengesBadge)
            tabButton(tag: 3, icon: "person.2.fill", label: "Friends",    badge: socialBadge)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
        // Gradient's bottom color as fill so the bar reads as a continuation
        // of the page. Subtle clay hairline at the top defines where the tab
        // bar begins without introducing a color seam.
        .background(Theme.bgGradientBottom)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Theme.gold.opacity(0.30))
                .frame(height: 0.75)
        }
    }

    private func tabButton(tag: Int, icon: String, label: String, badge: Int) -> some View {
        let isSelected = selection == tag
        let tint = isSelected ? Theme.purple : Theme.sub

        return Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.75)) { selection = tag }
            // Solid thump instead of the subtle selection tick - feels more
            // like "this tab is now the one I'm on."
            Haptics.impact(.medium)
        } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: icon)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(height: 24)
                        .scaleEffect(isSelected ? 1.08 : 1.0)

                    if badge > 0 {
                        Text(badge > 99 ? "99+" : "\(badge)")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Theme.terracotta)
                            .clipShape(Capsule())
                            .offset(x: 10, y: -4)
                    }
                }

                // Uniform label rendering - no minimumScaleFactor (which was
                // scaling "Challenges" down and leaving shorter labels at
                // full size, so things looked mismatched). Single fixed weight.
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                // Underline indicator - small mauve capsule below the label
                // marks the active tab. Reserves 2pt of vertical space for
                // inactive tabs too so the layout doesn't jump on tap.
                Capsule()
                    .fill(isSelected ? Theme.purple : Color.clear)
                    .frame(width: 22, height: 2.5)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Accessibility ID = stable handle for XCUITest. Includes the
        // visible label so a tester reading test failures can map "tab_Home"
        // back to the Home button without thinking.
        .accessibilityIdentifier("tab_\(label)")
    }
}
