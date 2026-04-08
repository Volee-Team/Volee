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

    var body: some View {
        TabView {
            HomeView(auth: auth)
                .tabItem { Label("Home", systemImage: "house.fill") }

            LadderView(auth: auth)
                .tabItem { Label("Ladder", systemImage: "list.number") }

            ChallengesView(auth: auth)
                .tabItem { Label("Challenges", systemImage: "bolt.fill") }

            SocialView(auth: auth)
                .tabItem { Label("Social", systemImage: "person.2.fill") }
        }
        .tint(Theme.purple)
        .onAppear {
            if !hasSeenTutorial {
                showTutorial = true
                hasSeenTutorial = true
            }
        }
        .fullScreenCover(isPresented: $showTutorial) {
            TutorialView(isPresented: $showTutorial)
        }
    }
}
