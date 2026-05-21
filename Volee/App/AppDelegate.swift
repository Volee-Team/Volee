//
//  AppDelegate.swift
//  Volee
//

import UIKit
import UserNotifications

/// AppDelegate handles the APNs device token lifecycle.
/// Registered via @UIApplicationDelegateAdaptor in VoleeApp.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // .list adds the notification to Notification Centre even while the app is foreground
        completionHandler([.banner, .sound, .badge, .list])
    }

    /// Tap handler for notifications (both APNs push and local schedule). Reads
    /// `userInfo["type"]` (set by send-push edge function and
    /// InAppNotificationManager.scheduleLocalNotification) and posts a
    /// .deepLinkRoute notification - MainView listens and switches to the
    /// right tab. Without this, tapping a notification only opened the app
    /// to wherever it was last (usually Home) regardless of context.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        let type = (info["type"] as? String) ?? ""
        // Buffer for cold-launch case: if the app was killed and just launched
        // from the tap, MainView isn't listening to NotificationCenter yet.
        // It reads + clears this key on .onAppear.
        if !type.isEmpty {
            UserDefaults.standard.set(type, forKey: "pendingDeepLinkType")
        }
        NotificationCenter.default.post(
            name: .deepLinkRoute,
            object: nil,
            userInfo: ["type": type, "raw": info]
        )
        completionHandler()
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        return .portrait
    }

    // MARK: - APNs Token Registration

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        let tokenString = deviceToken.map { String(format: "%02.2hhx", $0) }.joined()
        // Post to NotificationCenter so PushTokenManager can pick it up
        NotificationCenter.default.post(
            name: .didReceiveAPNSToken,
            object: nil,
            userInfo: ["token": tokenString]
        )
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        #if DEBUG
        print("[APNs] Failed to register for remote notifications: \(error.localizedDescription)")
        #endif
    }
}

extension Notification.Name {
    static let didReceiveAPNSToken = Notification.Name("didReceiveAPNSToken")
    static let messagesRead        = Notification.Name("messagesRead")
    /// Posted from any place that mutates a challenge so the bottom-tab badge
    /// in MainView refreshes immediately rather than waiting for the next 30s
    /// poll. Listeners should re-fetch and recompute their counts.
    static let challengesChanged   = Notification.Name("challengesChanged")
    /// Posted from AppDelegate's notification-tap handler. userInfo carries
    /// `type` (e.g. "challenge", "friend_request", "message") so MainView can
    /// route to the correct tab. See `Volee+DeepLinkRouting` for the mapping.
    static let deepLinkRoute       = Notification.Name("deepLinkRoute")
    /// Posted by MainView's deep-link handler AFTER switching to the
    /// Social tab so SocialView can sub-route to the right surface.
    /// userInfo["target"] is "messages" (push ConversationListView) or
    /// "requests" (select the Requests sub-tab). Without this, Tara
    /// 2026-05-19 hit "the notification led me to Friends and there
    /// wasn't anything there" - message notifications landed on the
    /// Nearby sub-tab because that's the default selectedTab.
    static let socialDeepLink      = Notification.Name("socialDeepLink")
}
