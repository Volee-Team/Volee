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

    /// Call after user signs in to register this device for remote push notifications.
    func registerForRemotePushNotifications(userId: UUID) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            DispatchQueue.main.async {
                UIApplication.shared.registerForRemoteNotifications()
            }
            // Listen for the token that AppDelegate receives
            NotificationCenter.default.addObserver(forName: .didReceiveAPNSToken, object: nil, queue: .main) { note in
                guard let token = note.userInfo?["token"] as? String else { return }
                Task {
                    try? await PushTokenRepository().upsertToken(userId: userId, token: token)
                }
            }
        }
    }

    /// Remove token on sign-out so stale tokens don't trigger notifications for logged-out users.
    func deregisterPushToken(userId: UUID) {
        UNUserNotificationCenter.current().getDeliveredNotifications { _ in }
        // Retrieve the last known token from UserDefaults (set by AppDelegate listener above)
        guard let token = UserDefaults.standard.string(forKey: "apns_token_\(userId.uuidString)") else { return }
        Task {
            try? await PushTokenRepository().removeToken(userId: userId, token: token)
        }
    }

    // MARK: - Local Push Notifications

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func scheduleLocalNotification(title: String, body: String, identifier: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)

        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                print("Local notification error: \(error)")
            }
        }
    }

    // MARK: - Convenience helpers

    func notifyNewChallenge(from opponentName: String) {
        show(icon: "bolt.fill", title: "New Challenge!", message: "\(opponentName) challenged you", color: Theme.purple)
        scheduleLocalNotification(
            title: "New Challenge!",
            body: "\(opponentName) challenged you to a match",
            identifier: "new_challenge_\(UUID().uuidString)"
        )
    }

    func notifyChallengeAccepted(by opponentName: String) {
        show(icon: "checkmark.circle.fill", title: "Challenge Accepted", message: "\(opponentName) accepted your challenge", color: .green)
        scheduleLocalNotification(
            title: "Challenge Accepted",
            body: "\(opponentName) accepted your challenge",
            identifier: "accepted_\(UUID().uuidString)"
        )
    }

    func notifyChallengeDeclined(by opponentName: String) {
        show(icon: "xmark.circle.fill", title: "Challenge Declined", message: "\(opponentName) declined your challenge", color: .red)
        scheduleLocalNotification(
            title: "Challenge Declined",
            body: "\(opponentName) declined your challenge",
            identifier: "declined_\(UUID().uuidString)"
        )
    }

    func notifyScoreToConfirm(from opponentName: String) {
        show(icon: "flag.checkered", title: "Score to Confirm", message: "\(opponentName) reported a score — confirm or dispute", color: Theme.gold)
        scheduleLocalNotification(
            title: "Score to Confirm",
            body: "\(opponentName) reported a match score. Please confirm or dispute.",
            identifier: "score_confirm_\(UUID().uuidString)"
        )
    }

    func notifyScoreConfirmed(score: String) {
        show(icon: "checkmark.seal.fill", title: "Score Confirmed", message: "Match result recorded: \(score)", color: .green)
        scheduleLocalNotification(
            title: "Score Confirmed",
            body: "Match result recorded: \(score)",
            identifier: "score_confirmed_\(UUID().uuidString)"
        )
    }

    func notifyScoreDisputed() {
        show(icon: "exclamationmark.triangle.fill", title: "Score Disputed", message: "Score reset — either player can re-submit the result", color: .orange)
        scheduleLocalNotification(
            title: "Score Disputed",
            body: "The match score was disputed. Either player can now re-submit the result.",
            identifier: "score_disputed_\(UUID().uuidString)"
        )
    }

    func notifyRatingUpdate(oldRating: Int, newRating: Int) {
        let delta = newRating - oldRating
        let sign = delta >= 0 ? "+" : ""
        let message = delta >= 0
            ? "V-Rating \(sign)\(delta) → \(newRating)"
            : "V-Rating \(sign)\(delta) → \(newRating)"
        let color: Color = delta >= 0 ? .green : .red
        show(icon: delta >= 0 ? "arrow.up.circle.fill" : "arrow.down.circle.fill",
             title: delta >= 0 ? "Rating Up!" : "Rating Down",
             message: message,
             color: color)
    }

    func notifyTierPromotion(newTierName: String) {
        show(icon: "crown.fill", title: "Tier Promotion!", message: "You've advanced to \(newTierName)!", color: Theme.gold)
        scheduleLocalNotification(
            title: "Tier Promotion!",
            body: "You've advanced to \(newTierName)!",
            identifier: "tier_promotion_\(UUID().uuidString)"
        )
    }
}
