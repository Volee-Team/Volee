//
//  MainView.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI

struct MainView: View {
    @ObservedObject var auth: AuthViewModel
    @AppStorage("hasSeenTutorial") private var hasSeenTutorial = false
    @State private var showTutorial = false
    @State private var pendingBadgeCount = 0

    @StateObject private var notificationManager = InAppNotificationManager.shared

    private let challengeRepo = ChallengeRepository()

    var body: some View {
        TabView {
            HomeView(auth: auth)
                .tabItem { Label("Home", systemImage: "house.fill") }

            LadderView(auth: auth)
                .tabItem { Label("Ladder", systemImage: "list.number") }

            ChallengesView(auth: auth)
                .tabItem { Label("Challenges", systemImage: "bolt.fill") }
                .badge(pendingBadgeCount > 0 ? pendingBadgeCount : 0)

            SocialView(auth: auth)
                .tabItem { Label("Social", systemImage: "person.2.fill") }
        }
        .tint(Theme.purple)
        .environmentObject(notificationManager)
        .notificationBannerOverlay()
        .onAppear {
            if !hasSeenTutorial {
                showTutorial = true
                hasSeenTutorial = true
            }
            Task { await refreshBadgeCount() }
        }
        .fullScreenCover(isPresented: $showTutorial) {
            TutorialView(isPresented: $showTutorial)
        }
        .task {
            while !Task.isCancelled {
                await refreshBadgeCount()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func refreshBadgeCount() async {
        guard let uid = auth.userId else { return }
        do {
            let challenges = try await challengeRepo.fetchMyChallenges(userId: uid)
            let pendingReceived = challenges.filter { $0.isPending && $0.to_user == uid }.count
            let scoreToConfirm = challenges.filter { $0.isScorePending && $0.proposed_by != uid }.count
            pendingBadgeCount = pendingReceived + scoreToConfirm
        } catch {
            print("Badge count error: \(error)")
        }
    }
}
