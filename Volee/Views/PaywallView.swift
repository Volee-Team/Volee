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

    /// Promo code typed by the user (Tara 2026-05-16). v1 doesn't
    /// apply any discount - the value is recorded server-side via
    /// PromoCodeRepository when the user taps Subscribe so the team
    /// can see which codes are being entered. Empty input is allowed
    /// and skipped silently.
    @State private var promoCode: String = ""
    private let promoRepo = PromoCodeRepository()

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

                    promoCodeField

                    Button {
                        Task { await runPurchase() }
                    } label: {
                        HStack(spacing: 8) {
                            if purchasing {
                                ProgressView().tint(.white).scaleEffect(0.9)
                            } else {
                                Image(systemName: "applelogo").font(.system(size: 16, weight: .semibold))
                                Text("Subscribe · Pay with Apple Pay")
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

                    // Footer "$X/mo, billed monthly..." text removed
                    // 2026-05-16 (Tara) - same info already lives in
                    // the pricing card (price + cancel-anytime row) so
                    // the footer was redundant.
                    Spacer(minLength: 16)
                }
                }  // ScrollView
            }  // outer VStack (back-button header + content)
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
            // Coming-soon teaser. Bold + sparkles icon set it apart
            // from the everyday checkmark bullets so users read it as
            // "future upgrade" not "you have this today."
            featureRow(
                text: "DOUBLES LADDER COMING SUMMER 2026",
                icon: "sparkles",
                bold: true
            )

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
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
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

    @MainActor
    /// Promo code input. Optional - we don't apply a discount in v1,
    /// just capture what the user typed for the team to inspect via
    /// SQL. Empty / whitespace input is silently ignored downstream.
    private var promoCodeField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("PROMO CODE (OPTIONAL)")
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.0)
                .foregroundStyle(Theme.sub)

            TextField("Enter code", text: $promoCode)
                .font(.system(size: 15))
                .foregroundStyle(Theme.text)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .padding(14)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                )
        }
        .padding(.horizontal, 18)
    }

    private func runPurchase() async {
        purchasing = true
        defer { purchasing = false }
        purchaseError = nil

        // Record the promo code BEFORE invoking the StoreKit purchase
        // so we capture even the "user cancelled" / "purchase errored"
        // cases. Telemetry only - we don't block the purchase if the
        // INSERT fails (network blip, RLS hiccup, etc.). Fires only
        // when there's a real user id + the field isn't empty (the
        // repo handles the empty-string skip internally).
        if let uid = userId {
            try? await promoRepo.submit(
                userId: uid,
                code: promoCode,
                planTier: planTier.rawValue,
                memberCount: memberCount
            )
        }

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
