//
//  FamilySignupView.swift
//  Volee
//
//  Step that runs AFTER plan choice when the user picked Family or
//  Family +1. Collects:
//    • Parent's first + last name (DOB is collected later in the parent's
//      regular onboarding).
//    • A list of 1–3 kid first + last names. DOB is NOT collected here —
//      each kid runs their own onboarding (which captures DOB + tier
//      placement) the first time the parent taps their tile in the family
//      picker. Per CLAUDE.md → Family Plan: "Each kid runs their OWN
//      onboarding the first time someone taps their tile (deferred
//      placement — keeps signup short)."
//    • The plan tier dictates the cap: 'family' = up to 2 kids,
//      'family_plus_one' = up to 3.
//
//  On submit, the form holds the data in memory and routes the user
//  to the paywall. After payment lands, ContentView creates the
//  family_groups row, then loops through the kids list calling
//  FamilyRepository.addKid for each. addKid passes nil for DOB.
//

import SwiftUI

/// In-memory model for a kid being added at signup. Matches the columns
/// the create_family_kid edge function needs (minus the family_id, which
/// we don't have yet at form-time).
///
/// 2026-05-04 changes:
///   - Dropped `dateOfBirth` — captured during the kid's own onboarding.
///   - Dropped the broken `Equatable` conformance that only compared IDs.
///     SwiftUI's @State change detection uses Array equality, which
///     delegates to element equality. With `==` returning true whenever
///     IDs match (regardless of name changes), SwiftUI thought the
///     array was unchanged after every keystroke and was skipping
///     view re-renders — which manifested as TextField content getting
///     wiped when the user switched focus between fields. Identifiable
///     alone is enough for ForEach; we don't need == on KidDraft.
struct KidDraft: Identifiable {
    let id = UUID()
    var firstName: String = ""
    var lastName: String  = ""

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
    /// Fired when the form is fully filled and the user taps Continue.
    /// Caller routes to the paywall and persists the drafts so they can
    /// be flushed to the DB after payment confirms. `parentDisplayName`
    /// is "First Last" assembled from the two fields below.
    var onSubmit: (_ parentDisplayName: String, _ kids: [KidDraft]) -> Void

    @State private var parentFirstName: String = ""
    @State private var parentLastName: String  = ""
    @State private var kids: [KidDraft] = [KidDraft()]
    @State private var showAddKidLimit: Bool = false

    private var maxKids: Int {
        planTier == .familyPlusOne ? 3 : 2
    }

    private var parentDisplayName: String {
        let f = parentFirstName.trimmingCharacters(in: .whitespaces)
        let l = parentLastName.trimmingCharacters(in: .whitespaces)
        return [f, l].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private var canContinue: Bool {
        !parentFirstName.trimmingCharacters(in: .whitespaces).isEmpty
        && !parentLastName.trimmingCharacters(in: .whitespaces).isEmpty
        && !kids.isEmpty
        && kids.allSatisfy { $0.isValid }
    }

    var body: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    headerCard

                    parentSection

                    kidsSection

                    Button { onSubmit(parentDisplayName, kids) } label: {
                        Text("Continue to Payment")
                    }
                    .buttonStyle(.voleePrimary)
                    .disabled(!canContinue)
                    .opacity(canContinue ? 1 : 0.5)
                    .padding(.top, 6)

                    Text("You'll review and confirm payment on the next screen. After your trial, you can cancel anytime in iOS Settings → Apple ID → Subscriptions.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub.opacity(0.85))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 36)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .alert("Family is full", isPresented: $showAddKidLimit) {
            Button("OK", role: .cancel) { }
        } message: {
            if planTier == .family {
                Text("This plan covers up to 2 kids. Add the +1 kid upgrade ($15/year) at checkout to add a 3rd.")
            } else {
                Text("This plan covers up to 3 kids.")
            }
        }
    }

    // MARK: - Sections

    private var headerCard: some View {
        // Live price label — recalculates as the parent adds/removes
        // kid rows so the user can see the cost grow without leaving
        // this screen. 1 parent + kids.count = total family members.
        // Falls back to the tier's static `displayPrice` when the
        // tier isn't a family plan (defensive — this screen only
        // shows for family plans today, but the helper would otherwise
        // mis-anchor at the 2-person price for, say, the student tier).
        let memberCount = 1 + kids.count
        let livePrice: String = (planTier == .family || planTier == .familyPlusOne)
            ? FamilyPlanTier.familyPrice(memberCount: memberCount)
            : planTier.displayPrice

        return VStack(alignment: .leading, spacing: 6) {
            Text("Set up your family")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(Theme.text)
            Text("\(livePrice) · 7-day free trial. We'll create accounts for each kid you list. Their usernames + passwords are picked AFTER payment lands.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var parentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("PARENT")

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

            Text("You'll set your DOB and ladder placement on the next screens.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.sub.opacity(0.8))
        }
    }

    private var kidsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("KIDS")

            ForEach($kids) { $kid in
                kidCard(kid: $kid)
            }

            HStack(spacing: 8) {
                Button {
                    if kids.count < maxKids {
                        kids.append(KidDraft())
                    } else {
                        showAddKidLimit = true
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle.fill")
                        Text("Add another kid")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 12)
                    .foregroundStyle(Theme.purple)
                    .background(Theme.purple.opacity(0.10))
                    .clipShape(Capsule())
                }
                .buttonStyle(.haptic)

                Spacer()
                Text("\(kids.count) / \(maxKids)")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
            }
        }
    }

    @ViewBuilder
    private func kidCard(kid: Binding<KidDraft>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Kid #\((kids.firstIndex(where: { $0.id == kid.wrappedValue.id }) ?? 0) + 1)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                    .tracking(1.0)
                Spacer()
                if kids.count > 1 {
                    Button {
                        kids.removeAll { $0.id == kid.wrappedValue.id }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.terracotta)
                    }
                    .buttonStyle(.haptic)
                }
            }

            HStack(spacing: 8) {
                TextField("First", text: kid.firstName)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .padding(10)
                    .background(Theme.bg)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.gold.opacity(0.35), lineWidth: 1))

                TextField("Last", text: kid.lastName)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .padding(10)
                    .background(Theme.bg)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.gold.opacity(0.35), lineWidth: 1))
            }

            // DOB removed 2026-05-04 — captured during the kid's own
            // onboarding on first tile-tap (see CLAUDE.md → Family Plan).
            Text("They'll set their date of birth and ladder placement the first time you tap their tile in the picker.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.sub.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.4), lineWidth: 1))
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Theme.sub)
            .tracking(1.2)
    }
}
