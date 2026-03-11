//
//  The_LeagueApp.swift
//  The League
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI

@main
struct The_LeagueApp: App {
    @State private var locationManager = LocationManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(locationManager)
        }
    }
}
