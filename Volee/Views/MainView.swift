//
//  MainView.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI

struct MainView: View {
    @ObservedObject var auth: AuthViewModel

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

            MeView(auth: auth)
                .tabItem { Label("Me", systemImage: "person.fill") }
        }
        .tint(Theme.purple)
    }
}
