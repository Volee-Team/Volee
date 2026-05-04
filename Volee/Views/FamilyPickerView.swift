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
    /// Drives the "switching back to a parent will sign you out" alert.
    /// Non-nil = pending kid → owner switch awaiting confirmation.
    @State private var pendingOwnerSwitch: FamilyMemberSlot? = nil

    private let repo = FamilyRepository()

    /// UserDefaults key for the per-device default tile. Generic — the
    /// device hosts multiple family members and the default is the last
    /// tile tapped, regardless of who's signed in right now.
    private static let defaultTileKey = "volee.defaultFamilyMemberId"

    var body: some View {
        // No NavigationStack wrapper here — call sites that present this
        // as a sheet wrap it themselves (SettingsView, FamilyManagementView).
        // NavigationLink-push call sites (PlayerProfileView's switch icon)
        // already live inside a parent's nav stack and would silently
        // break if we nested another one.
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
            // Confirmation when a kid is about to swap into the parent
            // account. The action is destructive — it signs the kid out
            // and forces the parent to re-enter their email + password.
            // We don't store parent passwords (they have real auth.users
            // rows), so this can't be a silent switch.
            .alert(
                "Sign in as parent?",
                isPresented: Binding(
                    get: { pendingOwnerSwitch != nil },
                    set: { if !$0 { pendingOwnerSwitch = nil } }
                ),
                presenting: pendingOwnerSwitch
            ) { picked in
                Button("Cancel", role: .cancel) { pendingOwnerSwitch = nil }
                Button("Sign In") {
                    let target = picked
                    pendingOwnerSwitch = nil
                    Task { await performOwnerSwitch(picked: target) }
                }
            } message: { picked in
                Text("This will sign out of \(currentUserDisplayName). You'll need \(firstName(picked.profile.display_name))'s email and password to sign back in.")
            }
    }

    /// Currently signed-in user's display name — used in the sign-out
    /// confirmation copy. Falls back to a generic label if we can't find
    /// the row (rare).
    private var currentUserDisplayName: String {
        members.first(where: { $0.profile.id == auth.userId })?
            .profile.display_name ?? "this account"
    }

    /// Kid → parent switch path.
    ///
    /// Production: warning alert (already fired) → sign out → ContentView
    /// shows AuthView → parent re-enters their email + password (autofilled
    /// from iCloud Keychain via the .textContentType modifiers).
    ///
    /// Dev (DEBUG): warning alert still fires (so the production UX can
    /// be reviewed), then we attempt a SILENT re-sign-in using credentials
    /// stashed by AuthViewModel when the parent first signed in. The
    /// kid is replaced by the parent in one async hop — no AuthView,
    /// no password retype. If the stash is empty (e.g., parent signed
    /// in on a different device, or stash was cleared), we fall through
    /// to the real sign-out path so the tester can actually re-auth.
    @MainActor
    private func performOwnerSwitch(picked: FamilyMemberSlot) async {
        switching = true
        switchError = nil
        defer { switching = false }

        #if DEBUG
        if await auth.devSignInWithSavedCreds(forUserId: picked.profile.id) {
            print("[FamilyPickerView] DEBUG: silent kid → owner switch succeeded")
            onContinue()
            return
        }
        print("[FamilyPickerView] DEBUG: no stashed creds for owner; falling back to sign-out + AuthView")
        #endif

        await auth.signOut()
        onContinue()
    }

    /// Slots the current user is allowed to see in the picker.
    ///   - **Owner / parent**: themselves + every kid (no other parent —
    ///     parent ↔ parent switching needs the other parent's password
    ///     which we deliberately don't store).
    ///   - **Kid**: themselves + the family OWNER. Tapping the owner tile
    ///     signs the kid out and routes to AuthView so the parent can
    ///     re-enter their password. Added 2026-05-04 because kids were
    ///     getting stranded on their account with no path back to a
    ///     parent-only action (e.g., adding a kid → 403).
    private var visibleSlots: [FamilyMemberSlot] {
        guard let myMember = members.first(where: { $0.profile.id == auth.userId }) else {
            return members
        }
        switch myMember.member.role {
        case "kid":
            return members.filter {
                $0.profile.id == auth.userId || $0.member.role == "owner"
            }
        case "owner", "parent":
            return members.filter {
                $0.profile.id == auth.userId || $0.member.role == "kid"
            }
        default:
            return members
        }
    }

    /// True when the currently signed-in user is a kid in this family.
    /// Drives the owner-tile CTA copy + the sign-out path on tap.
    private var currentUserIsKid: Bool {
        members.first(where: { $0.profile.id == auth.userId })?.member.role == "kid"
    }

    private var continueLabel: String {
        guard let picked = members.first(where: { $0.id == selectedId }) else {
            return "Continue"
        }
        if picked.profile.id == auth.userId {
            return "Continue as \(firstName(picked.profile.display_name))"
        }
        // Kid → owner: signs out and the parent re-auths. Make that
        // explicit so they're not surprised by the password prompt.
        if currentUserIsKid && picked.member.role == "owner" {
            return "Sign in as \(firstName(picked.profile.display_name))"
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
        // Tap-to-switch (Netflix-style): tile-tap immediately selects
        // AND commits, instead of requiring a separate Continue press.
        // commitSelection handles all paths internally — same-user
        // no-op, anyone→kid silent switch, kid→owner confirmation alert.
        return Button {
            selectedId = slot.id
            Task { await commitSelection() }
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

        // Three switch paths:
        //   1. Kid → kid  : not supported (kids can only see themselves).
        //   2. Anyone → kid : signInAsKid (uses the kid's stored
        //      session_secret, parent-RLS-locked).
        //   3. Kid → owner : stage a confirmation alert. The kid will be
        //      signed OUT and the parent has to enter their password
        //      again (we don't store parent passwords). Surface that
        //      explicitly so the kid isn't surprised by the credential
        //      prompt.
        if currentUserIsKid && picked.member.role == "owner" {
            pendingOwnerSwitch = picked
            return
        }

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
