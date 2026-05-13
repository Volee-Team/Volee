//
//  PlanChoiceView.swift
//  Volee
//
//  Step that runs right after the auth account is created and BEFORE
//  the regular onboarding flow. The user picks a plan tier and either
//  continues into solo onboarding (individual) or branches into the
//  family signup flow.
//
//  See CLAUDE.md → Family Plan & Subscriptions for the pricing table.
//

import SwiftUI

struct PlanChoiceView: View {
    /// Called with the chosen tier. ContentView routes accordingly:
    ///   - .individual → existing OnboardingView
    ///   - .family / .familyPlusOne → FamilySignupView
    var onChoose: (FamilyPlanTier) -> Void

    @State private var selected: FamilyPlanTier? = nil

    var body: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 22) {
                    Spacer(minLength: 24)

                    VStack(spacing: 8) {
                        Image("VLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 88, height: 88)
                        Text("Pick your plan")
                            .font(.voleeWordmark(size: 28))
                            .foregroundStyle(Theme.text)
                        Text("Monthly subscription via Apple Pay, cancel anytime")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sub)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }

                    VStack(spacing: 12) {
                        planCard(
                            tier: .family,
                            title: "Family",
                            badge: "Most popular",
                            blurb: "Up to 4 players on one subscription, in any mix of parents and kids",
                            details: [
                                "Parents can make manager accounts for their kids at no extra cost",
                                "One parent pays, kids never do"
                            ],
                            tint: Theme.purple
                        )

                        planCard(
                            tier: .individual,
                            title: "Individual",
                            badge: nil,
                            blurb: "Just you, full access",
                            details: ["Switch to Family later from Settings"],
                            tint: Theme.gold
                        )
                    }
                    .padding(.horizontal, 18)

                    Button {
                        if let s = selected { onChoose(s) }
                    } label: {
                        Text("Continue")
                    }
                    .buttonStyle(.voleePrimary)
                    .padding(.horizontal, 18)
                    .disabled(selected == nil)
                    .opacity(selected == nil ? 0.5 : 1)

                    Text("You can switch plans later - but if you go from Family back to Single, the extra accounts lose access at the end of the billing period.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 28)
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    @ViewBuilder
    private func planCard(
        tier: FamilyPlanTier,
        title: String,
        badge: String?,
        blurb: String,
        details: [String],
        tint: Color
    ) -> some View {
        let isSelected = selected == tier
        Button {
            withAnimation(.spring(duration: 0.25)) { selected = tier }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(isSelected ? .white : Theme.text)
                    if let badge {
                        Text(badge)
                            .font(.system(size: 10, weight: .heavy))
                            .tracking(0.5)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(isSelected ? .white.opacity(0.18) : tint.opacity(0.18))
                            .foregroundStyle(isSelected ? .white : tint)
                            .clipShape(Capsule())
                    }
                    Spacer()
                    // Family scales with playing-member count; the
                    // PlanChoiceView is pre-signup so we show "starting at"
                    // until they pick kids in FamilySignupView.
                    Text(priceLabel(for: tier))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(isSelected ? .white : Theme.text)
                }
                Text(blurb)
                    .font(.system(size: 13))
                    .foregroundStyle(isSelected ? .white.opacity(0.92) : Theme.text.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(details, id: \.self) { detail in
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(isSelected ? .white.opacity(0.9) : tint)
                        Text(detail)
                            .font(.system(size: 12))
                            .foregroundStyle(isSelected ? .white.opacity(0.9) : Theme.sub)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? tint : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(isSelected ? tint : Theme.gold.opacity(0.45),
                            lineWidth: isSelected ? 0 : 1)
            )
        }
        .buttonStyle(.haptic)
    }

    /// Family plan price scales by # of playing members; on this view the
    /// user hasn't picked kids yet so we render the floor as "Starting at
    /// $10.99 / mo". Individual stays flat.
    private func priceLabel(for tier: FamilyPlanTier) -> String {
        switch tier {
        case .family, .familyPlusOne:
            return "Starting at \(tier.displayPrice)"
        case .individual:
            return tier.displayPrice
        }
    }
}
