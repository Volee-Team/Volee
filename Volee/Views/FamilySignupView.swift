//
//  FamilySignupView.swift
//  Volee
//
//  Family signup form. After PlanChoiceView, before PaywallView.
//
//  Tara 2026-05-05 spec:
//    • $109.99 covers up to 4 accounts total. Any combo — 4 kids, 1 adult
//      + 3 kids, etc. The owner is one of the 4.
//    • The owner can opt out of having a tennis account ("just managing
//      the family") via a checkbox here. Sets profiles.is_managing_parent.
//      Manager owners skip the OnboardingView ladder-placement flow and
//      never appear on a ladder.
//    • Kids are set up FULLY here — first name, last name, DOB, gender
//      (Boys/Girls), ball type (Orange/Green/Yellow). No deferred
//      first-tap onboarding.
//
//  On submit, the form holds the data in memory and routes to the
//  paywall. After payment lands, ContentView creates the family_groups
//  row, then loops through the kids list calling
//  FamilyRepository.addKid for each. The kid's tier is derived from
//  ball type by the create_family_kid edge function.
//

import SwiftUI

/// In-memory model for a kid being added at signup.
struct KidDraft: Identifiable {
    let id = UUID()
    var firstName: String = ""
    var lastName: String  = ""
    /// Default = ~10 years old, in the middle of the green/yellow band.
    /// Parent edits inline if needed.
    var dateOfBirth: Date = Calendar.current.date(byAdding: .year, value: -10, to: Date()) ?? Date()
    var gender: String   = "Boys"   // "Boys" | "Girls"
    var ballType: String = "Green"  // "Orange" | "Green" | "Yellow"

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

/// Bundle the form output so ContentView gets a single value (cleaner
/// than a 3-arg closure).
struct FamilySignupOutcome {
    let parentDisplayName: String
    let isManagingParent: Bool
    let kids: [KidDraft]
}

struct FamilySignupView: View {
    let planTier: FamilyPlanTier
    var onSubmit: (FamilySignupOutcome) -> Void

    @State private var parentFirstName: String = ""
    @State private var parentLastName: String  = ""
    @State private var isManagingParent: Bool  = false
    @State private var kids: [KidDraft]        = [KidDraft()]
    @State private var showFullAlert: Bool     = false

    /// Max accounts in the family group. Plan cap is 4 ($109.99) or 5
    /// (+$15 add-on). Owner is account #1, so max kids = cap - 1.
    private var maxAccounts: Int {
        planTier == .familyPlusOne ? 5 : 4
    }
    private var maxKids: Int { maxAccounts - 1 }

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

                    Button { onSubmit(outcome) } label: {
                        Text("Continue to Payment")
                    }
                    .buttonStyle(.voleePrimary)
                    .disabled(!canContinue)
                    .opacity(canContinue ? 1 : 0.5)
                    .padding(.top, 6)

                    Text("You can cancel anytime in iOS Settings, Apple ID, Subscriptions.")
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
        .alert("Family is full", isPresented: $showFullAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Your plan covers \(maxAccounts) accounts total, including yours. Remove someone or upgrade to add more.")
        }
    }

    private var outcome: FamilySignupOutcome {
        FamilySignupOutcome(
            parentDisplayName: parentDisplayName,
            isManagingParent: isManagingParent,
            kids: kids
        )
    }

    // MARK: - Sections

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Set up your family")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(Theme.text)
            Text("\(planTier.displayPrice). 7-day free trial. Up to \(maxAccounts) accounts on one subscription.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var parentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("YOU")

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

            // Managing-parent checkbox. Tara: "make a way for the parent
            // to NOT NEED TO MAKE A TENNIS ACCOUNT."
            Button {
                isManagingParent.toggle()
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: isManagingParent ? "checkmark.square.fill" : "square")
                        .font(.system(size: 18))
                        .foregroundStyle(isManagingParent ? Theme.purple : Theme.sub)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("I'm just managing the family")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        Text("No tennis account for me. I won't appear on any ladder. I'll only manage the kids' accounts.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(isManagingParent ? Theme.purple.opacity(0.08) : Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(isManagingParent ? Theme.purple.opacity(0.4) : Theme.gold.opacity(0.4), lineWidth: 1)
                )
            }
            .buttonStyle(.haptic)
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
                        showFullAlert = true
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
                Text("\(kids.count) of \(maxKids)")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
            }
        }
    }

    @ViewBuilder
    private func kidCard(kid: Binding<KidDraft>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Kid \((kids.firstIndex(where: { $0.id == kid.wrappedValue.id }) ?? 0) + 1)")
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

            // Names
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

            // DOB
            VStack(alignment: .leading, spacing: 4) {
                Text("Date of birth")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                let dobLowerBound: Date = Calendar.current.date(byAdding: .year, value: -25, to: Date()) ?? Date()
                DatePicker(
                    "",
                    selection: kid.dateOfBirth,
                    in: dobLowerBound...Date(),
                    displayedComponents: .date
                )
                .labelsHidden()
                .datePickerStyle(.compact)
                .tint(Theme.purple)
            }

            // Gender (Boys / Girls)
            VStack(alignment: .leading, spacing: 6) {
                Text("Ladder")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                Picker("Ladder", selection: kid.gender) {
                    Text("Boys").tag("Boys")
                    Text("Girls").tag("Girls")
                }
                .pickerStyle(.segmented)
            }

            // Ball type (Orange / Green / Yellow)
            VStack(alignment: .leading, spacing: 6) {
                Text("Ball")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                Picker("Ball", selection: kid.ballType) {
                    Text("Orange").tag("Orange")
                    Text("Green").tag("Green")
                    Text("Yellow").tag("Yellow")
                }
                .pickerStyle(.segmented)
            }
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
