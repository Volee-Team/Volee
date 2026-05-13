//
//  FamilySignupView.swift
//  Volee
//
//  Step that runs AFTER plan choice when the user picked Family or
//  Family +1. Collects:
//    • Parent's first + last name (DOB is collected later in the parent's
//      regular onboarding).
//    • A list of 1–3 kid first + last names. DOB is NOT collected here -
//      each kid runs their own onboarding (which captures DOB + tier
//      placement) the first time the parent taps their tile in the family
//      picker. Per CLAUDE.md → Family Plan: "Each kid runs their OWN
//      onboarding the first time someone taps their tile (deferred
//      placement - keeps signup short)."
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
///   - Dropped `dateOfBirth` - captured during the kid's own onboarding.
///   - Dropped the broken `Equatable` conformance that only compared IDs.
///     SwiftUI's @State change detection uses Array equality, which
///     delegates to element equality. With `==` returning true whenever
///     IDs match (regardless of name changes), SwiftUI thought the
///     array was unchanged after every keystroke and was skipping
///     view re-renders - which manifested as TextField content getting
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
    /// `parentIsPlaying` is the managing-parent toggle: true = parent
    /// will play tennis and run the normal onboarding; false = parent is
    /// just managing the family (no tennis identity, invisible to ladder
    /// + discovery + social).
    var onSubmit: (_ parentDisplayName: String, _ kids: [KidDraft], _ parentIsPlaying: Bool) -> Void

    @State private var parentFirstName: String = ""
    @State private var parentLastName: String  = ""
    @State private var parentIsPlaying: Bool   = true
    @State private var kids: [KidDraft] = [KidDraft()]
    @State private var showAddKidLimit: Bool = false

    /// Family caps: 4 PLAYING members total + up to 2 parents (any combo
    /// of playing/managing). With one parent the kid cap is therefore
    /// "4 minus the parent's playing seat" - i.e. 3 kids if the parent
    /// plays, 4 kids if the parent is managing-only. The DB trigger is
    /// the source of truth (tests/sql/family_members_cap.sql); this
    /// number is just a hint for the "Family is full" alert.
    private var maxKids: Int {
        parentIsPlaying ? 3 : 4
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

                    Button { onSubmit(parentDisplayName, kids, parentIsPlaying) } label: {
                        Text("Continue to Payment")
                    }
                    .buttonStyle(.voleePrimary)
                    .disabled(!canContinue)
                    .opacity(canContinue ? 1 : 0.5)
                    .padding(.top, 6)

                    Text("You'll review and confirm payment on the next screen. Cancel anytime in iOS Settings → Apple ID → Subscriptions.")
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
            // Family plans cap at 4 PLAYING members in any mix of
            // parents and kids. Managing parents are free seats and
            // don't count.
            if parentIsPlaying {
                Text("Up to 3 kids when you're playing too. Switch to \"Just managing\" to free up the 4th slot")
            } else {
                Text("Family plans cover up to 4 playing kids")
            }
        }
    }

    // MARK: - Sections

    /// Live count of playing members: parent (if playing) + each kid.
    /// Managing parents are FREE seats - they don't count toward the
    /// playing-member pricing tier. Kids are always playing at signup;
    /// there's no per-kid managing toggle.
    private var playingMemberCount: Int {
        (parentIsPlaying ? 1 : 0) + kids.count
    }

    private var headerCard: some View {
        // Family price scales with playing-member count: 2 = $10.99,
        // 3 = $14.99, 4 = $18.99. Updates live as the user toggles
        // "I'll play tennis" vs "Just managing" or adds/removes kids.
        let livePrice = (planTier == .family || planTier == .familyPlusOne)
            ? FamilyPlanTier.familyPrice(memberCount: playingMemberCount)
            : planTier.displayPrice

        return VStack(alignment: .leading, spacing: 6) {
            Text("Set up your family")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(Theme.text)
            Text("\(livePrice) · Up to 4 players on one subscription, in any mix of parents and kids. Parents can make manager accounts for their kids at no extra cost")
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

            // Managing-parent toggle. Default is "I'll play" so the
            // existing onboarding flow runs as before. Flipping to "Just
            // managing" sets profile.is_managing_parent + skips the
            // tennis-specific onboarding entirely - kids become the only
            // playing members of the family.
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    parentIsPlaying = true
                } label: {
                    roleRow(
                        title: "I'll play tennis",
                        subtitle: "You'll count towards the 4 people in the plan",
                        selected: parentIsPlaying
                    )
                }
                .buttonStyle(.haptic)

                Button {
                    parentIsPlaying = false
                } label: {
                    roleRow(
                        title: "I'm just managing the family",
                        subtitle: "You won't count towards the 4 people, just manage kids accounts and billing",
                        selected: !parentIsPlaying
                    )
                }
                .buttonStyle(.haptic)
            }
        }
    }

    /// Selectable card row used by the managing-parent picker. Filled
    /// purple when selected, neutral when not.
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

            // DOB + tier (ball type) both removed from signup - captured
            // during the kid's own onboarding on first tile-tap. Keeps
            // signup short.
            Text("They'll set their date of birth and pick their level the first time you tap their tile in the picker")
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
