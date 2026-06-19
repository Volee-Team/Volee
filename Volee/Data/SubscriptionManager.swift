//
//  SubscriptionManager.swift
//  Volee
//
//  Single source of truth for StoreKit 2 product loading, purchase flow,
//  and entitlement tracking. Replaces the old PaywallView.mockPurchase()
//  that shipped during beta when products weren't configured yet in
//  App Store Connect.
//
//  Behavior:
//    - On init, kicks off `loadProducts()` and starts listening to
//      `Transaction.updates` so renewals / refunds / family-share
//      approvals push through automatically.
//    - `purchase(_ tier:)` is the entry point the paywall calls. It
//      resolves the right `Product` for the plan tier, runs Apple's
//      verified purchase flow, calls `finish()` on success, and inserts
//      the productID into `purchasedProductIDs`.
//    - When no products are loaded (e.g. ASC products not yet
//      configured, sandbox account misbehaving, network glitch) the
//      manager surfaces a clear error AND - in DEBUG - falls back to
//      a mock so beta testers aren't blocked. RELEASE builds never use
//      the mock.
//
//  Pre-launch checklist (Tara 2026-05-18 final — 1 + 4 SKU split,
//  no-dot form after the dotted IDs were locked by a prior ASC delete):
//    1. Configure 5 IAP products in App Store Connect, all inside the
//       single "Volee" subscription group:
//         - com.volee.individual ($6.99 / month)
//         - com.volee.family2    ($10.99 / month)
//         - com.volee.family3    ($14.99 / month)
//         - com.volee.family4    ($18.99 / month)
//         - com.volee.family5    ($22.99 / month)
//       Each is a 1-month auto-renewing subscription. Family Sharing
//       toggle OFF on every product - we manage family membership in
//       our own DB, not via iCloud Family. Student tier was dropped
//       2026-05-14 per Tara.
//    2. No free-trial introductory offer - dropped 2026-05-14.
//    3. `Volee/Volee.storekit` mirrors the 5 products for sandbox
//       testing without hitting Apple. Sim runs use this file via the
//       scheme's "StoreKit Configuration" setting.
//    4. Wire the storekit_notifications edge function to flip
//       family_groups.subscription_status (server-side renewal/cancel
//       authority - see supabase/functions/storekit_notifications).
//

import Foundation
import StoreKit
import Combine
import Supabase
import PostgREST

@MainActor
final class SubscriptionManager: ObservableObject {
    static let shared = SubscriptionManager()

    /// All products fetched from StoreKit (one per FamilyPlanTier).
    @Published private(set) var products: [Product] = []

    /// Product IDs the user has an active entitlement for. Source of
    /// truth for "is this user subscribed?". Updated whenever a
    /// transaction lands (initial purchase, renewal, refund clears it).
    @Published private(set) var purchasedProductIDs: Set<String> = []

    /// True between `loadProducts()` start and finish.
    @Published private(set) var isLoadingProducts = false

    /// Last error message (product load or purchase). Cleared on next attempt.
    @Published private(set) var lastError: String?

    private var updateListenerTask: Task<Void, Never>?

    /// All the product IDs we ever ask Apple for. Pulled from the
    /// canonical list on FamilyPlanTier so a future SKU rename only
    /// has to happen in one place. Includes all 4 family tier SKUs
    /// (one per playing-member count 2/3/4/5) plus individual.
    private static var allProductIDs: [String] {
        FamilyPlanTier.allStoreKitProductIDs
    }

    private init() {
        updateListenerTask = listenForTransactions()
        Task {
            await loadProducts()
            await refreshEntitlements()
        }
    }

    deinit {
        updateListenerTask?.cancel()
    }

    // MARK: - Product loading

    /// Fetch product definitions from Apple. Safe to call repeatedly -
    /// if products were already loaded a second call just refreshes
    /// localized pricing strings.
    func loadProducts() async {
        isLoadingProducts = true
        defer { isLoadingProducts = false }
        do {
            let loaded = try await Product.products(for: Self.allProductIDs)
            self.products = loaded
            if loaded.isEmpty {
                lastError = "No products returned from App Store. Check ASC product IDs."
            } else {
                lastError = nil
            }
        } catch {
            lastError = "Could not load products: \(error.localizedDescription)"
        }
    }

    // MARK: - Purchase

    /// Purchase the product matching the given plan tier + member
    /// count. Returns the purchase outcome so the paywall can decide
    /// what to show next.
    ///
    /// `memberCount` selects which family tier SKU to charge (2 → .2,
    /// 3 → .3, etc.). Ignored for Individual. Clamped to [2,5] for
    /// family.
    ///
    /// `userId` is passed to Apple as the `appAccountToken` so the
    /// server-side storekit_notifications webhook can map every
    /// renewal / refund / cancel back to the right Volee user. Without
    /// it the webhook still records the event but can't update
    /// family_groups.subscription_status.
    ///
    /// DEBUG-only mock fallback (Tara 2026-05-18 re-added): if no
    /// real Product is found AND we're in a sim/debug build, simulate
    /// a successful purchase. This unblocks sim testing for any
    /// developer who hasn't wired the local `Volee.storekit` into
    /// their scheme's StoreKit Configuration dropdown. RELEASE builds
    /// (TestFlight + App Store) skip the mock entirely and throw a
    /// real error - so the live flow can't accidentally be papered
    /// over by the fallback.
    func purchase(
        _ tier: FamilyPlanTier,
        memberCount: Int = 2,
        userId: UUID? = nil
    ) async throws -> PurchaseOutcome {
        // Try to find the matching Product. If products haven't loaded
        // yet, take one more pass.
        if products.isEmpty {
            await loadProducts()
        }

        let productID = tier.storeKitProductID(memberCount: memberCount)
        guard let product = products.first(where: { $0.id == productID }) else {
            #if DEBUG
            // Sim fallback: simulate a successful purchase so devs can
            // exercise the post-purchase flow even if the .storekit
            // file isn't selected in their scheme. Never fires in
            // TestFlight or App Store builds.
            //
            // Tara 2026-05-20: also flip family_groups.subscription_status
            // to 'active' here. In production the StoreKit webhook
            // handles this server-side via the storekit_notifications
            // edge function. In DEBUG sim with no real Apple
            // transaction, no webhook fires, so the renew flow can't
            // be exercised end-to-end without this fallback write.
            // RELEASE builds never run this path, so the
            // webhook-is-the-only-writer guarantee still holds in
            // production.
            if let uid = userId {
                struct DebugRenew: Encodable, Sendable {
                    let subscription_status: String
                    let storekit_product_id: String
                }
                _ = try? await supabase
                    .from("family_groups")
                    .update(DebugRenew(
                        subscription_status: "active",
                        storekit_product_id: productID
                    ))
                    .eq("owner_id", value: uid.uuidString)
                    .execute()
            }
            // Set the local entitlement too so hasActiveSubscription
            // reflects reality in sim, matching what a verified RELEASE
            // transaction does. Without this the new PaywallGate (which
            // requires a verified entitlement) would refuse to advance in
            // DEBUG, breaking sim testing of the post-purchase flow.
            purchasedProductIDs.insert(productID)
            try? await Task.sleep(for: .milliseconds(600))
            return .success
            #else
            throw SubscriptionError.productNotFound(productID)
            #endif
        }

        // Include the Volee user_id as appAccountToken so the server
        // webhook can update the right family_groups row on renewal,
        // refund, cancel, etc.
        var purchaseOptions: Set<Product.PurchaseOption> = []
        if let userId {
            purchaseOptions.insert(.appAccountToken(userId))
        }
        let result = try await product.purchase(options: purchaseOptions)
        switch result {
        case .success(let verification):
            let transaction = try Self.checkVerified(verification)
            purchasedProductIDs.insert(transaction.productID)
            await transaction.finish()
            return .success

        case .userCancelled:
            return .userCancelled

        case .pending:
            // Family-sharing approval or parental-approval flow. iOS
            // will eventually call back through Transaction.updates if
            // the buyer's parent / family approver clears it.
            return .pending

        @unknown default:
            return .userCancelled
        }
    }

    // MARK: - Entitlements

    /// Recompute `purchasedProductIDs` from the user's current verified
    /// transactions. Call this on launch + after sign-in.
    func refreshEntitlements() async {
        var ids = Set<String>()
        for await result in Transaction.currentEntitlements {
            if case .verified(let tx) = result {
                ids.insert(tx.productID)
            }
        }
        purchasedProductIDs = ids
    }

    /// True iff the user has an active entitlement for ANY Volee
    /// product on THIS device. The buyer's device (family owner /
    /// individual / student) sets this from Transaction.currentEntitlements.
    /// Family members who didn't pay personally (managing parents /
    /// kids) need to fall back on the server-side
    /// `family_groups.subscription_status` - see `serverFamilyStatus`
    /// + `refreshServerFamilyStatus(for:)` below.
    var hasActiveSubscription: Bool {
        !purchasedProductIDs.isEmpty
    }

    // MARK: - Server-side family subscription status

    /// Server-side mirror of `family_groups.subscription_status` for
    /// the current user. Set by `refreshServerFamilyStatus(for:)`.
    /// Used by `Subscription.isActive(forUserId:)` so kids + managing
    /// parents can be gated even though they never personally purchased.
    @Published private(set) var serverFamilyStatus: String? = nil

    /// Last time we refreshed `serverFamilyStatus` for the current user.
    /// Used as a 5-minute cache so the gate doesn't slam the DB.
    @Published private(set) var serverFamilyStatusFetchedAt: Date? = nil

    /// Pull the current user's family subscription status from the
    /// server. Sets `serverFamilyStatus` to one of 'active' / 'expired'
    /// / 'unknown', or nil if the user isn't on a family plan (in
    /// which case the gate falls back to local StoreKit entitlements).
    func refreshServerFamilyStatus(for userId: UUID) async {
        struct MemberRow: Decodable, Sendable { let family_id: UUID }
        struct StatusRow: Decodable, Sendable { let subscription_status: String }
        do {
            let memberRows: [MemberRow] = try await supabase
                .from("family_members")
                .select("family_id")
                .eq("user_id", value: userId.uuidString)
                .limit(1)
                .execute()
                .value
            guard let familyId = memberRows.first?.family_id else {
                serverFamilyStatus = nil
                serverFamilyStatusFetchedAt = Date()
                return
            }
            let statusRows: [StatusRow] = try await supabase
                .from("family_groups")
                .select("subscription_status")
                .eq("id", value: familyId.uuidString)
                .limit(1)
                .execute()
                .value
            serverFamilyStatus = statusRows.first?.subscription_status
            serverFamilyStatusFetchedAt = Date()
        } catch {
            #if DEBUG
            print("[SubscriptionManager] refreshServerFamilyStatus error:", error)
            #endif
            // Don't clobber on error - leave last-known-good in place
            // so a network blip doesn't gate-lock the user.
        }
    }

    // MARK: - Helpers

    private func listenForTransactions() -> Task<Void, Never> {
        // Detached so it survives the SubscriptionManager instance's
        // own MainActor.
        //
        // Tara 2026-05-22 launch fix: previously only INSERTED on every
        // update event, never REMOVED on refund / revoke / expire.
        // Mid-session cancellation left the user ungated until next
        // launch (when refreshEntitlements() rebuilt the set). Now we
        // mirror Apple's semantics: revocationDate != nil OR an
        // already-expired expirationDate means the entitlement is gone.
        Task.detached { [weak self] in
            for await update in Transaction.updates {
                guard let self else { return }
                if let safe = try? Self.checkVerified(update) {
                    let isRevoked = safe.revocationDate != nil
                    let isExpired = safe.expirationDate.map { $0 < Date() } ?? false
                    await MainActor.run {
                        if isRevoked || isExpired {
                            self.purchasedProductIDs.remove(safe.productID)
                        } else {
                            self.purchasedProductIDs.insert(safe.productID)
                        }
                    }
                    await safe.finish()
                }
            }
        }
    }

    // nonisolated so the detached transactions-updates listener can
    // call it from off the main actor.
    nonisolated private static func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .verified(let safe):
            return safe
        case .unverified(_, let error):
            throw SubscriptionError.unverified(error.localizedDescription)
        }
    }

    // MARK: - Types

    enum PurchaseOutcome: Equatable {
        case success
        case userCancelled
        case pending
    }

    enum SubscriptionError: LocalizedError {
        case productNotFound(String)
        case unverified(String)

        var errorDescription: String? {
            switch self {
            case .productNotFound(let id):
                return "Product \(id) isn't available in the App Store yet."
            case .unverified(let msg):
                return "Couldn't verify purchase: \(msg)"
            }
        }
    }
}
