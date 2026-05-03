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
                            addMemberCard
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
                if let f = family {
                    AddKidSheet(familyId: f.id) {
                        Task { await load() }   // refresh roster after add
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
            // Owner can remove kids only — not themselves, not other parents.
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
        let kidsCount = members.filter { $0.member.role == "kid" }.count
        switch f.plan_tier {
        case "family":          return kidsCount < 2
        case "family_plus_one": return kidsCount < 3
        default:                return false
        }
    }

    private var capReachedMessage: String {
        guard let f = family else { return "" }
        switch f.plan_tier {
        case "family":          return "Cap is 2 kids — upgrade for +1"
        case "family_plus_one": return "Cap is 3 kids"
        default:                return "Solo plan"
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
                Text("Switch to Family to share one subscription with up to 6 Volee accounts. Each member keeps their own ladder rank and history.")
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

            Text("Apple Family Sharing IAP integration lands in beta. For now this just sets up the roster.")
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
    var onAdded: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var username = ""
    @State private var dob: Date = Calendar.current.date(byAdding: .year, value: -10, to: Date()) ?? Date()
    @State private var dobConfirmed = false
    @State private var saving = false
    @State private var error: String?

    private let repo = FamilyRepository()

    private var canSave: Bool {
        let n = name.trimmingCharacters(in: .whitespaces)
        let u = username.trimmingCharacters(in: .whitespaces)
        return !n.isEmpty
            && u.count >= 3
            && u.range(of: "^[a-zA-Z0-9_]+$", options: .regularExpression) != nil
            && dobConfirmed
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

                        labeled("DATE OF BIRTH") {
                            let lower = Calendar.current.date(byAdding: .year, value: -25, to: Date()) ?? Date()
                            DatePicker(
                                "",
                                selection: Binding(
                                    get: { dob },
                                    set: { dob = $0; dobConfirmed = true }
                                ),
                                in: lower...Date(),
                                displayedComponents: .date
                            )
                            .labelsHidden()
                            .datePickerStyle(.compact)
                            .tint(Theme.purple)
                        }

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

    @MainActor
    private func save() async {
        saving = true
        defer { saving = false }
        error = nil
        do {
            _ = try await repo.addKid(
                familyId: familyId,
                username: username.trimmingCharacters(in: .whitespaces),
                displayName: name.trimmingCharacters(in: .whitespaces),
                dateOfBirth: dob,
                city: nil,
                gender: nil
            )
            onAdded()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
