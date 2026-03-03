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
            HomeView()
                .tabItem { Label("Home", systemImage: "house.fill") }

            // placeholders for now
            Text("Ladder")
                .tabItem { Label("Ladder", systemImage: "list.number") }

            Text("Challenges")
                .tabItem { Label("Challenges", systemImage: "bolt.fill") }

            MeView(auth: auth)
                .tabItem { Label("Me", systemImage: "person.fill") }
        }
        .tint(Theme.purple) // makes the selected tab purple (clean)
    }
}
