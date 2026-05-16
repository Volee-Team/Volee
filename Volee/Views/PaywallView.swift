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

    private var totalPriceLabel: String {
        // Family plans scale by playing-member count; individual is
        // flat. Bug fix 2026-05-14: was hardcoded to displayPrice
        // (always $10.99 for family) which contradicted FamilySignupView's
        // headerCard that DID scale correctly.
        switch planTier {
        case .family, .familyPlusOne:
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
                VStack(spacing: 22) {
                    Spacer(minLength: 28)

                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(Theme.purple)

                    Text("Subscribe to play")
                        .font(.system(size: 24, weight: .bold))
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
                                Image(systemName: "applelogo").font(.system(size: 14, weight: .semibold))
                                Text("Subscribe · Pay with Apple Pay")
                                    .font(.system(size: 14, weight: .semibold))
                            }
                        }
                    }
                    .buttonStyle(.voleePrimary)
                    .disabled(purchasing)
                    .padding(.horizontal, 18)

                    if let purchaseError {
                        Text(purchaseError)
                            .font(.system(size: 12))
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }

                    Text("\(totalPriceLabel), billed monthly. Cancel anytime in iOS Settings → Apple ID → Subscriptions. If you don't subscribe, your account stays in browse-only mode.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 32)
                }
                }  // ScrollView
            }  // outer VStack (back-button header + content)
        }
    }

    private var pricingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(planLabel)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.text)
                Spacer()
                Text(totalPriceLabel)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.purple)
            }
            Text(memberSummary)
                .font(.system(size: 13))
                .foregroundStyle(Theme.sub)
            Divider().opacity(0.4).padding(.vertical, 4)
            featureRow(text: "Monthly subscription, cancel anytime in iOS Settings")
            if planTier.allowsKids {
                featureRow(text: "Kids never pay or sign in separately - one parent's subscription covers everyone")
            }
        }
        .padding(16)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
        .padding(.horizontal, 18)
    }

    private var planLabel: String {
        switch planTier {
        case .individual:    return "Individual"
        case .family:        return "Family"
        case .familyPlusOne: return "Family +1 Kid"
        }
    }

    private var memberSummary: String {
        switch planTier {
        case .individual:
            return "Just you · 1 account"
        case .family, .familyPlusOne:
            // Reflect what the user ACTUALLY configured in FamilySignupView,
            // not a generic "up to 4 accounts" string. Bug fix 2026-05-14
            // (Tara): the static copy made the price look like it never
            // updated, since "Up to 4 accounts" stays the same regardless
            // of the chosen kid count.
            let n = max(2, memberCount)
            return "Family of \(n) playing · billed once"
        }
    }

    private func featureRow(text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Theme.purple)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @MainActor
    private func runPurchase() async {
        purchasing = true
        defer { purchasing = false }
        purchaseError = nil
        do {
            let outcome = try await subscriptions.purchase(planTier, userId: userId)
            switch outcome {
            case .success:
                Haptics.notification(.success)
                onPurchased()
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
