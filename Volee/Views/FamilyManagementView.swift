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

    // Apple Review 2.1(a) 2026-06-04: observe SubscriptionManager so the
    // "· expired" status line + Renew card reactively clear the instant a
    // purchase lands locally. The server-side
    // family_groups.subscription_status can lag (sandbox webhook delay) or,
    // until the storekit_notifications webhook is un-401'd, never update at
    // all — so the buyer would otherwise tap Renew, pay, and land right back
    // on a screen still saying "Subscription expired." Mirrors HomeView's
    // banner fix; local entitlement wins.
    @ObservedObject private var subscriptions = SubscriptionManager.shared

    @State private var family: FamilyGroup?
    @State private var members: [FamilyMemberSlot] = []
    @State private var loading = true
    @State private var loadError: String?
    /// Presents the family picker so a kid can switch back to the parent
    /// account (which then re-authenticates with their password). The
    /// picker also lets a parent switch into a kid; both directions go
    /// through the same view.
    @State private var showFamilyPicker = false
    /// Drives the PaywallView sheet shown when an owner taps the
    /// "Renew Subscription" CTA in the expired-state card. Tara
    /// 2026-05-20.
    @State private var showPaywall = false

    // Add-kid sheet state.
    //
    // Removed 2026-05-16 (Tara): "it should ONLY be at sign up since
    // that's when you're doing the payment" -- kids were locked at signup
    // because signup is where the family-size pricing tier is locked in.
    //
    // Restored 2026-08-26, gated on that same condition actually holding.
    // Two things forced it:
    //
    //   1. If the parent closes the app part-way through the signup
    //      carousel, no kid was ever written -- addKid only fires after
    //      the kid's onboarding finishes. The family exists with zero
    //      kids and, with no Add Kid button, no way to ever create one.
    //      Six families are in that state right now, four of them real
    //      users, the oldest since 2026-07-05.
    //   2. The lock is a PRICING rule and nobody is paying.
    //      Subscription.subscriptionsRequired is false, so it was
    //      guarding a tier that never gets charged.
    //
    // When billing returns this hides itself again, and re-enabling it
    // properly needs the mid-subscription re-pricing path Tara described.
    // Fixing the carousel so it can't strand a family in the first place
    // is separate -- this is the way out for anyone already stuck.
    @State private var showAddKidSheet = false
    /// Defect 03b: members old enough for their own account, and transfers
    /// waiting on them. Owner only; empty for everyone else.
    @State private var transferSlots: [UUID: FamilyTransferSlot] = [:]
    @State private var transferTarget: FamilyMemberSlot?
    @State private var transferError: String?
    //
    // Tara 2026-05-20: remove-kid affordance also removed for v1.
    // Same reason - the price is locked at signup based on member
    // count, so allowing mid-cycle removal lets the owner pay for 5
    // and burn 2 seats. v1.1 will pair removal with a billing-tier
    // adjustment (downgrade to com.volee.family.{N-1}). The
    // pendingRemoval state + remove() func + alert + minus-button
    // UI in memberRow all gone.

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
                            // Expired-subscription resubscribe CTA
                            // (Tara 2026-05-20). Owner-only - non-owner
                            // members can't repurchase from their own
                            // tile; their fix is to ask the owner.
                            // Local entitlement wins over a stale server
                            // status — see the `subscriptions` @ObservedObject
                            // comment. Hides the Renew card the moment the
                            // owner's purchase completes, even before the
                            // webhook flips family_groups.subscription_status.
                            // Hidden while billing is off: in free mode nothing is
                            // read-only and there is nothing on sale to renew.
                            if Subscription.subscriptionsRequired,
                               f.subscription_status == "expired",
                               !subscriptions.hasActiveSubscription,
                               isCurrentUserOwner {
                                renewSubscriptionCard
                            }
                            // Surface the owner's username as the
                            // "household login" everyone in the family
                            // can use on their own device (Tara 2026-05-16).
                            // Owner-only - non-owner members don't need
                            // to see this because they already use it.
                            if isCurrentUserOwner {
                                householdLoginCard
                            }
                            membersCard
                            // Owner-only, and only while the pricing rule
                            // that removed it isn't in force. See the
                            // showAddKidSheet comment.
                            if isCurrentUserOwner, canAddKid {
                                addMemberCard
                            }
                            // Non-owner kids still see the "Switch to
                            // parent" CTA.
                            if !isCurrentUserOwner {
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
            .task { await loadTransfers() }
            .sheet(item: $transferTarget) { slot in
                FamilyTransferStartSheet(memberName: slot.profile.display_name, memberId: slot.member.id) {
                    Task { await loadTransfers() }
                }
            }
            .alert("Couldn't do that",
                   isPresented: Binding(get: { transferError != nil }, set: { if !$0 { transferError = nil } })) {
                Button("OK", role: .cancel) { transferError = nil }
            } message: { Text(transferError ?? "") }
            .sheet(isPresented: $showAddKidSheet) {
                if let f = family, let uid = auth.userId {
                    AddKidSheet(familyId: f.id, ownerId: uid) {
                        showAddKidSheet = false
                        Task { await load() }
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
            .sheet(isPresented: $showPaywall) {
                // Renew flow (Tara 2026-05-20): re-present PaywallView
                // for the family's current tier. memberCount drives
                // the right family.{N} SKU. On success, refresh the
                // server-side mirror so the gate flips back to active.
                let playingCount = max(2, members.filter { $0.member.is_playing ?? true }.count)
                PaywallView(
                    planTier: .family,
                    memberCount: playingCount,
                    userId: auth.userId,
                    onPurchased: {
                        showPaywall = false
                        Task {
                            if let uid = auth.userId {
                                await SubscriptionManager.shared.refreshServerFamilyStatus(for: uid)
                            }
                            await load()
                        }
                    }
                )
            }
            // Remove-kid alert removed 2026-05-20 with the
            // minus-button in memberRow. See state-comment near top.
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
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
    }

    private func statusLine(_ f: FamilyGroup) -> String {
        let count = members.count
        let plan: String = {
            // Local StoreKit entitlement overrides a stale server status
            // (Apple Review 2.1a 2026-06-04) so the line flips to "active"
            // immediately on purchase, not when/if the webhook catches up.
            if subscriptions.hasActiveSubscription { return "Family plan · active" }
            switch f.subscription_status {
            case "active":  return "Family plan · active"
            case "expired": return "Family plan · expired"
            default:        return "Family plan"
            }
        }()
        return "\(plan) · \(count) member\(count == 1 ? "" : "s")"
    }

    /// Surface the owner's username + a short explainer so the family
    /// Shown above the household-login card when the family's
    /// subscription has expired (refund, billing failure, or
    /// cancel-then-period-end). Tara 2026-05-20. Tapping Renew
    /// opens PaywallView via the showPaywall sheet binding;
    /// onPurchased refreshes the server-side mirror so the gate
    /// reopens for everyone in the family.
    @ViewBuilder
    private var renewSubscriptionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Theme.terracotta)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Subscription expired")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text("Your family is in read-only mode. Renew to send and accept matches again.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            Button {
                showPaywall = true
            } label: {
                Text("Renew Subscription")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.voleePrimary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Theme.terracotta.opacity(0.5), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var householdLoginCard: some View {
        let ownerUsername = members.first(where: { $0.member.role == "owner" })?.profile.username
        VStack(alignment: .leading, spacing: 10) {
            Text("HOUSEHOLD LOGIN")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .tracking(1.2)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: "person.2.badge.key.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Theme.purple)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Username")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(1.0)
                        Text(ownerUsername.flatMap { $0.isEmpty ? nil : $0 } ?? "—")
                            .font(.system(size: 16, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.text)
                            .textSelection(.enabled)
                    }
                    Spacer()
                }

                Text("Anyone adult in the household can sign in on their own device using this username/email + the password you chose at signup. After signing in, they'll see the family picker and tap their own tile to play.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
        }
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
        VStack(alignment: .leading, spacing: 0) {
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
            // Remove-kid minus-button removed 2026-05-20 - same reason
            // as Add Kid (pricing tier locked at signup, can't add or
            // drop a paid seat mid-cycle).
        }
            transferStrip(slot)
        }
        .padding(10)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
    }

    /// Defect 03b. Under a member's row once they're within 30 days of 18:
    /// offer the hand-over, or show that one is waiting on them.
    @ViewBuilder
    private func transferStrip(_ slot: FamilyMemberSlot) -> some View {
        if let t = transferSlots[slot.member.id] {
            HStack(spacing: 8) {
                if let pendingId = t.pending_id {
                    Text("Waiting for them to accept at \(t.pending_email ?? "their email")")
                        .font(.system(size: 12)).foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Cancel") {
                        Task {
                            do { try await FamilyTransferRepository().cancel(transferId: pendingId); await loadTransfers() }
                            catch { transferError = error.localizedDescription }
                        }
                    }
                    .buttonStyle(.voleeChip(.destructive))
                } else if t.transferable {
                    Text("Old enough for their own account")
                        .font(.system(size: 12)).foregroundStyle(Theme.sub)
                    Spacer()
                    Button("Hand it over") { transferTarget = slot }
                        .buttonStyle(.voleeChip(.neutral))
                        .accessibilityIdentifier("family_transfer_start")
                }
            }
            .padding(.top, 8)
        }
    }

    private func loadTransfers() async {
        let slots = (try? await FamilyTransferRepository().overview()) ?? []
        transferSlots = Dictionary(uniqueKeysWithValues: slots.map { ($0.member_id, $0) })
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
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
        }
        .buttonStyle(.haptic)
    }

    /// Restored 2026-08-26 with addMemberCard. The DB trigger is the real
    /// source of truth (tests/sql/family_members_cap.sql); this only keeps
    /// the button from offering something the server will refuse.
    ///
    /// Cap is 5 PLAYING members. A managing owner takes a free seat and
    /// doesn't count, so they get 5 kids; a playing owner gets 4. Matches
    /// FamilySignupView.maxKids.
    private var canAddKid: Bool {
        // Billing locks the family size at signup. While it's off there is
        // no tier to lock, and stranded families need a way back.
        guard !Subscription.subscriptionsRequired else { return false }
        let playing = members.filter { $0.member.isPlaying }.count
        return playing < 5
    }

    private var addMemberCard: some View {
        Button { showAddKidSheet = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.badge.plus")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.purple)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add a kid")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text("They'll sign in by tapping their tile — no password.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.sub)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .stroke(Theme.purple.opacity(0.4), lineWidth: 1))
        }
        .buttonStyle(.haptic)
    }

    // Owner-only remove-kid affordance lives inside memberRow.

    /// True when the currently signed-in user owns this family. Drives
    /// the remove-kid affordance inside memberRow (server-side gated
    /// to the owner, so showing it to a kid would just 403 later) and
    /// the switchToParentCard branch in the body.
    private var isCurrentUserOwner: Bool {
        guard let f = family, let uid = auth.userId else { return false }
        return f.owner_id == uid
    }

    private var emptyState: some View {
        // Tara 2026-05-19: mid-cycle plan switching is disabled for v1
        // launch. The "Switch to Family Plan" CTA + createFamily() call
        // were removed because changing plans requires Apple
        // subscription upgrade/downgrade plumbing we haven't built yet
        // (StoreKit can do it, but our family_groups / RLS / billing
        // mirror isn't wired). Lock the choice at signup; surface this
        // screen as informational only.
        VStack(spacing: 18) {
            Image(systemName: "house.fill")
                .font(.system(size: 38))
                .foregroundStyle(Theme.purple.opacity(0.7))
                .padding(.top, 24)

            VStack(spacing: 6) {
                Text("You're on the Individual plan")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text("To switch to a Family plan, cancel your current subscription in iOS Settings → Apple ID → Subscriptions, then sign up fresh on a Family plan.")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.sub)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
            }

            // Manage in iOS Settings — deep link to the iOS
            // subscription manager. Apple Review (Guideline 2.1(a),
            // Tara 2026-05-30) rejected the previous "Switch to
            // Family · Coming Soon" disabled button. Replaced with
            // a functional link to the standard iOS subscription
            // screen where the user can actually cancel / switch.
            // itms-apps:// deep-links straight to Settings → Apple ID →
            // Subscriptions on iOS. The https:// variant opens Safari
            // to apple.com, which isn't useful.
            Link(destination: URL(string: "itms-apps://apps.apple.com/account/subscriptions")!) {
                Text("Manage Subscription in Settings")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Theme.card)
                    .foregroundStyle(Theme.purple)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
                    )
            }
            .disabled(true)
            .opacity(0.55)
            .padding(.horizontal, 18)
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

    // remove(slot:) removed 2026-05-20 along with the minus-button
    // UI. repo.removeMember stays in FamilyRepository for v1.1 when
    // we wire up downgrade-tier billing.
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
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
                        }

                        labeled("USERNAME") {
                            VStack(alignment: .leading, spacing: 4) {
                                TextField("e.g. lucy_v", text: $username)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(12)
                                    .background(Theme.card)
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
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
