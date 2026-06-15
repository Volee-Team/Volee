//
//  PlayerProfileView.swift
//  Volee
//
//  Created by Alex on 3/27/26.
//

import SwiftUI

struct PlayerProfileView: View {
    let playerId: UUID
    @ObservedObject var auth: AuthViewModel

    @State private var profile: Profile?
    /// My own profile - needed to evaluate the bracket-based challenge gate
    /// (both adults → open, anyone under 18 → friendship required).
    @State private var myProfile: Profile?
    @State private var matches: [Match] = []
    @State private var opponentNames: [UUID: String] = [:]
    @State private var ladderPosition: Int?
    @State private var loading = true
    @State private var friendship: Friendship?
    @State private var friendshipLoading = false
    @State private var challengeTarget: NearbyPlayer?
    @State private var showConversation = false
    @State private var showEditProfile = false
    @State private var hasActiveChallenge = false
    @State private var showReportSheet = false
    @State private var showBlockConfirm = false
    @State private var showUnblockConfirm = false
    /// Drives the actionable "Add as Friend?" alert when the user taps
    /// Challenge but the friendship gate fails.
    @State private var showAddFriendForChallenge = false
    /// Drives the family-picker fullScreenCover when the user taps the
    /// switch-user icon in the header. Only meaningful when isMe.
    @State private var showFamilyPicker = false
    /// Drives a generic info alert ("request already sent", confirmation,
    /// etc.) - kept separate from showAddFriendForChallenge so we never have
    /// two competing alert bindings on the same view.
    @State private var challengeGateInfo: String? = nil
    /// About starts collapsed - the Q&A cards were dominating the profile
    /// scroll. Tapping the section header toggles.
    @State private var aboutExpanded = false

    @EnvironmentObject private var notificationManager: InAppNotificationManager
    @EnvironmentObject private var blockManager: BlockManager

    private let profileRepo = ProfileRepository()
    private let matchRepo = MatchRepository()
    private let friendshipRepo = FriendshipRepository()

    private var isMe: Bool { playerId == auth.userId }
    private var isBlockedByMe: Bool { blockManager.isBlockedByMe(playerId) }

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            // Custom header replaces system nav bar - back + edit/settings
            // actions without Liquid Glass pills on iOS 26.
            VoleeHeader(
                title: "Profile",
                leading: { VoleeBackButton { dismiss() } },
                trailing: {
                    if isMe {
                        HStack(spacing: 12) {
                            // Switch user - labeled purple pill so it
                            // stops disappearing among the edit + settings
                            // icons (testers couldn't find it as a third
                            // purple glyph). Shrunk 2026-05-12 because it
                            // was crowding the "Profile" header text on
                            // narrow widths; keeping the text label but at
                            // tighter font + padding so it still reads as
                            // the primary header action without dominating
                            // the title.
                            //
                            // Uses fullScreenCover (not NavigationLink) so
                            // the picker is a focused take-over and the
                            // post-switch .onChange(of:auth.userId) below
                            // tears down the stale PlayerProfileView.
                            Button { showFamilyPicker = true } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "person.2.fill")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text("Switch")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Theme.purple)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.haptic)

                            Button { showEditProfile = true } label: {
                                Image(systemName: "pencil")
                                    .font(.system(size: 19, weight: .medium))
                                    .foregroundStyle(Theme.purple)
                            }
                            .buttonStyle(.haptic)

                            NavigationLink {
                                SettingsView(auth: auth)
                            } label: {
                                Image(systemName: "gearshape")
                                    .font(.system(size: 19, weight: .medium))
                                    .foregroundStyle(Theme.purple)
                            }
                        }
                    }
                }
            )

            bodyContent
        }
        .background(Theme.bgGradient.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showEditProfile) {
            if let profile {
                EditProfileView(auth: auth, currentProfile: profile) {
                    Task { await loadData() }
                }
            }
        }
        .task { await loadData() }
        // Refresh the friendship + active-challenge state every time this
        // view re-appears (e.g., user switched to Social tab, accepted a
        // request, switched back). .task only re-runs on view-identity
        // change; .onAppear fires on every visibility transition.
        .onAppear { Task { await refreshDynamicState() } }
        .sheet(item: $challengeTarget) { player in
            if let uid = auth.userId {
                SendChallengeView(player: player, myUserId: uid) {
                    // challenge sent
                }
            }
        }
        // Family picker - fullScreenCover so the tab bar (and the
        // current PlayerProfileView underneath) are completely hidden
        // while the user is choosing whose tile to enter. Wrapped in
        // its own NavigationStack because the picker no longer wraps
        // itself (see FamilyPickerView body comment).
        .fullScreenCover(isPresented: $showFamilyPicker) {
            NavigationStack {
                FamilyPickerView(auth: auth) {
                    showFamilyPicker = false
                }
            }
        }
        // After a successful switch, auth.userId changes. PlayerProfileView's
        // playerId is captured at construction (not bindable), so the view
        // would still show the OLD user's profile until the user manually
        // navigates away. Auto-dismiss instead - this view doesn't make
        // sense for the new active user, and ContentView's MainView (with
        // .id(auth.userId)) is already rebuilding underneath.
        .onChange(of: auth.userId) { _, _ in
            dismiss()
        }
    }

    @ViewBuilder
    private var bodyContent: some View {
        Group {
            if loading {
                ProgressView("Loading profile...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let profile {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {

                        // MARK: Profile Header
                        // Layout (per design pass):
                        //   Avatar
                        //   Display name
                        //   Tier name pill (e.g. "Yellow Competitive") - sits
                        //     ABOVE the UTR/ladder line so the player's level
                        //     reads first.
                        //   UTR / Ladder line (e.g. "UTR 4.69 · 14U Girls") -
                        //     yellow players show their age-group bucket;
                        //     others show their gender ladder label.
                        //   City (small mappin pill)
                        //   Managed-by + bio.
                        VStack(spacing: 10) {
                            AvatarView(url: profile.avatar_url, size: 80, name: profile.display_name)

                            Text(profile.display_name)
                                .font(.system(size: 26, weight: .semibold, design: .serif))
                                .foregroundStyle(Theme.text)

                            // Inactive pill - >=4 weeks since last
                            // ranked match means the server-side decay
                            // cron is already drifting their rating
                            // down. Surfacing it here lets viewers know
                            // this player is a "ghost" before they
                            // bother challenging them.
                            InactivePill(weeks: profile.inactiveWeeks)

                            // Placement pill - NTRP for adults, Volee tier
                            // for juniors. Adults never carry a tier so the
                            // adult branch wins whenever ntrp is set.
                            if let n = profile.ntrp {
                                Text("NTRP \(NTRP.label(for: n))")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(Theme.purple)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Theme.purple.opacity(0.12))
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(Theme.purple.opacity(0.35), lineWidth: 1))
                            } else if let tier = profile.tier {
                                let tierColor = TierMeta.color(for: tier)
                                Text(TierMeta.name(for: tier))
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(tierColor)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(tierColor.opacity(0.12))
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(tierColor.opacity(0.35), lineWidth: 1))
                            }

                            // UTR + ladder identifier on a single line.
                            if !ladderSubtitle.isEmpty {
                                Text(ladderSubtitle)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Theme.text.opacity(0.85))
                            }

                            if let city = profile.city, !city.isEmpty {
                                HStack(spacing: 4) {
                                    Image(systemName: "mappin.circle.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.purple)
                                    Text(city)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(Theme.sub)
                                }
                            }

                            // Managed by badge
                            if let parentName = profile.parent_name, !parentName.isEmpty {
                                HStack(spacing: 5) {
                                    Image(systemName: "figure.and.child.holdinghands")
                                        .font(.system(size: 11))
                                    Text("Managed by \(parentName)")
                                        .font(.system(size: 12, weight: .medium))
                                }
                                .foregroundStyle(Theme.sub)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Theme.card)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(Theme.gold.opacity(0.3), lineWidth: 1))
                            }

                            if let bio = profile.bio, !bio.isEmpty {
                                Text(bio)
                                    .font(.system(size: 15))
                                    .foregroundStyle(Theme.sub)
                                    .multilineTextAlignment(.center)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)

                        // MARK: Action Buttons
                        if !isMe {
                            actionButtons
                            safetyActions
                        }

                        // Gold divider
                        Rectangle()
                            .fill(Theme.gold.opacity(0.55))
                            .frame(height: 1)
                            .padding(.vertical, 2)

                        // MARK: Stats Card
                        // Wins / Losses only - no win rate (per CLAUDE.md).
                        VStack(spacing: 14) {
                            HStack(spacing: 0) {
                                StatColumn(value: "\(wins)", label: "WINS")
                                GoldDivider()
                                StatColumn(value: "\(losses)", label: "LOSSES")
                            }

                            Rectangle()
                                .fill(Theme.gold.opacity(0.4))
                                .frame(height: 1)

                            if let pos = ladderPosition {
                                // Adults rank inside their NTRP bucket; juniors
                                // inside their tier. Either label slots into the
                                // same "#X in <city> <bucket> Ladder" sentence.
                                let bucketLabel: String = {
                                    if let n = profile.ntrp {
                                        // displayLadderGender heals stale "Boys"/"Girls"
                                        // values that an earlier UI bug let through onto
                                        // adult rows (Tara 2026-05-13).
                                        let g = profile.displayLadderGender ?? ""
                                        let ntrp = NTRP.label(for: n)
                                        return g.isEmpty ? "NTRP \(ntrp)" : "\(g) NTRP \(ntrp)"
                                    }
                                    // 2026-05-18: drop the "T# " prefix - the ball-color
                                    // name carries all the info we want to expose.
                                    if let t = profile.tier { return TierMeta.name(for: t) }
                                    return ""
                                }()
                                let cityLabel = LadderView.normalizeCity(profile.city ?? "Local")
                                HStack(spacing: 6) {
                                    Image(systemName: "trophy.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(Theme.gold)
                                    Text("#\(pos) in \(cityLabel) \(bucketLabel) Ladder")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Theme.text)
                                }
                            }
                        }
                        .padding(16)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(Theme.gold.opacity(0.25), lineWidth: 1)
                        )

                        // MARK: Match History
                        ProfileSectionHeader(title: "Recent Matches")

                        if matches.isEmpty {
                            Text("No matches played yet")
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.sub.opacity(0.5))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 24)
                        } else {
                            VStack(spacing: 10) {
                                ForEach(matches.prefix(20)) { match in
                                    ProfileMatchRow(
                                        match: match,
                                        playerId: playerId,
                                        opponentName: opponentName(for: match)
                                    )
                                }
                            }
                        }

                        // MARK: Profile Questions - current compact set (3).
                        // Legacy fields (favorite_shot, known_for, biggest_moment)
                        // are no longer surfaced here.
                        let hingeAnswers: [(String, String?)] = [
                            ("When I'm not playing tennis, I…", profile.outside_tennis),
                            ("My favorite tennis player is…",   profile.favorite_player),
                            ("Other sports I play…",            profile.other_sports),
                        ]
                        let filledAnswers = hingeAnswers.filter { $0.1 != nil && !$0.1!.isEmpty }

                        if !filledAnswers.isEmpty {
                            // Collapsed by default - tap header to expand.
                            // Q&A cards were eating most of the profile scroll
                            // even when they weren't being read.
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) { aboutExpanded.toggle() }
                                Haptics.selection()
                            } label: {
                                HStack {
                                    ProfileSectionHeader(title: "About")
                                    Spacer()
                                    Image(systemName: aboutExpanded ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Theme.sub)
                                }
                            }
                            .buttonStyle(.haptic)

                            if aboutExpanded {
                                VStack(spacing: 10) {
                                    ForEach(filledAnswers, id: \.0) { prompt, answer in
                                        HStack(alignment: .top, spacing: 12) {
                                            Image(systemName: "quote.bubble.fill")
                                                .font(.system(size: 14))
                                                .foregroundStyle(Theme.purple.opacity(0.6))
                                                .padding(.top, 2)
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(prompt)
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .foregroundStyle(Theme.sub)
                                                    .tracking(0.5)
                                                Text(answer!)
                                                    .font(.system(size: 15))
                                                    .foregroundStyle(Theme.text)
                                                    .fixedSize(horizontal: false, vertical: true)
                                            }
                                            Spacer()
                                        }
                                        .padding(14)
                                        .background(Theme.card)
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .stroke(Theme.gold.opacity(0.2), lineWidth: 1)
                                        )
                                    }
                                }
                                .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                        }

                        Spacer(minLength: 100)
                    }
                    .padding(.horizontal, 18)
                }
            } else {
                VStack(spacing: 12) {
                    Text("Could not load profile")
                        .foregroundStyle(Theme.sub)
                    Button("Retry") { Task { await loadData() } }
                        .foregroundStyle(Theme.purple)
                        .buttonStyle(.haptic)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: - Action Buttons

    /// Report + block. Separate row so the primary Challenge/Message actions
    /// stay clean. These are safety fallbacks, not everyday actions.
    @ViewBuilder
    private var safetyActions: some View {
        HStack(spacing: 10) {
            Button {
                showReportSheet = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "flag.fill")
                        .font(.system(size: 12))
                    Text("Report")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(Theme.sub)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.sub.opacity(0.25), lineWidth: 1))
            }
            .buttonStyle(.haptic)

            Button {
                if isBlockedByMe {
                    showUnblockConfirm = true
                } else {
                    showBlockConfirm = true
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isBlockedByMe ? "hand.raised.slash.fill" : "hand.raised.fill")
                        .font(.system(size: 12))
                    Text(isBlockedByMe ? "Unblock" : "Block")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(Theme.terracotta)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Theme.terracotta.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.terracotta.opacity(0.30), lineWidth: 1))
            }
            .buttonStyle(.haptic(.rigid))
        }
        .alert("Block \(profile?.display_name ?? "this player")?",
               isPresented: $showBlockConfirm) {
            Button("Cancel", role: .cancel) { }
            Button("Block", role: .destructive) {
                Task {
                    guard let uid = auth.userId else { return }
                    await blockManager.block(blockerId: uid, blockedId: playerId)
                    Haptics.notification(.success)
                    // Tara 2026-05-03: confirm the action with a top-of-screen
                    // banner so the user has feedback that the block stuck.
                    notificationManager.show(
                        icon: "hand.raised.fill",
                        title: "Blocked",
                        message: "\(profile?.display_name ?? "Player") won't see you on the ladder anymore.",
                        color: Theme.terracotta
                    )
                }
            }
        } message: {
            Text("They won't be able to message you. You won't see each other in nearby players. You can unblock from Settings.")
        }
        .alert("Unblock \(profile?.display_name ?? "this player")?",
               isPresented: $showUnblockConfirm) {
            Button("Cancel", role: .cancel) { }
            Button("Unblock") {
                Task {
                    guard let uid = auth.userId else { return }
                    await blockManager.unblock(blockerId: uid, blockedId: playerId)
                    Haptics.notification(.success)
                    notificationManager.show(
                        icon: "hand.raised.slash.fill",
                        title: "Unblocked",
                        message: "\(profile?.display_name ?? "Player") can see you on the ladder again.",
                        color: Theme.sage
                    )
                }
            }
        } message: {
            Text("They'll be able to message you again and show up in your feeds.")
        }
        .sheet(isPresented: $showReportSheet) {
            if let uid = auth.userId {
                ReportUserSheet(
                    reporterId: uid,
                    reportedId: playerId,
                    reportedName: profile?.display_name ?? "this player"
                ) {
                    // Refresh block state in case "Also block" was on
                    Task { await blockManager.load(userId: uid) }
                }
            }
        }
        // Friend-required gate for any challenge involving a junior. Shows a
        // 2-button alert: Cancel or Send Request. After Send Request, a
        // follow-up confirmation surfaces via challengeGateInfo.
        .alert("Add as Friend?", isPresented: $showAddFriendForChallenge) {
            Button("Cancel", role: .cancel) { showAddFriendForChallenge = false }
            Button("Send Request") {
                showAddFriendForChallenge = false
                Task { await sendFriendRequestForChallenge() }
            }
        } message: {
            Text("You must add \(profile?.display_name ?? "this player") as a friend before challenging them.")
        }
        // Generic info alert - used for "request already sent", "they sent
        // you a request", and the post-Send Request confirmation. Kept
        // separate from showAddFriendForChallenge so the two never compete
        // for the same alert binding.
        .alert("Heads up", isPresented: Binding(
            get: { challengeGateInfo != nil },
            set: { if !$0 { challengeGateInfo = nil } }
        )) {
            Button("OK", role: .cancel) { challengeGateInfo = nil }
        } message: {
            Text(challengeGateInfo ?? "")
        }
    }

    private var actionButtons: some View {
        VStack(spacing: 10) {
            // Challenge + Message row - voleePrimary + voleeTinted; the
            // styles size to their HStack half-width via their own maxWidth.
            HStack(spacing: 10) {
                Button {
                    handleChallengeTap()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 13))
                        Text("Challenge")
                    }
                }
                .buttonStyle(.voleePrimary)

                if canMessage {
                    NavigationLink {
                        if let uid = auth.userId {
                            ConversationView(
                                myUserId: uid,
                                partnerId: playerId,
                                partnerName: profile?.display_name ?? "Player",
                                partnerAvatarUrl: profile?.avatar_url,
                                auth: auth
                            )
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "bubble.left.fill")
                                .font(.system(size: 13))
                            Text("Message")
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.purple)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .padding(.horizontal, 16)
                        .background(Theme.purple.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Theme.purple.opacity(0.40), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.haptic)
                }
            }

            // Friend button
            friendButton
        }
    }

    @ViewBuilder
    private var friendButton: some View {
        if friendshipLoading {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        } else if let friendship {
            if friendship.isAccepted {
                Button {
                    Task { await removeFriend(friendship) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "person.badge.minus")
                            .font(.system(size: 13))
                        Text("Remove Friend")
                    }
                }
                .buttonStyle(.voleeTinted(.destructive))
            } else if friendship.isPending {
                if friendship.user_id == auth.userId {
                    // We sent the request
                    Text("Friend Request Pending")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .foregroundStyle(Theme.sub)
                        .background(Theme.bg)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Theme.sub.opacity(0.3), lineWidth: 1)
                        )
                } else {
                    // They sent the request - show accept
                    HStack(spacing: 10) {
                        Button("Accept Friend Request") {
                            Task { await acceptFriend(friendship) }
                        }
                        .buttonStyle(.voleePrimary)

                        Button("Decline") {
                            Task { await declineFriend(friendship) }
                        }
                        .buttonStyle(.voleeTinted(.destructive))
                    }
                }
            }
        } else {
            Button {
                Task { await sendFriendRequest() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "person.badge.plus")
                        .font(.system(size: 13))
                    Text("Add Friend")
                }
            }
            .buttonStyle(.voleeTinted(.neutral))
        }
    }

    /// Messaging allowed only for accepted friends or active match opponents
    private var canMessage: Bool {
        // Hard wall (Tara, see CLAUDE.md): no cross-bracket DMs, even for
        // accepted friends. The friend-bridge that briefly existed is gone.
        if let me = myProfile, let them = profile, me.isAdult != them.isAdult {
            return false
        }
        return friendship?.status == "accepted" || hasActiveChallenge
    }

    // MARK: - Helpers

    /// "NTRP 3.5 · Mens" for adults, "UTR 4.69 · 14U Girls" for yellow
    /// juniors, "T3 Boys" for the rest. Hidden if there's nothing to show.
    private var ladderSubtitle: String {
        guard let profile else { return "" }
        if let n = profile.ntrp {
            let ntrp = NTRP.label(for: n)
            // displayLadderGender heals stale junior-side labels on
            // adult rows so the subtitle never shows "Boys"/"Girls" on
            // an NTRP profile.
            let gender = profile.displayLadderGender ?? ""
            return gender.isEmpty ? "NTRP \(ntrp)" : "NTRP \(ntrp) · \(gender)"
        }
        let isYellow = (profile.tier ?? 0) >= 5
        // Yellow-ball ladders are split by USTA age group derived from
        // DOB (Tara 2026-05-14). The stored `profile.age_group` column
        // is deprecated; `yellowAgeGroup` computes the current bucket
        // from `date_of_birth`. Non-yellow tiers fall back to the ball
        // color name (2026-05-18 - was "T<n>").
        let bucket: String? = isYellow
            ? (displayAgeGroup(profile.yellowAgeGroup) ?? "Age?")
            : profile.tier.map { TierMeta.name(for: $0) }
        let gender = profile.displayLadderGender ?? ""
        let ladderTag: String = {
            switch (bucket, gender.isEmpty) {
            case (let b?, false): return "\(b) \(gender)"
            case (let b?, true):  return b
            case (nil, false):    return "\(gender) Ladder"
            default:              return ""
            }
        }()
        if let utr = profile.utr {
            let utrStr = String(format: "%.2f", utr)
            return ladderTag.isEmpty ? "UTR \(utrStr)" : "UTR \(utrStr) · \(ladderTag)"
        }
        return ladderTag
    }

    /// Career wins. Excludes self-logged casual matches per the spec -
    /// those are off-record. Excludes pending/disputed/void rows too,
    /// matching the existing "career totals on profile" surface.
    private var wins: Int {
        matches.filter { !$0.isSelfLogged && $0.winner == playerId }.count
    }

    /// Career losses. Same self-logged + status filter as `wins`. We
    /// can't just check `winner != playerId` because that would also
    /// pick up self-logged losses (winner is NULL there) and any non-
    /// confirmed rows; we explicitly require a winner be set and not
    /// equal to the viewer.
    private var losses: Int {
        matches.filter { m in
            !m.isSelfLogged
            && m.winner != nil
            && m.winner != playerId
        }.count
    }

    private func opponentName(for match: Match) -> String {
        // Self-logged casual matches use a free-text opponent label.
        if match.isSelfLogged {
            return match.opponent_name?.isEmpty == false ? match.opponent_name! : "Friendly"
        }
        guard let oppId = (match.p1 == playerId ? match.p2 : match.p1) else { return "Unknown" }
        return opponentNames[oppId] ?? "Unknown"
    }

    // MARK: - Data Loading

    private func loadData() async {
        do {
            let p = try await profileRepo.fetchMyProfile(userId: playerId)
            var allMatches = try await matchRepo.fetchMyMatches(userId: playerId)

            // Always merge completed challenges that don't have a match row yet
            let challengeRepo = ChallengeRepository()
            let myChallenges = try await challengeRepo.fetchMyChallenges(userId: playerId)
            let existingChallengeIds = Set(allMatches.compactMap { $0.challenge_id })
            for c in myChallenges where (c.isCompleted || c.isScorePending) && c.proposed_winner != nil {
                guard let winner = c.proposed_winner else { continue }
                // Skip if a match row already exists for this challenge
                if existingChallengeIds.contains(c.id) { continue }
                let opponent = (c.from_user == playerId ? c.to_user : c.from_user) ?? c.from_user
                allMatches.append(Match(
                    id: c.id, sport: c.sport,
                    p1: c.from_user, p2: opponent,
                    winner: winner,
                    reported_by: c.proposed_by ?? winner,
                    status: "confirmed",
                    score: c.proposed_score,
                    played_at: c.scheduled_for ?? c.created_at,
                    challenge_id: c.id, created_at: c.created_at,
                    p1_rank_before: nil, p1_rank_after: nil,
                    p2_rank_before: nil, p2_rank_after: nil,
                    is_ranked: nil,
                    is_self_logged: false,
                    opponent_name: nil,
                    notes: nil
                ))
            }

            // Self-logged matches have a NULL p2; compactMap drops the
            // nils so we don't try to fetch a non-existent opponent profile.
            let oppIds = Set(allMatches.compactMap { m -> UUID? in
                m.p1 == playerId ? m.p2 : m.p1
            })
            let profiles = try await profileRepo.fetchProfiles(ids: Array(oppIds))

            let ranked = try await profileRepo.fetchRankedProfiles(sport: p?.sport)
            let playerCity = LadderView.normalizeCity(p?.city ?? "").lowercased()
            let playerTier = p?.tier
            let playerNTRP = p?.ntrp
            let playerGender = p?.gender
            // Bucket + gender specific ladder: adults rank inside their
            // NTRP bucket, juniors inside their tier. Same-system isolation
            // is implicit - an adult's `ntrp == playerNTRP` filter excludes
            // every junior (who has ntrp NULL) and vice versa.
            let bucketMatches: (Profile) -> Bool = { other in
                if let n = playerNTRP {
                    // 5.0+ ceiling: anyone ≥5.0 lives in the same bucket.
                    return (other.ntrp).map { NTRP.sameBucket($0, n) } ?? false
                }
                if let t = playerTier { return other.tier == t }
                return true
            }
            let tierRanked = ranked.filter {
                LadderView.normalizeCity($0.city ?? "").lowercased() == playerCity
                && (playerGender == nil || ($0.gender ?? "") == (playerGender ?? ""))
                && bucketMatches($0)
            }
            let pos = playerCity.isEmpty ? nil
                    : tierRanked.firstIndex(where: { $0.id == playerId }).map { $0 + 1 }

            profile = p
            matches = allMatches
            opponentNames = profiles.mapValues { $0.display_name }
            ladderPosition = pos
        } catch {
            #if DEBUG
            print("PlayerProfileView load error: \(error)")
            #endif
        }
        loading = false

        // Load MY profile so we can evaluate the challenge gate (we need
        // myProfile.isAdult; profile here is the OTHER player). Cached
        // across re-appears - only the dynamic state below refetches.
        if !isMe, let uid = auth.userId, myProfile == nil {
            myProfile = try? await profileRepo.fetchMyProfile(userId: uid)
        }

        // Friendship + active-challenge state are factored into
        // refreshDynamicState() so .onAppear can re-pull them on tab
        // switch without refetching the stable profile + match history.
        await refreshDynamicState()
    }

    /// Re-pulls the bits of state that can change while this view stays
    /// mounted: friendship status (someone may have accepted in another
    /// tab) and the active-challenge gate that unlocks messaging. Called
    /// from `loadData()` and `.onAppear`. Static profile/match data
    /// is intentionally NOT refetched here - it doesn't change on a
    /// time scale that warrants the round-trip.
    private func refreshDynamicState() async {
        guard !isMe, let uid = auth.userId else { return }
        friendshipLoading = true
        friendship = try? await friendshipRepo.fetchFriendship(userId: uid, otherId: playerId)
        friendshipLoading = false

        let challengeRepo = ChallengeRepository()
        if let myChallenges = try? await challengeRepo.fetchMyChallenges(userId: uid) {
            // Mirror ChallengeRepository.hasActiveChallengeBetween's status
            // list so the Message button on the profile shows in exactly
            // the cases where ConversationView's gate will let messaging
            // through. Without this, the button could appear AND get
            // gated, or vice versa - the user-visible state was
            // inconsistent across the two surfaces.
            let messagingStatuses: Set<String> = [
                "pending", "accepted", "counter_offered", "score_pending", "completed"
            ]
            hasActiveChallenge = myChallenges.contains { c in
                let isMatch = (c.from_user == playerId || c.to_user == playerId)
                return isMatch && messagingStatuses.contains(c.status)
            }
        }
    }

    // MARK: - Friend Actions

    private func sendFriendRequest() async {
        guard let uid = auth.userId else { return }
        friendshipLoading = true
        do {
            try await friendshipRepo.sendFriendRequest(fromUser: uid, toUser: playerId)
            friendship = try? await friendshipRepo.fetchFriendship(userId: uid, otherId: playerId)
            let name = profile?.display_name ?? "them"
            notificationManager.show(icon: "person.badge.plus.fill",
                                     title: "Friend Request Sent",
                                     message: "Sent a request to \(name).",
                                     color: Theme.purple)
        } catch {
            #if DEBUG
            print("Send friend request error: \(error)")
            #endif
        }
        friendshipLoading = false
    }

    private func acceptFriend(_ f: Friendship) async {
        friendshipLoading = true
        defer { friendshipLoading = false }
        guard let uid = auth.userId else { return }
        do {
            try await friendshipRepo.acceptFriendRequest(id: f.id)
            friendship = try? await friendshipRepo.fetchFriendship(userId: uid, otherId: playerId)
            let name = profile?.display_name ?? "them"
            notificationManager.show(icon: "person.2.fill",
                                     title: "Now Friends!",
                                     message: "You and \(name) are now connected.",
                                     color: Color(red: 0.20, green: 0.65, blue: 0.35))
        } catch {
            #if DEBUG
            print("Accept friend error: \(error)")
            #endif
        }
    }

    private func declineFriend(_ f: Friendship) async {
        friendshipLoading = true
        do {
            try await friendshipRepo.declineFriendRequest(id: f.id)
            friendship = nil
        } catch {
            #if DEBUG
            print("Decline friend error: \(error)")
            #endif
        }
        friendshipLoading = false
    }

    private func removeFriend(_ f: Friendship) async {
        friendshipLoading = true
        do {
            try await friendshipRepo.removeFriend(id: f.id)
            friendship = nil
        } catch {
            #if DEBUG
            print("Remove friend error: \(error)")
            #endif
        }
        friendshipLoading = false
    }

    // MARK: - Challenge Gate

    /// May 2026 policy (Tara hard rule, see CLAUDE.md):
    ///   - Cross-bracket (18+ ↔ U18): blocked entirely. Direct the user to
    ///     the self-logged casual match flow if they want to track an
    ///     off-platform match against a parent / sibling / coach.
    ///   - Both adults → open challenge.
    ///   - Both juniors → require accepted friendship; otherwise prompt.
    private func handleChallengeTap() {
        guard let profile, let me = myProfile else { return }
        // Subscription gate fires AT TAP (Tara 2026-05-30): previously
        // we let the user fill out the SendChallengeView form and only
        // blocked on Send. Apple Review wants the gate obvious — fire
        // it the instant they tap Challenge so the IAP flow is one tap
        // away from the profile.
        if !Subscription.isActiveSync {
            challengeGateInfo = Subscription.expiredBody
            return
        }
        // Hard wall.
        if me.isAdult != profile.isAdult {
            challengeGateInfo = "Adult and youth ladders are completely separate. To track a match against a parent or sibling outside your age group, log a friendly match in Challenges → Past."
            return
        }
        // Both adults - no friend gate.
        if me.isAdult && profile.isAdult {
            openChallengeSheet(for: profile)
            return
        }
        // Both juniors on the SAME ladder - no friend gate (Tara 2026-05-17).
        // Friending only matters for cross-ladder junior challenges. Helper
        // lives on LadderView so both call sites share one definition.
        if LadderView.sameLadder(me, profile) {
            openChallengeSheet(for: profile)
            return
        }
        // Both juniors but DIFFERENT ladder → friendship required.
        if friendship?.isAccepted == true {
            openChallengeSheet(for: profile)
            return
        }
        if let f = friendship, f.isPending {
            if f.user_id == auth.userId {
                challengeGateInfo = "Friend request already sent. You can challenge \(profile.display_name) once they accept."
            } else {
                challengeGateInfo = "\(profile.display_name) sent you a friend request. Accept it from your Friends tab to challenge them."
            }
        } else {
            showAddFriendForChallenge = true
        }
    }

    private func openChallengeSheet(for p: Profile) {
        challengeTarget = NearbyPlayer(
            id: p.id,
            display_name: p.display_name,
            sport: p.sport,
            rating: p.rating,
            avatar_url: p.avatar_url,
            distance_miles: 0,
            tier: p.tier,
            gender: p.gender,
            ntrp: p.ntrp
        )
    }

    /// Wrapper used by the Add-as-Friend alert. Reuses the existing
    /// `sendFriendRequest()` action and surfaces a follow-up confirmation.
    private func sendFriendRequestForChallenge() async {
        await sendFriendRequest()
        let name = profile?.display_name ?? "them"
        challengeGateInfo = "Friend request sent to \(name). You can challenge them once they accept."
    }
}

// MARK: - Supporting Views

private struct StatColumn: View {
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Theme.text)
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .tracking(1.2)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct GoldDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.gold.opacity(0.55))
            .frame(width: 1, height: 36)
    }
}

private struct ProfileSectionHeader: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.sub)
            .textCase(.uppercase)
            .tracking(1.2)
    }
}

private struct ProfileMatchRow: View {
    let match: Match
    let playerId: UUID
    let opponentName: String

    private var isWin: Bool { match.winner == playerId }

    var body: some View {
        HStack(spacing: 12) {
            Text(isWin ? "W" : "L")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(isWin ? Theme.sage : Theme.terracotta)
                .frame(width: 28, height: 28)
                .background((isWin ? Theme.sage : Theme.terracotta).opacity(0.12))
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text("vs \(opponentName)")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.text)

                if let date = match.played_at {
                    Text(VoleeDate.day(date))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                if let score = match.score, !score.isEmpty {
                    Text(score)
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.text)
                }

                if let rankChange = myRankChange {
                    let improved = rankChange.after < rankChange.before
                    let changed = rankChange.after != rankChange.before
                    HStack(spacing: 3) {
                        // Ladder emoji - match the rank-delta pill language
                        // used in HomeView, ChallengesView, and the detail
                        // view. See HomeView for why we use 🪜 not an SF
                        // Symbol here.
                        Text("🪜")
                            .font(.system(size: 10))
                        if changed {
                            Image(systemName: improved ? "arrow.up" : "arrow.down")
                                .font(.system(size: 9, weight: .bold))
                        }
                        Text(ordinal(rankChange.before) + " → " + ordinal(rankChange.after))
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(improved ? Theme.sage : changed ? Theme.terracotta : Theme.sub)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background((improved ? Theme.sage : changed ? Theme.terracotta : Theme.sub).opacity(0.12))
                    .clipShape(Capsule())
                }
            }
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
        )
    }

    private var myRankChange: (before: Int, after: Int)? {
        if playerId == match.p1, let before = match.p1_rank_before, let after = match.p1_rank_after {
            return (before, after)
        } else if playerId == match.p2, let before = match.p2_rank_before, let after = match.p2_rank_after {
            return (before, after)
        }
        return nil
    }

}
