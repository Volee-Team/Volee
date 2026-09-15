//
//  FamilySignupView.swift
//  Volee
//
//  Step that runs AFTER plan choice when the user picked Family. Collects:
//    • Parent's first + last name
//    • Whether the parent will play tennis or just manage the family
//    • How many kids the family will have (stepper)
//
//  No kid names / DOBs / placement here - the sequential KidSetupCarousel
//  collects all of that per kid AFTER the paywall + parent onboarding,
//  so by the time the user lands on MainView every kid is fully set up
//  (no more "open the picker, tap a tile, run onboarding for that kid").
//
//  Tara 2026-05-13:
//    "The parent just puts in their name and whether theyre playing or
//     not, then they choose 2-4 kids (depending on how many parents
//     there are and if theyre playing) ---> then after that youll set
//     up the profile sequentially for the parent(s), then the kid(s) -
//     so everything is set up by the time youre done with all that and
//     enter the app, no more going back to set up ur kids."
//

import SwiftUI

/// Lightweight model preserved for back-compat with FamilyManagementView
/// and AddKidSheet (which still use it for the single-kid add path).
/// FamilySignupView itself no longer produces KidDrafts - the carousel
/// collects each kid's info one screen at a time and calls addKid
/// directly per kid.
struct KidDraft: Identifiable {
    let id = UUID()
    var firstName: String = ""
    var lastName: String  = ""
    var ballType: String? = nil

    var displayName: String {
        let f = firstName.trimmingCharacters(in: .whitespaces)
        let l = lastName.trimmingCharacters(in: .whitespaces)
        return [f, l].filter { !$0.isEmpty }.joined(separator: " ")
    }

    var isValid: Bool {
        !firstName.trimmingCharacters(in: .whitespaces).isEmpty
        && !lastName.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

struct FamilySignupView: View {
    let planTier: FamilyPlanTier

    /// Optional back-to-PlanChoice handler. When supplied, renders a
    /// chevron + "Back" pill at the top-left so the user can return
    /// to the plan picker without force-quitting. Tara 2026-05-15:
    /// previously no back affordance existed - users were stuck on
    /// this screen once they picked Family.
    var onBack: (() -> Void)? = nil

    /// Fired when the form is filled and the user taps Continue. Caller
    /// routes to the paywall, then to the parent onboarding flow, then
    /// to the KidSetupCarousel for `kidCount` kids in sequence.
    var onSubmit: (_ parentDisplayName: String, _ kidCount: Int, _ parentIsPlaying: Bool) -> Void

    @State private var parentFirstName: String = ""
    @State private var parentLastName: String  = ""
    @State private var parentIsPlaying: Bool   = true
    @State private var kidCount: Int           = 1

    /// Family caps (Tara 2026-05-15): 5 PLAYING members total + up to 2
    /// parents (any combo of playing/managing). With one parent the kid
    /// cap is therefore "5 minus the parent's playing seat" - 4 kids if
    /// the parent plays, 5 kids if the parent is managing-only. The DB
    /// trigger is the source of truth (tests/sql/family_members_cap.sql).
    private var maxKids: Int {
        parentIsPlaying ? 4 : 5
    }

    /// Minimum kids. A managing-parent family needs at least one playing
    /// member (the family plan is meaningless otherwise); a playing-parent
    /// family is fine with 0 kids (just upgrading from Individual).
    private var minKids: Int {
        // Family plan minimum = 2 PLAYING members total. So:
        //   * Playing parent + kids: parent counts as 1 → need ≥ 1 kid.
        //   * Managing parent (free seat, doesn't count): need ≥ 2 kids
        //     to hit the 2-playing-member floor (Tara 2026-05-14).
        // The floor is a PRICING rule: without it a managing parent could
        // create a family of one kid, which is an individual plan paid at
        // family rates. That reasoning only holds while there IS a price.
        //
        // In free mode it stops being a pricing rule and becomes a made-up
        // restriction on a perfectly real family -- one parent, one kid
        // (Kat 07/28: "the current flow starts at 2, forcing me to add two
        // kids"). So the floor now follows the price.
        //
        // If subscriptions come back, manager + 1 kid needs a 1-player
        // price point, or this floor comes back with them.
        // Kat 2026-09-15: the three shapes are one adult who plays, one
        // adult who plays with 1+ kids, and one non-playing manager with
        // 1+ kids. Manager + 1 kid must always be allowed, billing or not.
        return 1
    }

    private var parentDisplayName: String {
        let f = parentFirstName.trimmingCharacters(in: .whitespaces)
        let l = parentLastName.trimmingCharacters(in: .whitespaces)
        return [f, l].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private var canContinue: Bool {
        !parentFirstName.trimmingCharacters(in: .whitespaces).isEmpty
        && !parentLastName.trimmingCharacters(in: .whitespaces).isEmpty
        && kidCount >= minKids
        && kidCount <= maxKids
    }

    var body: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    // Back to PlanChoice. Same chevron pill PaywallView
                    // uses (Tara 2026-05-15: "the same back button should
                    // be on both plans").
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
                        .padding(.bottom, -8)
                    }

                    headerCard
                    parentSection
                    kidsCountSection

                    Button { onSubmit(parentDisplayName, clampedKidCount, parentIsPlaying) } label: {
                        Text(Subscription.subscriptionsRequired ? "Continue to Payment" : "Continue")
                    }
                    .buttonStyle(.voleePrimary)
                    .disabled(!canContinue)
                    .opacity(canContinue ? 1 : 0.5)
                    .padding(.top, 6)

                    if Subscription.subscriptionsRequired {
                        Text("You'll review and confirm payment on the next screen. You can cancel anytime in iOS Settings → Apple ID → Subscriptions")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.sub.opacity(0.85))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Free — no payment, no subscription. Set up your family and start playing.")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.sub.opacity(0.85))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 36)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        // Re-clamp when the parent toggles managing - going from "playing"
        // (max 3 kids) to "managing" (max 4 kids) is fine. Going the
        // other way could leave kidCount above the new max.
        .onChange(of: parentIsPlaying) { _, _ in
            kidCount = clampedKidCount
        }
    }

    private var clampedKidCount: Int {
        max(minKids, min(kidCount, maxKids))
    }

    // MARK: - Sections

    /// Live count of playing members: parent (if playing) + each kid.
    /// Managing parents are FREE seats - they don't count toward the
    /// pricing tier. Kids in this signup flow are always playing
    /// (no per-kid managing toggle).
    private var playingMemberCount: Int {
        (parentIsPlaying ? 1 : 0) + clampedKidCount
    }

    private var headerCard: some View {
        // Pricing scales with playing-member count: 2 = $10.99,
        // 3 = $14.99, 4 = $18.99 (Tara 2026-05-13/14). Updates live as
        // the user taps the +/- stepper or flips the managing-parent
        // toggle.
        //
        // Header copy restructured 2026-05-14 (Tara) to spell out the
        // pricing tiers + show example compositions so the user
        // understands "any mix" before paying.
        let livePrice = (planTier == .family)
            ? FamilyPlanTier.familyPrice(memberCount: playingMemberCount)
            : planTier.displayPrice

        return VStack(alignment: .leading, spacing: 10) {
            Text("Set up your family")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(Theme.text)

            if Subscription.subscriptionsRequired {
                Text("\(livePrice) selected based on the family below")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.purple)

                VStack(alignment: .leading, spacing: 4) {
                    Text("PRICING PLANS")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(Theme.sub)
                        .tracking(1.2)
                    pricingRow("2 players", price: "$10.99 / mo", emphasize: playingMemberCount == 2)
                    pricingRow("3 players", price: "$14.99 / mo", emphasize: playingMemberCount == 3)
                    pricingRow("4 players", price: "$18.99 / mo", emphasize: playingMemberCount == 4)
                    pricingRow("5 players", price: "$22.99 / mo", emphasize: playingMemberCount == 5)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.gold.opacity(0.35), lineWidth: 1))
            }
        }
    }

    /// Single row in the PRICING PLANS table inside the header card.
    /// `emphasize` highlights the currently-applicable tier.
    @ViewBuilder
    private func pricingRow(_ label: String, price: String, emphasize: Bool) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13, weight: emphasize ? .semibold : .regular))
                .foregroundStyle(emphasize ? Theme.purple : Theme.text)
            Spacer()
            Text(price)
                .font(.system(size: 13, weight: emphasize ? .semibold : .regular))
                .foregroundStyle(emphasize ? Theme.purple : Theme.text)
        }
    }

    private var parentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            // "PARENT" → "MEMBER 1 (YOU)" 2026-05-16 (Tara): drop the
            // parent/kid framing so a family can be any mix - two
            // adults, two kids, three adults + one kid, etc. The
            // submitter is always Member 1 (real auth + payment);
            // everyone else is a managed sub-account.
            sectionHeader("MEMBER 1 (YOU)")

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("First name")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                        .tracking(1.0)
                    TextField("First", text: $parentFirstName)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .padding(12)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.4), lineWidth: 1))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Last name")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                        .tracking(1.0)
                    TextField("Last", text: $parentLastName)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .padding(12)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.4), lineWidth: 1))
                }
            }

            // Owner role toggle. "Managing only" = pay + administer
            // without playing yourself (doesn't count toward the
            // playing-member pricing tier).
            VStack(alignment: .leading, spacing: 8) {
                Button { parentIsPlaying = true } label: {
                    roleRow(
                        title: "I'll play tennis",
                        subtitle: "You count as a playing member of the family",
                        selected: parentIsPlaying
                    )
                }
                .buttonStyle(.haptic)

                Button { parentIsPlaying = false } label: {
                    roleRow(
                        title: "I'm just managing",
                        subtitle: "You won't count as a player - just manage accounts and billing for the family",
                        selected: !parentIsPlaying
                    )
                }
                .buttonStyle(.haptic)
            }
        }
    }

    @ViewBuilder
    private func roleRow(title: String, subtitle: String, selected: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 16))
                .foregroundStyle(selected ? Theme.purple : Theme.sub)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.sub.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Theme.purple.opacity(0.10) : Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12).stroke(
                selected ? Theme.purple.opacity(0.5) : Theme.gold.opacity(0.35),
                lineWidth: 1
            )
        )
    }

    /// "How many kids?" stepper. Replaces the per-kid name-entry list -
    /// kid info is collected sequentially after payment in the
    /// KidSetupCarousel.
    private var kidsCountSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            // "KIDS" → "OTHER MEMBERS" 2026-05-16 (Tara), and back to
            // kids 2026-09-08: Kat 07/28 (#03/#07) ruled that anyone 18+
            // needs their own account, and OnboardingView now refuses an
            // adult DOB in this carousel. So the stepper counts under-18s,
            // and the label should say so before the parent hits that wall.
            sectionHeader("KIDS (UNDER 18)")

            HStack(spacing: 14) {
                Button {
                    if kidCount > minKids { kidCount -= 1 }
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(kidCount > minKids ? Theme.purple : Theme.sub.opacity(0.3))
                }
                .buttonStyle(.haptic)
                .disabled(kidCount <= minKids)

                VStack(spacing: 0) {
                    Text("\(kidCount)")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .frame(minWidth: 36)
                    Text(kidCount == 1 ? "kid" : "kids")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub)
                }

                Button {
                    if kidCount < maxKids { kidCount += 1 }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(kidCount < maxKids ? Theme.purple : Theme.sub.opacity(0.3))
                }
                .buttonStyle(.haptic)
                .disabled(kidCount >= maxKids)

                Spacer()
            }
            .padding(14)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))

            // Helper text removed 2026-05-16 (Tara): the "Up to 3 kids…"
            // range hint and the "You'll pick each kid's name and
            // ladder…starting tier" explainer were redundant with the
            // stepper caps + the carousel itself doing the talking on the
            // next screen.
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Theme.sub)
            .tracking(1.2)
    }
}
