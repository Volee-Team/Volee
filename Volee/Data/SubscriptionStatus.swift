//
//  SubscriptionStatus.swift
//  Volee
//
//  Single source of truth for "is this user allowed to take billable
//  actions right now?" - challenge send/accept, post open, counter-offer.
//
//  Resolution order:
//
//    1. Local StoreKit entitlement on THIS device
//       (SubscriptionManager.shared.hasActiveSubscription). Covers the
//       buyer - individual / student / family owner.
//
//    2. Server-side family_groups.subscription_status for the user's
//       family (SubscriptionManager.shared.serverFamilyStatus). Covers
//       members who didn't pay personally - kids, managing parents.
//       Updated by the storekit_notifications edge function on every
//       Apple event (purchase / renew / refund / cancel).
//
//    3. If neither resolves, treat as ACTIVE (allow).
//       Tara 2026-05-22 launch fix v2: an earlier launch-week change
//       flipped this default to FALSE to plug the "Individual cancels
//       in Apple Settings, keeps access" revenue leak. That broke
//       brand-new accounts — fresh signups have neither a StoreKit
//       entitlement nor a family_groups row yet, so the gate fired
//       "subscription ended" before they even saw the paywall.
//       Reverted to ALLOW here for v1.0. The Individual-cancel hole
//       is genuinely a future fix that belongs at the
//       storekit_notifications webhook layer — when Apple sends an
//       EXPIRED event we should write a "subscription_status='expired'"
//       row keyed by user_id (not just family_id), so step 2 can
//       resolve to a negative answer for ex-Individual buyers.
//       Tracked as v1.1: see TODO in storekit_notifications/index.ts.
//
//  See CLAUDE.md → Family Plan & Subscriptions → "Payment".
//

import Foundation

/// App-wide configuration flags.
///
/// `paymentsEnabled` is the master switch for monetization. Tara 2026-06:
/// the app is going **totally free for the launch / density push** (~6
/// months, goal = get a critical mass of Charlotte players before charging).
/// While this is `false`:
///   - every billable action is allowed (`Subscription.isActive` returns true),
///   - the signup paywall is skipped (`ContentView.newUserFlow`).
/// The StoreKit products, PaywallView, and the whole gate stay in the code,
/// dormant. Flip this back to `true` (and ship a build) to re-enable paid
/// subscriptions. That single change restores the full gate, no other edits.
enum AppConfig {
    static let paymentsEnabled = false
}

enum Subscription {

    /// True if the user is allowed to take billable actions. Refreshes
    /// the server-side family status before deciding so the answer
    /// reflects renewal / cancel events that landed via webhook.
    @MainActor
    static func isActive(forUserId userId: UUID) async -> Bool {
        // 0. Free-launch mode: payments disabled app-wide, everything is
        //    allowed. See AppConfig.paymentsEnabled.
        if !AppConfig.paymentsEnabled { return true }

        let mgr = SubscriptionManager.shared

        // 1. Local entitlement wins.
        if mgr.hasActiveSubscription {
            return true
        }

        // 2. Refresh server status (5-minute cache inside the manager).
        let cacheAge = mgr.serverFamilyStatusFetchedAt.map { Date().timeIntervalSince($0) } ?? .infinity
        if cacheAge > 300 {
            await mgr.refreshServerFamilyStatus(for: userId)
        }
        if let status = mgr.serverFamilyStatus {
            return status == "active"
        }

        // 3. No family row + no local entitlement.
        //    Default to ALLOW so new signups + paywall transitions
        //    don't show "subscription ended" before the user has had
        //    a chance to subscribe. See file header for the v1.1
        //    proper-fix plan via webhook EXPIRED events.
        return true
    }

    /// Synchronous variant for UI gating where we don't want to await.
    /// Reads the cached value last set by `isActive(forUserId:)` /
    /// `SubscriptionManager.refreshServerFamilyStatus(for:)`.
    @MainActor
    static var isActiveSync: Bool {
        // Free-launch mode: payments disabled app-wide. See AppConfig.
        if !AppConfig.paymentsEnabled { return true }

        let mgr = SubscriptionManager.shared
        if mgr.hasActiveSubscription { return true }
        if let status = mgr.serverFamilyStatus { return status == "active" }
        // No local entitlement + no server status — default ALLOW.
        // See file header for the v1.1 webhook-layer fix.
        return true
    }

    /// Localized "your subscription expired" copy for the UI prompt. Lives
    /// here so the message stays consistent across challenge-send,
    /// challenge-accept, post-open, and counter-offer entry points.
    static let expiredCTA = "Renew to send & accept matches"
    static let expiredBody = "Your subscription has ended. Resubscribe in Settings → Family Plan → Manage your family to keep playing. You can still browse the ladder for free."

    /// Short headline for the persistent home-screen banner. Apple
    /// Review (Tara 2026-05-30) wants the expired state surfaced
    /// prominently, not just at submit time.
    static let expiredBannerTitle = "Your subscription has ended"
    static let expiredBannerBody  = "Resubscribe in Settings → Family Plan to keep playing."
}
