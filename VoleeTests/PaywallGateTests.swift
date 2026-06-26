//
//  PaywallGateTests.swift
//  VoleeTests
//
//  Pins the hard payment gate (2026-06-19). The paywall may advance into
//  registration ONLY when a real paid action happened on the screen AND a
//  verified entitlement exists. These four cases are the whole contract;
//  if any flips, a real payment hole reopened. Do not relax without Tara
//  sign-off.
//

import XCTest
@testable import Volee

final class PaywallGateTests: XCTestCase {

    /// The only path that should advance: paid action + verified entitlement.
    func testAdvancesOnlyWithPaidActionAndEntitlement() {
        XCTAssertTrue(
            PaywallGate.shouldAdvance(didAttemptPaidAction: true, isEntitled: true)
        )
    }

    /// Stale / pre-existing / background entitlement, no action taken here.
    /// This is the "redeem, X out, walk in free" and "device carried an old
    /// entitlement" bug. Must NOT advance.
    func testBlocksEntitlementWithoutPaidAction() {
        XCTAssertFalse(
            PaywallGate.shouldAdvance(didAttemptPaidAction: false, isEntitled: true)
        )
    }

    /// Paid action attempted but no entitlement landed (cancelled sheet,
    /// failed redemption, non-subscription code). Must NOT advance.
    func testBlocksPaidActionWithoutEntitlement() {
        XCTAssertFalse(
            PaywallGate.shouldAdvance(didAttemptPaidAction: true, isEntitled: false)
        )
    }

    /// Did nothing, owns nothing. Must NOT advance.
    func testBlocksWhenNeither() {
        XCTAssertFalse(
            PaywallGate.shouldAdvance(didAttemptPaidAction: false, isEntitled: false)
        )
    }

    /// Free-launch mode (Tara 2026-06): while AppConfig.paymentsEnabled is
    /// false the action gate is fully open regardless of StoreKit/server
    /// state. Auto-skips once payments are re-enabled, so it won't block a
    /// future monetization build.
    @MainActor
    func testFreeLaunchModeOpensTheGate() throws {
        try XCTSkipIf(AppConfig.paymentsEnabled, "Payments enabled — free-launch gate test N/A")
        XCTAssertTrue(Subscription.isActiveSync, "Free-launch mode must allow all actions")
    }
}
