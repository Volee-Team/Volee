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
    /// Whether to render the back chevron in the header. Defaults true
    /// for the in-app paths (Settings, Family Management, profile
    /// switch button) where dismissing returns to the previous screen.
    /// Pass false from the cold-launch picker in ContentView — at app
    /// start there's nowhere to go back TO, and the chevron looked
    /// tappable but did nothing useful.
    var showBackButton: Bool = true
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
        // No NavigationStack wrapper here — call sites that present this
        // as a sheet wrap it themselves (SettingsView, FamilyManagementView).
        // NavigationLink-push call sites (PlayerProfileView's switch icon)
        // already live inside a parent's nav stack and would silently
        // break if we nested another one.
        VStack(spacing: 0) {
            VoleeHeader(
                title: "Who's playing?",
                leading: {
                    if showBackButton {
                        VoleeBackButton { dismiss() }
                    } else {
                        // Empty placeholder keeps the title centered the
                        // same way it is when the chevron is visible.
                        Color.clear.frame(width: 1, height: 1)
                    }
                }
            )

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

    /// Switch the current device into `picked`'s session via the
    /// `family_switch` edge function. Passwordless — service-role mints
    /// a magic-link OTP, the client exchanges it for a session. Works
    /// uniformly for kid → parent AND parent → kid (the older
    /// `signInAsKid` + Keychain/family_groups stash paths are kept as
    /// fallbacks but should never fire when the edge function is live).
    @MainActor
    private func performMagicLinkSwitch(picked: FamilyMemberSlot) async {
        switching = true
        switchError = nil
        defer { switching = false }

        do {
            #if DEBUG
            print("[FamilyPicker] magic-link switch memberId=\(picked.id.uuidString.prefix(8)) target=\(picked.profile.display_name)")
            #endif
            try await repo.switchToFamilyMember(memberId: picked.id)
            await auth.loadSession()
            #if DEBUG
            print("[FamilyPicker] magic-link OK; new auth.userId=\(auth.userId?.uuidString.prefix(8) ?? "nil")")
            #endif
            onContinue()
        } catch {
            #if DEBUG
            print("[FamilyPicker] magic-link error:", error)
            #endif
            // Fallback for the kid case: try the legacy session_secret
            // path so testing can still proceed in environments where
            // the edge function isn't deployed yet. Parent fallback is
            // intentionally NOT wired — that's the case the new flow
            // exists to fix.
            if picked.member.role == "kid" {
                #if DEBUG
                print("[FamilyPicker] falling back to signInAsKid for kid case")
                #endif
                do {
                    try await repo.signInAsKid(memberId: picked.id)
                    await auth.loadSession()
                    onContinue()
                    return
                } catch {
                    #if DEBUG
                    print("[FamilyPicker] signInAsKid fallback also failed:", error)
                    #endif
                }
            }
            switchError = "Couldn't switch accounts. \(error.localizedDescription)"
        }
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
        // Tap-to-switch (Netflix-style). We pass the slot DIRECTLY into
        // commitSelection rather than relying on the @State `selectedId`
        // round-trip — SwiftUI sometimes hadn't propagated the State
        // write by the time the Task body read it back, so the Task saw
        // the previous selectedId and either no-op'd ("same user") or
        // operated on the wrong member. Direct pass eliminates the race.
        return Button {
            selectedId = slot.id
            Task { await commitSelection(picked: slot) }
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
    ///
    /// Caller can pass `picked` directly (preferred — avoids the
    /// @State race where the Task body would read a stale selectedId
    /// because SwiftUI hadn't flushed the State write yet). Default-nil
    /// path is for the bottom Continue button which only knows about
    /// `selectedId`.
    @MainActor
    private func commitSelection(picked: FamilyMemberSlot? = nil) async {
        let target: FamilyMemberSlot
        if let picked {
            target = picked
        } else if let pickedId = selectedId,
                  let s = members.first(where: { $0.id == pickedId }) {
            target = s
        } else {
            #if DEBUG
            print("[FamilyPicker] commitSelection: no target (selectedId=\(selectedId?.uuidString ?? "nil"))")
            #endif
            return
        }

        UserDefaults.standard.set(target.profile.id.uuidString,
                                  forKey: Self.defaultTileKey)

        #if DEBUG
        print("[FamilyPicker] commitSelection target=\(target.profile.display_name) role=\(target.member.role) profileId=\(target.profile.id.uuidString.prefix(8))")
        #endif

        // Same user as currently signed in — nothing to switch.
        if target.profile.id == auth.userId {
            #if DEBUG
            print("[FamilyPicker] same user; closing picker")
            #endif
            onContinue()
            return
        }

        // Single passwordless code path for ALL switches (kid → parent,
        // parent → kid, parent → other parent if/when we surface it).
        // The `family_switch` edge function mints a magic-link OTP for
        // the target; the client exchanges it for a session via
        // verifyOTP. No password ever touched. See
        // supabase/functions/family_switch/index.ts.
        await performMagicLinkSwitch(picked: target)
    }

    // MARK: - Data

    private func load() async {
        guard let uid = auth.userId else { return }
        loading = true
        defer { loading = false }
        do {
            guard let group = try await repo.myFamily(userId: uid) else {
                members = []
                return
            }
            let slots = try await repo.members(familyId: group.id)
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
