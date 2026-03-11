//
//  MainView.swift
//  The League
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI

struct MainView: View {
    @ObservedObject var auth: AuthViewModel

    var body: some View {
        TabView {
            // Your custom mock HomeView (Keep it as is!)
            HomeView()
                .tabItem { Label("Home", systemImage: "house.fill") }

            // Placeholder for the Ladder
            Text("Ladder")
                .tabItem { Label("Ladder", systemImage: "list.number") }

            // Real Challenges View connected to Supabase
            ChallengesView(auth: auth)
                .tabItem { Label("Challenges", systemImage: "bolt.fill") }

            // Real Profile View
            MeView(auth: auth)
                .tabItem { Label("Me", systemImage: "person.fill") }
        }
        .tint(Theme.purple)
    }
}
