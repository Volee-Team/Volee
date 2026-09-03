//
//  PaywallView.swift
//  Volee
//
//  StoreKit 2 paywall - the real Apple Pay sheet. Routes through
//  SubscriptionManager.shared.purchase(_:) which runs the verified
//  Product.purchase() flow and finishes the transaction. The previous
//  mockPurchase() shipped during beta as a stop-gap and is now removed
//  from the release path; SubscriptionManager keeps a DEBUG-only
//  fallback for when ASC products aren't loaded yet.
//
//  Pre-launch checklist (also see SubscriptionManager.swift):
//    1. Configure 4 IAP products in App Store Connect at the IDs in
//       FamilyPlanTier.storeKitProductID.
//    2. Wire the storekit_notifications edge function (renew + cancel
//       + refund). Owners get their family_groups.subscription_status
//       flipped server-side.
//    3. Test in sandbox with a real device + sandbox Apple ID.
//
//  No free trial. Tara 2026-05-13: stripped the 7-day trial copy and
//  intro offer. Subscription starts on purchase.
//
//  See CLAUDE.md → Family Plan & Subscriptions → "Payment".
//

import SwiftUI
import StoreKit

struct PaywallView: View {
    let planTier: FamilyPlanTier
    /// Member count from the family signup form. Drives the scaled
    /// family price (2 = $10.99 / 3 = $14.99 / 4 = $18.99).
    let memberCount: Int
    /// Volee user_id, passed to Apple as `appAccountToken` so the
    /// server webhook can map renewals + refunds back to the right
    /// family_groups row. Optional - purchase still completes without
    /// it but server-side status updates won't fire.
    var userId: UUID? = nil
    /// Fired when the user successfully completes payment.
    var onPurchased: () -> Void
    /// Optional back action. When provided, a back-arrow renders in the
    /// header so the user can return to FamilySignupView (to change the
    /// kid count, flip the managing-parent toggle, etc.) without having
    /// to commit a purchase first. Tara 2026-05-14.
    var onBack: (() -> Void)? = nil

    // Singleton manager - not @StateObject because we don't own its
    // lifecycle. @ObservedObject hooks change-publishing without taking
    // ownership.
    @ObservedObject private var subscriptions = SubscriptionManager.shared
    @State private var purchasing = false
    @State private var purchaseError: String?
    // Apple Offer Code redemption — the compliant 100%-off path. Presents
    // Apple's OWN redemption sheet, not a custom in-app code field (that was
    // rejected 3.1.1/3.1.2 on 2026-06-01). The free offer is configured in
    // App Store Connect → Subscriptions → Offer Codes.
    @State private var showRedeemCode = false

    // HARD PAYMENT GATE (2026-06-19). True only once the user completes a
    // real paid action ON THIS SCREEN: a verified Subscribe purchase or a
    // successful offer-code redemption. onPurchased() never fires unless
    // this is true AND a verified entitlement exists (see advanceIfEarned
    // + PaywallGate). This is what closes the two reported holes:
    //   1. Redeem -> X out -> walk into registration free.
    //   2. A device carrying a stale / background entitlement auto-advancing.
    // Neither sets didAttemptPaidAction, so neither can move past the wall.
    @State private var didAttemptPaidAction = false

    // Promo-code text field removed 2026-06-01 — Apple Review 3.1.1
    // rejected an in-app code-entry field that wasn't backed by
    // Apple's own offer-code system, even when the field only logged
    // telemetry. Discounted access goes through ASC Subscription
    // Offers + StoreKit's presentCodeRedemptionSheet (post-launch).

    private var totalPriceLabel: String {
        // Family plans scale by playing-member count; individual is
        // flat. Bug fix 2026-05-14: was hardcoded to displayPrice
        // (always $10.99 for family) which contradicted FamilySignupView's
        // headerCard that DID scale correctly.
        switch planTier {
        case .family:
            return FamilyPlanTier.familyPrice(memberCount: memberCount)
        case .individual:
            return planTier.displayPrice
        }
    }

    var body: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()

            VStack(spacing: 0) {
                // Header with back button. Only renders when an onBack
                // is supplied (kept optional so non-flow callers can
                // present a no-back paywall if they ever need to).
                if let onBack {
                    HStack {
                        Button {
                            onBack()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 16, weight: .semibold))
                                Text("Back")
                                    .font(.system(size: 15, weight: .medium))
                            }
                            .foregroundStyle(Theme.purple)
                        }
                        .buttonStyle(.haptic)
                        Spacer()
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                }

                ScrollView {
                VStack(spacing: 20) {
                    Spacer(minLength: 12)

                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(Theme.purple)

                    Text("Subscribe to play")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)

                    pricingCard

                    Button {
                        Task { await runPurchase() }
                    } label: {
                        HStack(spacing: 8) {
                            if purchasing {
                                ProgressView().tint(.white).scaleEffect(0.9)
                            } else {
                                // Apple Pay branding stripped 2026-06-03
                                // per App Review 1.1.6 — "Apple Pay" is
                                // reserved for tap-to-pay / physical
                                // goods. Subscription IAPs use plain
                                // Subscribe copy with no Apple logo or
                                // Apple-Pay-styled cues.
                                Text("Subscribe")
                                    .font(.system(size: 16, weight: .semibold))
                            }
                        }
                    }
                    .buttonStyle(.voleePrimary)
                    .disabled(purchasing)
                    .padding(.horizontal, 18)

                    if let purchaseError {
                        Text(purchaseError)
                            .font(.system(size: 13))
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }

                    // Apple App Review Guideline 3.1.1 compliance
                    // (Tara 2026-05-23 launch fix). Subscription IAPs
                    // MUST surface, on the same screen as the buy
                    // button:
                    //   • Restore Purchases — re-syncs existing
                    //     entitlements for users on a fresh install /
                    //     new device.
                    //   • Auto-renew disclosure — exact wording per
                    //     Apple's docs.
                    //   • Privacy Policy + Terms of Use (EULA) links.
                    // Without these the binary will be rejected at
                    // review on the IAP screen.
                    // Redeem an App Store offer code (e.g. a 100%-off promo).
                    // Prominent secondary CTA, above Restore — opens Apple's
                    // own redemption sheet via .offerCodeRedemption.
                    Button {
                        showRedeemCode = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "gift.fill")
                                .font(.system(size: 15, weight: .semibold))
                            Text("REDEEM PROMO CODE")
                                .font(.system(size: 15, weight: .bold))
                                .tracking(0.5)
                        }
                        .foregroundStyle(Theme.purple)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Theme.purple.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Theme.purple.opacity(0.55), lineWidth: 1.5)
                        )
                    }
                    .buttonStyle(.haptic)
                    .padding(.horizontal, 18)
                    .padding(.top, 12)

                    Button {
                        Task { await restorePurchases() }
                    } label: {
                        Text("Restore Purchases")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.purple)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 10)

                    VStack(spacing: 6) {
                        Text("Auto-renewable subscription. Your iTunes account is charged at confirmation of purchase and renews automatically each month at the price above unless cancelled at least 24 hours before the end of the current period. Manage or cancel in iOS Settings → Apple ID → Subscriptions.")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.sub)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 18) {
                            Link("Privacy Policy",
                                 destination: URL(string: "https://www.notion.so/Volee-Privacy-Policy-360679596cda80e1ae4ed6aca1d39c22")!)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.purple)
                            Link("Terms of Use",
                                 destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.purple)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 8)

                    Spacer(minLength: 16)
                }
                }  // ScrollView
            }  // outer VStack (back-button header + content)
        }
        // Apple Offer Code redemption sheet — compliant 100%-off path.
        // Presents Apple's own redemption UI, then pulls the granted
        // entitlement so the gate opens and the paywall dismisses.
        .offerCodeRedemption(isPresented: $showRedeemCode) { result in
            switch result {
            case .success:
                // The sheet COMPLETING is not access: the entitlement lands
                // asynchronously via Transaction.updates. Mark the paid
                // action, then advance only once a verified entitlement
                // actually exists (immediately if it already landed, else
                // via the guarded onChange below). This is what makes a
                // successful promo code auto-advance into onboarding.
                didAttemptPaidAction = true
                Task {
                    await subscriptions.refreshEntitlements()
                    if let uid = userId {
                        await subscriptions.refreshServerFamilyStatus(for: uid)
                    }
                    advanceIfEarned()
                }
            case .failure(let error):
                // A cancelled / X-ed-out redemption grants nothing and must
                // never advance. didAttemptPaidAction stays false. Surface
                // an error only for a real failure, not the user backing out.
                if !Self.isRedemptionCancellation(error) {
                    purchaseError = "Couldn't redeem code: \(error.localizedDescription)"
                }
            }
        }
        // Catches an entitlement that lands a moment AFTER a redemption or
        // purchase returns. Guarded through advanceIfEarned(): a stale
        // entitlement on appear, a background Transaction.updates, or an
        // X-ed-out sheet can NEVER walk a user past the paywall, because
        // none of them set didAttemptPaidAction.
        .onChange(of: subscriptions.hasActiveSubscription) { _, _ in
            advanceIfEarned()
        }
    }

    /// The single chokepoint that moves the signup flow past the paywall.
    /// Fires onPurchased() iff BOTH a real paid action happened on this
    /// screen AND a verified entitlement now exists. Idempotent:
    /// onPurchased just flips hasPurchased, so repeat calls are harmless.
    private func advanceIfEarned() {
        if PaywallGate.shouldAdvance(
            didAttemptPaidAction: didAttemptPaidAction,
            isEntitled: subscriptions.hasActiveSubscription
        ) {
            onPurchased()
        }
    }

    /// True when an offer-code redemption failure is just the user
    /// dismissing Apple's sheet, not a real error worth surfacing.
    private static func isRedemptionCancellation(_ error: Error) -> Bool {
        if let skError = error as? StoreKitError, case .userCancelled = skError {
            return true
        }
        let ns = error as NSError
        return ns.code == 2 // SKError.paymentCancelled
            || ns.localizedDescription.lowercased().contains("cancel")
    }

    /// Apple Guideline 3.1.1 — restore existing StoreKit entitlements.
    /// Required button on every subscription paywall. Calls AppStore.sync()
    /// which re-fetches transactions for the signed-in Apple ID; the
    /// SubscriptionManager.listenForTransactions loop picks up any
    /// restored entitlement and flips hasActiveSubscription accordingly.
    private func restorePurchases() async {
        purchasing = true
        defer { purchasing = false }
        do {
            try await AppStore.sync()
            // Refresh server-side family status too, in case the
            // restore brought back a family plan whose row exists.
            if let uid = userId {
                await SubscriptionManager.shared.refreshServerFamilyStatus(for: uid)
            }
            await SubscriptionManager.shared.refreshEntitlements()
            // Restore is a deliberate user action (Apple REQUIRES this
            // button). Only treat it as a paid action, and only advance,
            // when the sync actually brought back a verified entitlement.
            // No entitlement found -> stay on the wall, nothing bypasses.
            if SubscriptionManager.shared.hasActiveSubscription {
                didAttemptPaidAction = true
                advanceIfEarned()
            }
        } catch {
            purchaseError = "Couldn't restore purchases: \(error.localizedDescription)"
        }
    }

    private var pricingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(planLabel)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Theme.text)
                Spacer()
                Text(totalPriceLabel)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Theme.purple)
            }
            Text(memberSummary)
                .font(.system(size: 15))
                .foregroundStyle(Theme.sub)

            Divider().opacity(0.4).padding(.vertical, 6)

            // "What's included" header so users know the bullets below
            // are what their subscription actually grants - separate
            // from the price summary above (Tara 2026-05-16).
            Text("WHAT YOU GET")
                .font(.system(size: 13, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(Theme.sub)

            // Wording note (Tara 2026-05-17): shortened to just "Challenge
            // anyone in your bracket" - PaywallView runs BEFORE
            // OnboardingView so we don't know the user's bracket yet,
            // but the bracket isolation is already covered by the
            // safety rules elsewhere; no need to spell it out here.
            featureRow(text: "Challenge anyone in your bracket")
            featureRow(text: "Find and post open matches near you")
            featureRow(text: "Climb the ladder with every match")
            featureRow(text: "Chat directly with opponents")
            featureRow(text: "Reschedule matches easily")
            if planTier.allowsKids {
                featureRow(text: "One subscription, the whole family plays")
            }
            // Tara 2026-05-30: removed the "DOUBLES LADDER COMING
            // SUMMER 2026" teaser. Apple App Review (Guideline 2.1(a))
            // rejects shipped builds that include placeholder /
            // coming-soon content. When doubles ships, add it back as
            // a normal feature row (no "coming soon" framing).

            // Cancel-anytime line moved OUT of the bullet list 2026-05-16
            // (Tara): visually separated from "what you get" since it's
            // lifecycle/billing info, not a feature. Info-icon instead
            // of checkmark so it reads as meta-info not a benefit.
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.sub)
                    .padding(.top, 2)
                Text("Cancel anytime in iOS Settings → Apple ID → Subscriptions")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 8)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
        .padding(.horizontal, 18)
    }

    private var planLabel: String {
        switch planTier {
        case .individual: return "Individual"
        case .family:     return "Family"
        }
    }

    private var memberSummary: String {
        switch planTier {
        case .individual:
            return "Any single adult or junior (managed by parent)"
        case .family:
            // Reflect what the user ACTUALLY configured in FamilySignupView,
            // not a generic "up to 4 accounts" string. Bug fix 2026-05-14
            // (Tara): the static copy made the price look like it never
            // updated, since "Up to 4 accounts" stays the same regardless
            // of the chosen kid count.
            let n = max(2, memberCount)
            return "Family of \(n) playing"
        }
    }

    private func featureRow(
        text: String,
        icon: String = "checkmark.circle.fill",
        bold: Bool = false
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(Theme.purple)
                .padding(.top, 2)
            Text(text)
                .font(.system(size: 14, weight: bold ? .bold : .regular))
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func runPurchase() async {
        purchasing = true
        defer { purchasing = false }
        purchaseError = nil

        // Promo-code telemetry call removed 2026-06-01 — the field
        // that fed this was removed from the paywall per Apple
        // Review 3.1.1. Discounts now flow exclusively through ASC
        // Subscription Offers (post-launch).

        do {
            // Pass memberCount so the family path resolves the right
            // SKU (com.volee.family.{N}) for the user's configured
            // playing-member count. Individual ignores it.
            let outcome = try await subscriptions.purchase(
                planTier,
                memberCount: memberCount,
                userId: userId
            )
            switch outcome {
            case .success:
                Haptics.notification(.success)
                // A .success outcome only comes back AFTER a verified
                // Transaction (SubscriptionManager.purchase inserts the
                // productID into purchasedProductIDs before returning, so
                // hasActiveSubscription is now true). DEBUG sim builds set
                // the same entitlement in the mock; RELEASE never runs the
                // mock. Mark the paid action and advance through the same
                // gate as redemption.
                didAttemptPaidAction = true
                // Apple Review 2.1(a) 2026-06-04: force-refresh server
                // family status BEFORE handing control back. Sandbox
                // webhooks can lag, so we trust the local entitlement, but
                // we also pull the server side so step-2 of isActive
                // resolves consistently across processes.
                if let uid = userId {
                    await subscriptions.refreshServerFamilyStatus(for: uid)
                }
                advanceIfEarned()
            case .userCancelled:
                // Silent - user dismissed the Apple Pay sheet. No
                // error, no spinner, no onPurchased callback.
                break
            case .pending:
                // Family-sharing approval flow. Tell the user the
                // request was sent; their parent / family approver
                // will get the prompt. Transaction.updates will fire
                // when it clears, but we don't keep the user blocked
                // on this screen.
                purchaseError = "Waiting for approval. We'll let you know when it's ready"
            }
        } catch {
            purchaseError = error.localizedDescription
            #if DEBUG
            print("[PaywallView] purchase error:", error)
            #endif
        }
    }
}

/// Pure, unit-tested decision for whether the paywall may advance into
/// registration. Extracted so the rule is pinned by a test
/// (VoleeTests/PaywallGateTests) and can't be loosened by accident.
///
/// THE RULE: advancing requires BOTH
///   1. a real paid action taken on the paywall screen this session
///      (a verified Subscribe purchase, a successful offer-code
///      redemption, or a restore that brought back an entitlement), AND
///   2. a verified active entitlement existing right now.
///
/// Either alone is not enough. A stale / background / pre-existing
/// entitlement (condition 2 without 1) cannot advance. A cancelled or
/// X-ed-out sheet (condition 1 without 2) cannot advance.
enum PaywallGate {
    static func shouldAdvance(didAttemptPaidAction: Bool, isEntitled: Bool) -> Bool {
        didAttemptPaidAction && isEntitled
    }
}
