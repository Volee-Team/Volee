//
//  FamilyPickerView.swift
//  Volee
//
//  Netflix-style family member picker. Real session switching: tapping a
//  kid tile signs the parent out and signs in as the kid using the
//  session_secret stored in family_members (RLS-locked to family owner).
//  The other-parent tile is hidden — each parent uses their own real
//  sign-in. The persisted "default tile per device" lives in UserDefaults
//  under `volee.defaultFamilyMemberId`.
//
//  Access rules (Tara 2026-05-04):
//    • Parent signed in → sees own tile + every kid tile. One-tap into any
//      kid. Cannot switch into the other parent.
//    • Kid signed in → sees only own tile. No switching available.
//
//  See CLAUDE.md → Family Plan & Subscriptions → "Access rules in the picker".
//

import SwiftUI

struct FamilyPickerView: View {
    @ObservedObject var auth: AuthViewModel
    /// Called when the user picks their OWN tile or successfully switches
    /// into a kid. Caller dismisses the sheet and lets ContentView re-render
    /// against the new auth.userId.
    var onContinue: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var members: [FamilyMemberSlot] = []
    @State private var loading = true
    @State private var loadError: String?
    @State private var selectedId: UUID?
    @State private var switching = false
    @State private var switchError: String?

    private let repo = FamilyRepository()

    /// UserDefaults key for the per-device default tile. Generic — the
    /// device hosts multiple family members and the default is the last
    /// tile tapped, regardless of who's signed in right now.
    private static let defaultTileKey = "volee.defaultFamilyMemberId"

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(title: "Who's playing?", leading: { VoleeBackButton { dismiss() } })

                if loading {
                    ProgressView("Loading family…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if members.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 16),
                                            GridItem(.flexible(), spacing: 16)],
                                   spacing: 16) {
                            ForEach(visibleSlots) { slot in
                                tile(slot)
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 12)
                    }

                    if let switchError {
                        Text(switchError)
                            .font(.system(size: 12))
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 18)
                            .padding(.bottom, 8)
                    }

                    Button { Task { await commitSelection() } } label: {
                        HStack(spacing: 8) {
                            if switching {
                                ProgressView().tint(.white).scaleEffect(0.8)
                            }
                            Text(switching ? "Switching…" : continueLabel)
                        }
                    }
                    .buttonStyle(.voleePrimary)
                    .disabled(selectedId == nil || switching)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
                }

                if let loadError {
                    Text(loadError)
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                        .padding()
                }
            }
            .background(Theme.bgGradient.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .task { await load() }
        }
    }

    /// Slots the current user is allowed to see in the picker. Parents see
    /// themselves + every kid tile. Kids see only their own. Parents do
    /// NOT see the other parent's tile (each parent signs in with their
    /// own password — switching to another parent isn't supported).
    private var visibleSlots: [FamilyMemberSlot] {
        guard let myMember = members.first(where: { $0.profile.id == auth.userId }) else {
            return members
        }
        switch myMember.member.role {
        case "kid":
            return members.filter { $0.profile.id == auth.userId }
        case "owner", "parent":
            return members.filter {
                $0.profile.id == auth.userId || $0.member.role == "kid"
            }
        default:
            return members
        }
    }

    private var continueLabel: String {
        guard let picked = members.first(where: { $0.id == selectedId }) else {
            return "Continue"
        }
        if picked.profile.id == auth.userId {
            return "Continue as \(firstName(picked.profile.display_name))"
        }
        return "Switch to \(firstName(picked.profile.display_name))"
    }

    private func firstName(_ display: String) -> String {
        if let first = display.components(separatedBy: " ").first {
            return String(first)
        }
        return display
    }

    // MARK: - Tile

    private func tile(_ slot: FamilyMemberSlot) -> some View {
        let isMe = slot.profile.id == auth.userId
        let isSelected = selectedId == slot.id
        return Button {
            selectedId = slot.id
        } label: {
            VStack(spacing: 10) {
                AvatarView(url: slot.profile.avatar_url, size: 92, name: slot.profile.display_name)
                    .overlay(
                        Circle()
                            .stroke(isSelected ? Theme.purple : Theme.gold.opacity(0.4),
                                    lineWidth: isSelected ? 3 : 1)
                    )
                Text(slot.profile.display_name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(slot.member.role.capitalized + (isMe ? " · You" : ""))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.sub)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(isSelected ? Theme.purple.opacity(0.10) : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(isSelected ? Theme.purple : Theme.gold.opacity(0.3),
                            lineWidth: isSelected ? 2 : 1)
            )
        }
        .buttonStyle(.haptic)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "person.crop.circle.badge.questionmark")
                .font(.system(size: 38))
                .foregroundStyle(Theme.sub.opacity(0.6))
            Text("No family yet")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.text)
            Text("Switch to the Family Plan from Settings → Family Plan to share Volee with up to 6 accounts.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.sub)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Selection

    /// Persist the per-device default tile + perform a session switch if
    /// the picked tile isn't the currently signed-in user.
    @MainActor
    private func commitSelection() async {
        guard let pickedId = selectedId,
              let picked = members.first(where: { $0.id == pickedId })
        else { return }

        UserDefaults.standard.set(picked.profile.id.uuidString,
                                  forKey: Self.defaultTileKey)

        // Same user as currently signed in — nothing to switch.
        if picked.profile.id == auth.userId {
            onContinue()
            return
        }

        // Switching into another member. Only kids are supported here —
        // parent-to-parent switching requires the other parent's actual
        // password, which we deliberately don't store.
        guard picked.member.role == "kid" else {
            switchError = "To switch to the other parent, sign out and sign in with their email and password."
            return
        }

        switching = true
        switchError = nil
        defer { switching = false }
        do {
            try await repo.signInAsKid(memberId: picked.id)
            // Force AuthViewModel to refetch the session it just landed.
            await auth.loadSession()
            onContinue()
        } catch {
            switchError = error.localizedDescription
            #if DEBUG
            print("FamilyPickerView signInAsKid error:", error)
            #endif
        }
    }

    // MARK: - Data

    private func load() async {
        guard let uid = auth.userId else { return }
        loading = true
        defer { loading = false }
        do {
            guard let family = try await repo.myFamily(userId: uid) else {
                members = []
                return
            }
            let slots = try await repo.members(familyId: family.id)
            members = slots
            // Default selection: the persisted tile if it's still valid,
            // otherwise the currently signed-in user's tile.
            let saved = UserDefaults.standard.string(forKey: Self.defaultTileKey)
                .flatMap(UUID.init(uuidString:))
            if let saved, let slot = slots.first(where: { $0.profile.id == saved }) {
                selectedId = slot.id
            } else if let me = slots.first(where: { $0.profile.id == uid }) {
                selectedId = me.id
            }
        } catch {
            loadError = error.localizedDescription
        }
    }
}
