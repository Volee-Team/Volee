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
        // Hide iOS 26's Liquid Glass tab bar entirely and inject a custom
        // bordered cream bar via .safeAreaInset so content respects its height.
        // Each tab content hides the system tab bar with .toolbar(.hidden, ...).
        TabView(selection: $selectedTab) {
            HomeView(auth: auth)
                .toolbar(.hidden, for: .tabBar)
                .tag(0)

            LadderView(auth: auth)
                .toolbar(.hidden, for: .tabBar)
                .tag(1)

            ChallengesView(auth: auth)
                .toolbar(.hidden, for: .tabBar)
                .tag(2)

            SocialView(auth: auth)
                .toolbar(.hidden, for: .tabBar)
                .tag(3)
        }
        .tint(Theme.purple)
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
            tabButton(tag: 3, icon: "person.2.fill", label: "Social",     badge: socialBadge)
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
            // Solid thump instead of the subtle selection tick — feels more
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

                // Uniform label rendering — no minimumScaleFactor (which was
                // scaling "Challenges" down and leaving shorter labels at
                // full size, so things looked mismatched). Single fixed weight.
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                // Underline indicator — small mauve capsule below the label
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
    }
}
