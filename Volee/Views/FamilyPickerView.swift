//
//  FamilyPickerView.swift
//  Volee
//
//  Netflix-style family member picker. Phase 1 base — UI only. Tapping a
//  tile that isn't the currently signed-in user shows a "Coming soon"
//  notice; real session switching needs the kid-auth provisioner edge
//  function (Phase 1b). The persisted "default tile per device" lives in
//  UserDefaults under `volee.defaultFamilyMemberId`.
//

import SwiftUI

struct FamilyPickerView: View {
    @ObservedObject var auth: AuthViewModel
    /// Called when the user picks a tile and continues. Phase 1: this
    /// only persists the choice — no actual session switch yet.
    var onContinue: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var members: [FamilyMemberSlot] = []
    @State private var loading = true
    @State private var loadError: String?
    @State private var selectedId: UUID?
    @State private var showSwitchPlaceholder = false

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
                            ForEach(members) { slot in
                                tile(slot)
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 12)
                    }

                    Button {
                        if let pickedId = selectedId,
                           let picked = members.first(where: { $0.id == pickedId }) {
                            // Persist the per-device default. Real session
                            // switching is Phase 1b — for now this just
                            // remembers the choice.
                            UserDefaults.standard.set(picked.profile.id.uuidString,
                                                      forKey: Self.defaultTileKey)
                            if picked.profile.id == auth.userId {
                                onContinue()
                            } else {
                                showSwitchPlaceholder = true
                            }
                        }
                    } label: {
                        Text("Continue")
                    }
                    .buttonStyle(.voleePrimary)
                    .disabled(selectedId == nil)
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
            .alert("Coming soon",
                   isPresented: $showSwitchPlaceholder) {
                Button("OK", role: .cancel) { }
            } message: {
                Text("Switching to a different family member will work once Apple Family Sharing IAP and kid-account provisioning are wired up.")
            }
        }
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
