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
//  See CLAUDE.md → Family Plan & Subscriptions → "Payment".
//

import SwiftUI
import StoreKit

struct PaywallView: View {
    let planTier: FamilyPlanTier
    /// Member count from the family signup form. With flat $10.99/mo
    /// pricing the count no longer drives the displayed price (see
    /// totalPriceLabel) but we keep it on the view's API for back
    /// compat with existing callsites.
    let memberCount: Int
    /// Volee user_id, passed to Apple as `appAccountToken` so the
    /// server webhook can map renewals + refunds back to the right
    /// family_groups row. Optional - purchase still completes without
    /// it but server-side status updates won't fire.
    var userId: UUID? = nil
    /// Fired when the user successfully completes payment.
    var onPurchased: () -> Void

    // Singleton manager - not @StateObject because we don't own its
    // lifecycle. @ObservedObject hooks change-publishing without taking
    // ownership.
    @ObservedObject private var subscriptions = SubscriptionManager.shared
    @State private var purchasing = false
    @State private var purchaseError: String?

    private var totalPriceLabel: String {
        // Monthly subscription pricing. Tara 2026-05-13 flattened Family
        // to a single $10.99/mo regardless of member count - the
        // `memberCount` field is preserved on the view's API for back
        // compat but no longer affects the displayed price.
        planTier.displayPrice
    }

    var body: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 22) {
                    Spacer(minLength: 28)

                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(Theme.purple)

                    Text("Start your 7-day free trial")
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
                                Text("Start Free Trial · Subscribe")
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

                    Text("After your 7-day trial we'll charge \(totalPriceLabel). Cancel anytime in iOS Settings → Apple ID → Subscriptions. If you don't subscribe, your account stays in browse-only mode.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 32)
                }
            }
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
            featureRow(text: "7-day free trial - card up front via Apple Pay")
            featureRow(text: "Cancel anytime in iOS Settings")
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
        case .student:       return "Student"
        case .family:        return "Family"
        case .familyPlusOne: return "Family +1 Kid"
        }
    }

    private var memberSummary: String {
        switch planTier {
        case .individual:    return "Just you · 1 account"
        case .student:       return "Just you · 1 account · .edu verification required"
        case .family:        return "Up to 4 accounts · 1–2 parents, up to 2 kids"
        case .familyPlusOne: return "Up to 5 accounts · 1–2 parents, up to 3 kids"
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
