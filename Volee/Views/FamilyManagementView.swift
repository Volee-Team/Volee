//
//  FamilyManagementView.swift
//  Volee
//
//  Settings sheet for the family plan. Shows current family state and
//  lets the owner create a family or list its members. Adding/removing
//  members beyond the owner is gated behind a kid-account-provisioner
//  edge function (TODO Phase 1b) — the UI is in place; the action shows
//  a "coming soon" notice for now.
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
    @State private var showAddMemberPlaceholder = false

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
            .alert("Coming soon",
                   isPresented: $showAddMemberPlaceholder) {
                Button("OK", role: .cancel) { }
            } message: {
                Text("Adding kid accounts will be enabled once Apple Family Sharing IAP is wired up. The data model is already in place — for now you're listed as the owner.")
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
                    HStack(spacing: 12) {
                        AvatarView(url: slot.profile.avatar_url, size: 36, name: slot.profile.display_name)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(slot.profile.display_name)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.text)
                            Text(slot.member.role.capitalized)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.sub)
                        }
                        Spacer()
                    }
                    .padding(10)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.3), lineWidth: 1))
                }
            }
        }
    }

    private var addMemberCard: some View {
        Button {
            showAddMemberPlaceholder = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.purple)
                Text("Add member")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Spacer()
                Text("Coming soon")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                    .tracking(0.8)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.4), lineWidth: 1))
        }
        .buttonStyle(.haptic)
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
}
