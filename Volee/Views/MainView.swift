//
//  MainView.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI
import Combine

struct MainView: View {
    @ObservedObject var auth: AuthViewModel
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
    @State private var playerDisplayName = ""

    @StateObject private var notificationManager = InAppNotificationManager.shared

    private let challengeRepo = ChallengeRepository()
    private let messageRepo = MessageRepository()
    private let profileRepo = ProfileRepository()
    private let friendshipRepo = FriendshipRepository()

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeView(auth: auth)
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(0)

            LadderView(auth: auth)
                .tabItem { Label("Ladder", systemImage: "list.number") }
                .tag(1)

            ChallengesView(auth: auth)
                .tabItem { Label("Challenges", systemImage: "bolt.fill") }
                .badge(pendingBadgeCount > 0 ? pendingBadgeCount : 0)
                .tag(2)

            SocialView(auth: auth)
                .tabItem { Label("Social", systemImage: "person.2.fill") }
                .badge((unreadMessageCount + friendRequestCount) > 0 ? (unreadMessageCount + friendRequestCount) : 0)
                .tag(3)
        }
        .tint(Theme.purple)
        .sensoryFeedback(.selection, trigger: selectedTab)
        .environmentObject(notificationManager)
        .notificationBannerOverlay()
        .onAppear {
            if let uid = auth.userId {
                let seen = UserDefaults.standard.bool(forKey: "hasSeenTutorial_\(uid.uuidString)")
                hasSeenTutorial = seen
                if !seen {
                    // Save immediately so an app crash during the tutorial doesn't
                    // cause it to show again on the next launch.
                    UserDefaults.standard.set(true, forKey: "hasSeenTutorial_\(uid.uuidString)")
                }
                Task {
                    if let profile = try? await profileRepo.fetchMyProfile(userId: uid) {
                        playerDisplayName = profile.display_name
                    }
                }
            }
            Task { await refreshBadges() }
        }
        .onChange(of: auth.userId) { _, uid in
            // Re-check tutorial + display name on every sign-in so returning users
            // are never shown the tutorial again
            guard let uid else { return }
            let seen = UserDefaults.standard.bool(forKey: "hasSeenTutorial_\(uid.uuidString)")
            hasSeenTutorial = seen
            if !seen {
                UserDefaults.standard.set(true, forKey: "hasSeenTutorial_\(uid.uuidString)")
            }
            Task {
                if let profile = try? await profileRepo.fetchMyProfile(userId: uid) {
                    playerDisplayName = profile.display_name
                }
            }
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
            ), playerName: playerDisplayName)
        }
        .task {
            while !Task.isCancelled {
                await refreshBadges()
                try? await Task.sleep(for: .seconds(30))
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
        // Tap anywhere outside a text field to dismiss keyboard
        .onTapGesture {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                            to: nil, from: nil, for: nil)
        }
    }

    private func refreshBadges() async {
        guard let uid = auth.userId else { return }
        do {
            async let challengesFetch = challengeRepo.fetchMyChallenges(userId: uid)
            async let messageFetch = messageRepo.fetchUnreadCount(userId: uid)
            async let friendsFetch = friendshipRepo.fetchPendingRequests(userId: uid)
            async let acceptedFriendsFetch = friendshipRepo.fetchAcceptedFriends(userId: uid)

            let challenges = try await challengesFetch
            // Received pending challenges I haven't responded to
            let pendingReceived = challenges.filter { $0.isPending && $0.to_user == uid }.count
            // Scores proposed by opponent that I need to confirm
            let scoreToConfirm = challenges.filter { $0.isScorePending && $0.proposed_by != uid }.count
            // Counter-offers sent back at me that I need to respond to (I was the original challenger)
            let counterOffersToMe = challenges.filter { $0.isCounterOffered && $0.from_user == uid }.count
            let newPending = pendingReceived + scoreToConfirm + counterOffersToMe
            pendingBadgeCount = newPending

            // Schedule local notification for new challenges (so it shows in notification center)
            if newPending > previousPendingCount && previousPendingCount >= 0 {
                notificationManager.scheduleLocalNotification(
                    title: "New Activity",
                    body: "You have \(newPending) action\(newPending == 1 ? "" : "s") waiting in Challenges.",
                    identifier: "challenges_badge"
                )
            }
            previousPendingCount = newPending

            // Detect newly accepted challenges (I sent, they accepted)
            let newlyAccepted = challenges.filter { $0.isAccepted && $0.from_user == uid }.count
            if newlyAccepted > previousAcceptedCount && previousAcceptedCount >= 0 {
                notificationManager.show(icon: "checkmark.circle.fill", title: "Challenge Accepted!",
                    message: "Your challenge has been accepted. Check your schedule.",
                    color: .green)
                notificationManager.scheduleLocalNotification(
                    title: "Challenge Accepted!",
                    body: "Your challenge has been accepted. Check your schedule.",
                    identifier: "challenge_accepted_\(newlyAccepted)")
            }
            previousAcceptedCount = newlyAccepted

            let newUnread = (try? await messageFetch) ?? 0
            if newUnread > previousUnreadCount && previousUnreadCount >= 0 {
                notificationManager.show(icon: "bubble.left.fill", title: "New Message",
                    message: "You have \(newUnread) unread message\(newUnread == 1 ? "" : "s")",
                    color: Theme.purple)
                notificationManager.scheduleLocalNotification(
                    title: "New Message",
                    body: "You have \(newUnread) unread message\(newUnread == 1 ? "" : "s") in Volee.",
                    identifier: "unread_messages"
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
                    identifier: "friend_accepted_\(acceptedFriendsCount)")
            }
            previousAcceptedFriendsCount = acceptedFriendsCount

            notificationManager.updateBadge(count: pendingBadgeCount + newUnread + pendingFriendRequests)
        } catch {
            #if DEBUG
            print("Badge count error: \(error)")
            #endif
        }
    }
}
