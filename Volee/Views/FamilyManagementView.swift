//
//  FamilyManagementView.swift
//  Volee
//
//  Settings sheet for the family plan. Shows current family state and
//  lets the owner create a family, see members, add a kid (real, via
//  the create_family_kid edge function), or remove a kid.
//

import SwiftUI

struct FamilyManagementView: View {
    @ObservedObject var auth: AuthViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var family: FamilyGroup?
    @State private var members: [FamilyMemberSlot] = []
    @State private var loading = true
    @State private var loadError: String?
    @State private var creating = false
    /// Presents the family picker so a kid can switch back to the parent
    /// account (which then re-authenticates with their password). The
    /// picker also lets a parent switch into a kid; both directions go
    /// through the same view.
    @State private var showFamilyPicker = false

    // Add-kid sheet state
    @State private var showAddKidSheet = false
    @State private var pendingRemoval: FamilyMemberSlot?

    private let repo = FamilyRepository()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(title: "Family Plan", leading: { VoleeBackButton { dismiss() } })

                ScrollView {
                    VStack(spacing: 16) {
                        if loading {
                            ProgressView("Loading family…")
                                .padding(.top, 60)
                        } else if let f = family {
                            statusCard(f)
                            membersCard
                            // Owner sees the Add Kid affordance. Kid sees
                            // a "Switch to parent" CTA that opens the
                            // family picker - the kid can't add other
                            // kids (server-gated to family owner).
                            if isCurrentUserOwner {
                                addMemberCard
                            } else {
                                switchToParentCard
                            }
                        } else {
                            emptyState
                        }
                        if let loadError {
                            Text(loadError)
                                .font(.system(size: 13))
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal)
                        }
                        Spacer(minLength: 80)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                }
            }
            .background(Theme.bgGradient.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .task { await load() }
            .sheet(isPresented: $showAddKidSheet) {
                if let f = family, let ownerId = auth.userId {
                    AddKidSheet(familyId: f.id, ownerId: ownerId) {
                        Task { await load() }   // refresh roster after add
                    }
                }
            }
            // Family picker - surfaced from switchToParentCard when a kid
            // wants to bounce back to the parent account. Picker handles
            // the actual sign-out + AuthView routing internally. Wrapped
            // in NavigationStack here because the picker no longer
            // wraps itself (see FamilyPickerView body comment).
            .sheet(isPresented: $showFamilyPicker) {
                NavigationStack {
                    FamilyPickerView(auth: auth) {
                        showFamilyPicker = false
                    }
                }
            }
            .alert(item: $pendingRemoval) { slot in
                Alert(
                    title: Text("Remove \(slot.profile.display_name)?"),
                    message: Text("They'll lose access on their next launch. Their match history and rank stay on their account in case you re-add them later."),
                    primaryButton: .destructive(Text("Remove")) {
                        Task { await remove(slot: slot) }
                    },
                    secondaryButton: .cancel()
                )
            }
        }
    }

    // MARK: - Sections

    private func statusCard(_ f: FamilyGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "person.3.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Theme.purple)
                VStack(alignment: .leading, spacing: 2) {
                    Text(f.name?.isEmpty == false ? f.name! : "Your Family")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text(statusLine(f))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                }
                Spacer()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.4), lineWidth: 1))
    }

    private func statusLine(_ f: FamilyGroup) -> String {
        let count = members.count
        let plan: String = {
            switch f.subscription_status {
            case "active":  return "Family plan · active"
            case "expired": return "Family plan · expired"
            default:        return "Family plan"
            }
        }()
        return "\(plan) · \(count) member\(count == 1 ? "" : "s")"
    }

    private var membersCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("MEMBERS")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .tracking(1.2)

            VStack(spacing: 6) {
                ForEach(members) { slot in
                    memberRow(slot)
                }
            }
        }
    }

    @ViewBuilder
    private func memberRow(_ slot: FamilyMemberSlot) -> some View {
        let isMe = slot.profile.id == auth.userId
        // Tara 2026-05-14: tapping a kid row in Manage Family should
        // open the picker so you can switch into that profile. Was
        // previously a static row with no tap target. Tapping your
        // OWN row is a no-op (you're already that profile).
        HStack(spacing: 12) {
            Button {
                guard !isMe else { return }
                showFamilyPicker = true
            } label: {
                HStack(spacing: 12) {
                    AvatarView(url: slot.profile.avatar_url, size: 36, name: slot.profile.display_name)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(slot.profile.display_name + (isMe ? " · You" : ""))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        Text(slot.member.role.capitalized)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                    }
                    Spacer()
                    if !isMe {
                        Image(systemName: "arrow.right.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.purple.opacity(0.7))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.haptic)
            .disabled(isMe)

            // Owner can remove kids only - not themselves, not other parents.
            // Outside the outer button so its tap target is independent.
            if !isMe, slot.member.role == "kid", let me = members.first(where: { $0.profile.id == auth.userId }), me.member.role == "owner" {
                Button {
                    pendingRemoval = slot
                } label: {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.terracotta)
                }
                .buttonStyle(.haptic)
            }
        }
        .padding(10)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.3), lineWidth: 1))
    }

    /// Card shown to a kid in place of the Add Kid button. Explains why
    /// they can't add directly and offers the picker as the path back to
    /// the parent account. Tapping the picker tile signs the kid out and
    /// the parent re-authenticates.
    @ViewBuilder
    private var switchToParentCard: some View {
        let ownerName = members.first(where: { $0.member.role == "owner" })?.profile.display_name ?? "the parent"
        Button {
            showFamilyPicker = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.badge.key.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.purple)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Only \(ownerName) can manage the family")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text("Tap to switch to their account")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.sub)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.4), lineWidth: 1))
        }
        .buttonStyle(.haptic)
    }

    @ViewBuilder
    private var addMemberCard: some View {
        let canAdd = canAddKid
        Button {
            if canAdd { showAddKidSheet = true }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(canAdd ? Theme.purple : Theme.sub)
                Text("Add a kid")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(canAdd ? Theme.text : Theme.sub)
                Spacer()
                Text(canAdd ? "" : capReachedMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.sub)
                    .multilineTextAlignment(.trailing)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.4), lineWidth: 1))
        }
        .buttonStyle(.haptic)
        .disabled(!canAdd)
        .opacity(canAdd ? 1.0 : 0.6)
    }

    private var canAddKid: Bool {
        guard let f = family else { return false }
        // 2026-05-12 cap rules (any-combo): up to 4 playing members + up
        // to 2 parents (playing or managing). A new kid is always
        // playing, so we check whether adding one more would push the
        // playing count past 4. The DB trigger is the source of truth
        // (tests/sql/family_members_cap.sql); this is just the UX gate.
        let playingCount = members.filter { $0.member.isPlaying }.count
        switch f.plan_tier {
        case "family", "family_plus_one":
            return playingCount < 4
        default:
            return false
        }
    }

    /// True when the currently signed-in user owns this family. Drives the
    /// Add Kid + remove-kid affordances - both are server-side gated to
    /// the owner, so showing them to a kid would just produce a 403 alert
    /// later. We replace the Add Kid card with a "switch to parent" CTA.
    private var isCurrentUserOwner: Bool {
        guard let f = family, let uid = auth.userId else { return false }
        return f.owner_id == uid
    }

    private var capReachedMessage: String {
        guard let f = family else { return "" }
        switch f.plan_tier {
        case "family", "family_plus_one":
            return "Cap is 4 playing members"
        default:
            return "Solo plan"
        }
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            Image(systemName: "house.fill")
                .font(.system(size: 38))
                .foregroundStyle(Theme.purple.opacity(0.7))
                .padding(.top, 24)

            VStack(spacing: 6) {
                Text("You're on the Single plan")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text("Switch to Family to cover up to 4 playing members + 2 parents on one subscription. Each player keeps their own ladder rank and history.")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.sub)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
            }

            Button {
                Task { await createFamily() }
            } label: {
                if creating {
                    ProgressView().tint(.white)
                } else {
                    Text("Switch to Family Plan")
                }
            }
            .buttonStyle(.voleePrimary)
            .disabled(creating)
            .padding(.horizontal, 18)

            Text("One subscription, no Apple Family Sharing required. Real StoreKit purchase lands at launch.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.sub.opacity(0.85))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .padding(.bottom, 24)
    }

    // MARK: - Actions

    private func load() async {
        guard let uid = auth.userId else { return }
        loading = true
        loadError = nil
        defer { loading = false }
        do {
            let f = try await repo.myFamily(userId: uid)
            family = f
            if let f {
                members = try await repo.members(familyId: f.id)
            } else {
                members = []
            }
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func createFamily() async {
        guard let uid = auth.userId else { return }
        creating = true
        defer { creating = false }
        do {
            // Default to the standard family plan when created from
            // settings. The plan choice screen at signup is where users
            // see the full price ladder; this is a "convert me from
            // single to family" shortcut.
            _ = try await repo.createFamily(ownerId: uid, name: nil, planTier: .family)
            await load()
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func remove(slot: FamilyMemberSlot) async {
        do {
            try await repo.removeMember(familyMemberId: slot.id)
            await load()
        } catch {
            loadError = error.localizedDescription
        }
    }
}

// MARK: - Add Kid Sheet
//
// Owner-only. Captures name + DOB + chosen username, then calls the
// create_family_kid edge function. The composition trigger on
// family_members will reject the insert if the cap is exceeded.

private struct AddKidSheet: View {
    let familyId: UUID
    /// The parent (family owner) doing the adding. We fetch their profile
    /// at save time to inherit `city` + `display_name` onto the kid so
    /// the kid's later ProfileSetupView opens with those fields already
    /// populated.
    let ownerId: UUID
    var onAdded: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var username = ""
    @State private var ballType: String? = nil
    @State private var saving = false
    @State private var error: String?

    private let repo = FamilyRepository()

    /// DOB removed 2026-05-04 - captured during the kid's own onboarding
    /// the first time their tile is tapped (see CLAUDE.md → Family Plan).
    /// Validation only requires non-empty name + valid username.
    private var canSave: Bool {
        let n = name.trimmingCharacters(in: .whitespaces)
        let u = username.trimmingCharacters(in: .whitespaces)
        return !n.isEmpty
            && u.count >= 3
            && u.range(of: "^[a-zA-Z0-9_]+$", options: .regularExpression) != nil
            && !saving
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(title: "Add Kid", leading: { VoleeBackButton { dismiss() } })

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Kids never type a password. They sign in by tapping their tile in the picker.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)

                        labeled("NAME") {
                            TextField("First name", text: $name)
                                .textInputAutocapitalization(.words)
                                .autocorrectionDisabled()
                                .padding(12)
                                .background(Theme.card)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.4), lineWidth: 1))
                        }

                        labeled("USERNAME") {
                            VStack(alignment: .leading, spacing: 4) {
                                TextField("e.g. lucy_v", text: $username)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(12)
                                    .background(Theme.card)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.4), lineWidth: 1))
                                Text("3+ chars, letters/numbers/underscore only. They'll use this if they ever sign in on a different device.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.sub.opacity(0.85))
                            }
                        }

                        // Optional ball-type picker. If set, the edge
                        // function places the kid on a tier immediately
                        // (Orange→T1, Green→T3, Yellow→T5). If nil, the
                        // kid picks during their first onboarding on
                        // tile-tap (legacy behaviour).
                        labeled("BALL (OPTIONAL)") {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    ballChip("Orange", selected: ballType == "Orange") {
                                        ballType = (ballType == "Orange") ? nil : "Orange"
                                    }
                                    ballChip("Green", selected: ballType == "Green") {
                                        ballType = (ballType == "Green") ? nil : "Green"
                                    }
                                    ballChip("Yellow", selected: ballType == "Yellow") {
                                        ballType = (ballType == "Yellow") ? nil : "Yellow"
                                    }
                                }
                                Text(ballType == nil
                                     ? "Skip and they'll pick during their first onboarding"
                                     : "Places them on a starting tier immediately")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.sub.opacity(0.85))
                            }
                        }

                        // DOB removed 2026-05-04 - captured during the
                        // kid's own onboarding on first tile-tap.
                        Text("They'll set their date of birth the first time you tap their tile")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.sub.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)

                        if let error {
                            Text(error)
                                .font(.system(size: 12))
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Button { Task { await save() } } label: {
                            HStack(spacing: 8) {
                                if saving { ProgressView().tint(.white).scaleEffect(0.8) }
                                Text(saving ? "Adding…" : "Add to family")
                            }
                        }
                        .buttonStyle(.voleePrimary)
                        .disabled(!canSave)
                        .opacity(canSave ? 1 : 0.5)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 16)
                }
            }
            .background(Theme.bgGradient.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    @ViewBuilder
    private func labeled<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .tracking(1.2)
            content()
        }
    }

    /// Tap-to-toggle ball-type chip. Same UX as FamilySignupView so the
    /// two screens feel like the same family flow.
    @ViewBuilder
    private func ballChip(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .foregroundStyle(selected ? .white : Theme.text)
                .background(selected ? Theme.purple : Theme.bg)
                .clipShape(Capsule())
                .overlay(
                    Capsule().stroke(
                        selected ? Theme.purple : Theme.gold.opacity(0.4),
                        lineWidth: 1
                    )
                )
        }
        .buttonStyle(.haptic)
    }

    @MainActor
    private func save() async {
        saving = true
        defer { saving = false }
        error = nil
        do {
            // Fetch the owner profile so we can inherit city +
            // display_name onto the new kid (mirrors what
            // ContentView.finalizeFamily does at family-creation time).
            // The kid's ProfileSetupView pre-fills from these fields so
            // they don't have to retype their parent's name + city.
            let profileRepo = ProfileRepository()
            let owner = try? await profileRepo.fetchMyProfile(userId: ownerId)
            _ = try await repo.addKid(
                familyId: familyId,
                username: username.trimmingCharacters(in: .whitespaces),
                displayName: name.trimmingCharacters(in: .whitespaces),
                // Kid sets DOB during their own onboarding on first tap.
                dateOfBirth: nil,
                city: owner?.city,
                gender: nil,
                parentName: owner?.display_name,
                // Optional. If parent picked a ball, edge function lands
                // the kid on a tier directly; nil → deferred placement.
                ballType: ballType
            )
            onAdded()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
