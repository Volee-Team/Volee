//
//  SubscriptionStatus.swift
//  Volee
//
//  Single source of truth for "is this user allowed to take billable
//  actions right now?" - challenge send/accept, post open, counter-offer.
//
//  Scope of this file is INTENTIONALLY narrow during beta:
//
//    • family_groups.subscription_status defaults to 'active' and we never
//      flip it to 'expired' until Phase 3 wires App Store Server Notifications.
//      So `Subscription.isActive(forUserId:)` returns true for beta users.
//
//    • Users without a family_groups row (anyone signed up before the family
//      plan landed) get treated as active too - we don't retroactively gate
//      legacy accounts.
//
//    • The Swift call sites that check this (challenge send, etc.) ARE wired
//      in, so when we flip the bit in Phase 3 every gated action just starts
//      working.
//
//  See CLAUDE.md → Family Plan & Subscriptions → "Payment".
//

import Foundation

enum Subscription {

    /// True if the user is allowed to take billable actions. Beta = always
    /// true. Phase 3 will resolve this against the user's family_groups
    /// row (or a personal subscription_status if they're on Individual /
    /// Student outside of a family construct).
    static func isActive(forUserId _: UUID) async -> Bool {
        // Phase 3 implementation sketch:
        //   1. Look up the user's family via family_members.
        //   2. Read family_groups.subscription_status.
        //   3. Return status == "active".
        //   4. Cache result for ~5 minutes per session.
        //
        // For now, beta defaults to active. The cap on the function makes
        // this a no-op in production.
        return true
    }

    /// Synchronous variant for UI gating where we want the cached / last-known
    /// value without an await. Currently always true; will read from a
    /// SubscriptionCache singleton in Phase 3.
    static var isActiveSync: Bool { true }

    /// Localized "your subscription expired" copy for the UI prompt. Lives
    /// here so the message stays consistent across challenge-send,
    /// challenge-accept, post-open, and counter-offer entry points.
    static let expiredCTA = "Renew to send & accept matches"
    static let expiredBody = "Your subscription ended. Re-subscribe in Settings → Family Plan to play matches again. You can still browse the ladder for free."
}
