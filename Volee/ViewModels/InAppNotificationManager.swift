//
//  InAppNotificationManager.swift
//  Volee
//

import SwiftUI
import Combine
import UserNotifications
import UIKit

struct InAppBanner: Identifiable {
    let id = UUID()
    let icon: String
    let title: String
    let message: String
    let color: Color
}

@MainActor
final class InAppNotificationManager: ObservableObject {
    static let shared = InAppNotificationManager()

    @Published var currentBanner: InAppBanner? = nil

    private var queue: [InAppBanner] = []
    private var isShowing = false

    private init() {
        requestNotificationPermission()
    }

    // MARK: - Show Banner

    func show(icon: String, title: String, message: String, color: Color = Theme.purple) {
        let banner = InAppBanner(icon: icon, title: title, message: message, color: color)
        queue.append(banner)
        showNext()
    }

    func dismiss() {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
            currentBanner = nil
        }
        isShowing = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.showNext()
        }
    }

    private func showNext() {
        guard !isShowing, !queue.isEmpty else { return }
        isShowing = true
        let next = queue.removeFirst()
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
            currentBanner = next
        }
        // Auto-dismiss after 4 seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            guard let self else { return }
            // Only dismiss if this is still the same banner
            if self.currentBanner?.id == next.id {
                self.dismiss()
            }
        }
    }

    // MARK: - Remote Push Registration

    /// The account this phone's pushes currently go to. Read by the single
    /// token observer, so a token that arrives later is never filed under
    /// an account that has since signed out or switched away.
    private var pushUserId: UUID?
    private var tokenObserver: NSObjectProtocol?
    private static let tokenKey = "apns_device_token"

    /// Last APNs token this phone was given (tokens are per app install,
    /// not per user).
    private var deviceToken: String? {
        get { UserDefaults.standard.string(forKey: Self.tokenKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.tokenKey) }
    }

    /// Call after user signs in (or a family switch lands) to send this
    /// user's pushes to this phone.
    func registerForRemotePushNotifications(userId: UUID) {
        pushUserId = userId
        if tokenObserver == nil {
            tokenObserver = NotificationCenter.default.addObserver(
                forName: .didReceiveAPNSToken, object: nil, queue: .main
            ) { note in
                guard let token = note.userInfo?["token"] as? String else { return }
                MainActor.assumeIsolated {
                    let manager = InAppNotificationManager.shared
                    manager.deviceToken = token
                    guard manager.pushUserId != nil else { return }
                    Task { try? await PushTokenRepository().claim(token: token) }
                }
            }
        }
        // Hand the known token over right away; iOS also re-delivers it
        // (possibly rotated) after registerForRemoteNotifications below.
        if let token = deviceToken {
            Task { try? await PushTokenRepository().claim(token: token) }
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            DispatchQueue.main.async {
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
    }

    /// Call BEFORE signing out, while the session is still valid, so this
    /// phone stops getting the user's pushes.
    func releasePushToken() async {
        let uid = pushUserId
        pushUserId = nil
        guard let uid, let token = deviceToken else { return }
        try? await PushTokenRepository().release(userId: uid, token: token)
    }

    // MARK: - Local Push Notifications

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// Schedule a local notification. `type` is stamped into userInfo so the
    /// AppDelegate tap handler can route the user to the relevant tab when
    /// they open the notification. Recognised types (must mirror the keys
    /// used by the send-push edge function so push + local notifications
    /// route the same way):
    ///   "challenge", "challenge_accepted", "challenge_cancelled",
    ///   "counter_offer", "score_pending", "score_disputed",
    ///   "score_confirmed", "friend_request", "friend_accepted",
    ///   "message", "rating_update".
    func scheduleLocalNotification(
        title: String,
        body: String,
        identifier: String,
        type: String? = nil,
        extraInfo: [String: Any] = [:]
    ) {
        // Never show a system push notification when the app is already in the foreground -
        // the in-app banner (show()) is used instead.
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        // Category label on the notification so the user can tell at a
        // glance which feature it's about - shows below "Volee" and
        // above the bold title (Tara 2026-05-19). Falls back to no
        // subtitle when type is unrecognised so we never show a
        // confusing empty label.
        if let type, let category = Self.categoryLabel(for: type) {
            content.subtitle = category
        }
        var info: [AnyHashable: Any] = extraInfo
        if let type { info["type"] = type }
        content.userInfo = info

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)

        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                #if DEBUG
                print("Local notification error: \(error)")
                #endif
            }
        }
    }

    /// Maps a deep-link `type` to a human-readable category label
    /// shown as the subtitle on every push/local notification. Keep
    /// the labels short - they appear in tiny text below the app name.
    /// Returning nil suppresses the subtitle (better than "Unknown").
    static func categoryLabel(for type: String) -> String? {
        switch type {
        case "challenge", "challenge_accepted", "challenge_declined",
             "challenge_cancelled", "counter_offer", "counter_accepted":
            return "Match"
        case "score_pending", "score_disputed", "score_confirmed",
             "rating_update":
            return "Score"
        case "friend_request", "friend_accepted":
            return "Friend"
        case "message":
            return "Message"
        case "doubles":
            return "Doubles"
        default:
            return nil
        }
    }

    // MARK: - Convenience helpers

    func notifyNewChallenge(from opponentName: String) {
        show(icon: "bolt.fill", title: "New Challenge!", message: "\(opponentName) challenged you", color: Theme.purple)
    }

    func notifyChallengeDeclined(by opponentName: String) {
        show(icon: "xmark.circle.fill", title: "Challenge Declined", message: "\(opponentName) declined your challenge", color: .red)
    }

    func notifyScoreToConfirm(from opponentName: String) {
        show(icon: "flag.checkered", title: "Score to Confirm", message: "\(opponentName) reported a score - confirm or dispute", color: Theme.gold)
    }

    func notifyScoreConfirmed(score: String) {
        show(icon: "checkmark.seal.fill", title: "Score Confirmed", message: "Match result recorded: \(score)", color: .green)
    }

    func notifyScoreDisputed() {
        show(icon: "exclamationmark.triangle.fill",
             title: "Score Disputed",
             message: "Submit your version of the score now.",
             color: .orange)
    }

    /// Fired on the proposer's device when the OTHER player disputes the score
    /// they submitted. Different copy from notifyScoreDisputed (which fires on
    /// the disputer's device).
    func notifyScoreDisputedByOpponent(opponentName: String) {
        show(icon: "exclamationmark.triangle.fill",
             title: "Score Disputed",
             message: "\(opponentName) disputed your score. Submit a new one.",
             color: .orange)
    }

    func notifyTierPromotion(newTierName: String) {
        show(icon: "crown.fill", title: "Tier Promotion!", message: "You've advanced to \(newTierName)!", color: Theme.gold)
    }

    // MARK: - App Icon Badge

    func updateBadge(count: Int) {
        UNUserNotificationCenter.current().setBadgeCount(max(0, count)) { error in
            #if DEBUG
            if let error { print("[Badge] setBadgeCount error: \(error)") }
            #endif
        }
    }
}
