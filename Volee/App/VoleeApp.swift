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

    init() {
        // Increase URL cache to reduce repeated avatar downloads
        URLCache.shared = URLCache(memoryCapacity: 50_000_000, diskCapacity: 200_000_000)
    }

    @State private var locationManager = LocationManager()
    @StateObject private var notificationManager = InAppNotificationManager.shared
    @StateObject private var seasonManager = SeasonManager()
    @StateObject private var blockManager = BlockManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(locationManager)
                .environmentObject(notificationManager)
                .environmentObject(seasonManager)
                .environmentObject(blockManager)
                .preferredColorScheme(.light)
                .task { await seasonManager.checkForSeasonReset() }
                .onChange(of: seasonManager.didJustReset) { _, justReset in
                    if justReset {
                        notificationManager.show(
                            icon: "arrow.counterclockwise.circle.fill",
                            title: "New Season Started!",
                            message: "Season \(seasonManager.currentSeasonNumber) is live — all ratings have been reset. Climb the ladder!",
                            color: Theme.gold
                        )
                        seasonManager.didJustReset = false
                    }
                }
        }
    }
}
