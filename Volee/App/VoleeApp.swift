//
//  VoleeApp.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI
import UserNotifications

@main
struct VoleeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    @State private var locationManager = LocationManager()
    @StateObject private var notificationManager = InAppNotificationManager.shared
    @StateObject private var seasonManager = SeasonManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(locationManager)
                .environmentObject(notificationManager)
                .environmentObject(seasonManager)
                .preferredColorScheme(.light)
                .task { await seasonManager.checkForSeasonReset() }
                .onChange(of: seasonManager.didJustReset) { _, justReset in
                    if justReset {
                        notificationManager.show(
                            icon: "arrow.counterclockwise.circle.fill",
                            title: "New Season Started!",
                            message: "Season \(seasonManager.currentSeasonNumber) is live — all ratings have been reset. Climb the league!",
                            color: Theme.gold
                        )
                        seasonManager.didJustReset = false
                    }
                }
        }
    }
}
