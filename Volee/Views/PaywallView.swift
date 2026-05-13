//
//  PaywallView.swift
//  Volee
//
//  StoreKit 2 paywall. During beta this is MOCKED - tapping "Subscribe"
//  succeeds immediately without actually charging anyone, because
//  family_groups.subscription_status defaults to 'active' and we won't
//  flip to 'expired' until Phase 3 wires App Store Server Notifications.
//
//  To go live:
//    1. Configure products in App Store Connect with the IDs from
//       FamilyPlanTier.storeKitProductID.
//    2. Add a `Volee/Volee.storekit` file with the same products so the
//       simulator can test purchases without hitting Apple servers.
//    3. Delete the `mockPurchase` branch below; replace with the real
//       `Product.products(for:).first?.purchase()` flow.
//
//  No free trial. Tara 2026-05-13: stripped the 7-day trial copy and
//  intro offer. Subscription starts on purchase.
//
//  See CLAUDE.md → Family Plan & Subscriptions → "Payment".
//

import SwiftUI

struct PaywallView: View {
    let planTier: FamilyPlanTier
    /// For family plans this is the count of PLAYING members (parent +
    /// kids who play). For solo plans always 1. FamilySignupView passes
    /// the live count from the headerCard so the paywall total matches
    /// what the user just saw.
    let memberCount: Int
    /// Fired when the user successfully completes payment (or the mock).
    var onPurchased: () -> Void

    @State private var purchasing = false
    @State private var purchaseError: String?

    private var totalPriceLabel: String {
        // Family scales with playing members; individual is flat.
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
                        Task { await mockPurchase() }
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

                    Text("BETA: Payment is mocked for now. No card will be charged. Real Apple Pay flow lands at launch.")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.gold)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)

                    Text("\(totalPriceLabel), billed monthly. Cancel anytime in iOS Settings → Apple ID → Subscriptions. If you don't subscribe, your account stays in browse-only mode.")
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
        case .individual:    return "Just you · 1 account"
        case .family:        return "Up to 4 playing members · any mix of parents and kids"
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
    private func mockPurchase() async {
        purchasing = true
        defer { purchasing = false }
        purchaseError = nil
        // Simulate network latency so the UI doesn't feel suspiciously
        // instant in beta. ~600ms matches a real StoreKit purchase.
        try? await Task.sleep(for: .milliseconds(600))
        Haptics.notification(.success)
        onPurchased()
    }
}
