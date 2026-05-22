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
//    3. If neither resolves, treat as INACTIVE.
//       Tara 2026-05-22 launch fix: prior to launch this defaulted to
//       active to avoid beta gate-lock, but that path let Individual
//       subscribers (who never get a family_groups row) cancel via
//       Apple Settings and keep full send/accept access — revenue hole.
//       Now: ASC products + storekit_notifications are live, so any
//       legit subscriber has EITHER a StoreKit entitlement (step 1) OR
//       a family_groups row (step 2). Anything else = blocked.
//
//  See CLAUDE.md → Family Plan & Subscriptions → "Payment".
//

import Foundation

enum Subscription {

    /// True if the user is allowed to take billable actions. Refreshes
    /// the server-side family status before deciding so the answer
    /// reflects renewal / cancel events that landed via webhook.
    @MainActor
    static func isActive(forUserId userId: UUID) async -> Bool {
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

        // 3. No family row + no local entitlement = blocked.
        //    See file header for the launch-fix rationale.
        return false
    }

    /// Synchronous variant for UI gating where we don't want to await.
    /// Reads the cached value last set by `isActive(forUserId:)` /
    /// `SubscriptionManager.refreshServerFamilyStatus(for:)`.
    @MainActor
    static var isActiveSync: Bool {
        let mgr = SubscriptionManager.shared
        if mgr.hasActiveSubscription { return true }
        if let status = mgr.serverFamilyStatus { return status == "active" }
        // No local entitlement + no server status = blocked. See file header.
        return false
    }

    /// Localized "your subscription expired" copy for the UI prompt. Lives
    /// here so the message stays consistent across challenge-send,
    /// challenge-accept, post-open, and counter-offer entry points.
    static let expiredCTA = "Renew to send & accept matches"
    static let expiredBody = "Your subscription ended. Re-subscribe in Settings → Family Plan to play matches again. You can still browse the ladder for free."
}
