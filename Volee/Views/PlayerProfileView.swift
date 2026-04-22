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

    @EnvironmentObject private var notificationManager: InAppNotificationManager

    private let profileRepo = ProfileRepository()
    private let matchRepo = MatchRepository()
    private let friendshipRepo = FriendshipRepository()

    private var isMe: Bool { playerId == auth.userId }

    var body: some View {
        Group {
            if loading {
                ProgressView("Loading profile...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let profile {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {

                        // MARK: Profile Header
                        VStack(spacing: 10) {
                            AvatarView(url: profile.avatar_url, size: 80, name: profile.display_name)

                            Text(profile.display_name)
                                .font(.system(size: 26, weight: .semibold, design: .serif))
                                .foregroundStyle(Theme.text)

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

                            if let bio = profile.bio, !bio.isEmpty {
                                Text(bio)
                                    .font(.system(size: 15))
                                    .foregroundStyle(Theme.sub)
                                    .multilineTextAlignment(.center)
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

                            // UTR Badge
                            if let utr = profile.utr {
                                HStack(spacing: 6) {
                                    Text("UTR")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(Theme.purple)
                                    Text(String(format: "%.1f", utr))
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(Theme.text)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Theme.purple.opacity(0.08))
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule()
                                        .stroke(Theme.purple.opacity(0.2), lineWidth: 1)
                                )
                            }

                            // My Account info
                            if isMe {
                                HStack(spacing: 8) {
                                    if let tier = profile.tier {
                                        let tierColor = TierMeta.color(for: tier)
                                        Text("Tier \(tier) · \(TierMeta.name(for: tier))")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(tierColor)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(tierColor.opacity(0.12))
                                            .clipShape(Capsule())
                                    }
                                }
                                .padding(.top, 2)

                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)

                        // MARK: Action Buttons
                        if !isMe {
                            actionButtons
                        }

                        // Gold divider
                        Rectangle()
                            .fill(Theme.gold.opacity(0.55))
                            .frame(height: 1)
                            .padding(.vertical, 2)

                        // MARK: Stats Card
                        VStack(spacing: 14) {
                            HStack(spacing: 0) {
                                StatColumn(value: "\(wins)", label: "WINS")
                                GoldDivider()
                                StatColumn(value: "\(losses)", label: "LOSSES")
                                GoldDivider()
                                StatColumn(value: winRate, label: "WIN RATE")
                            }

                            Rectangle()
                                .fill(Theme.gold.opacity(0.4))
                                .frame(height: 1)

                            if let pos = ladderPosition {
                                let tierLabel = profile.tier.map { "T\($0) \(TierMeta.name(for: $0))" } ?? ""
                                let cityLabel = LadderView.normalizeCity(profile.city ?? "Local")
                                HStack(spacing: 6) {
                                    Image(systemName: "trophy.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(Theme.gold)
                                    Text("#\(pos) in \(cityLabel) \(tierLabel) Ladder")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Theme.text)
                                }
                            }
                        }
                        .padding(16)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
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

                        // MARK: Profile Questions
                        let hingeAnswers: [(String, String?)] = [
                            ("My favorite shot is…", profile.favorite_shot),
                            ("On the court I'm known for…", profile.known_for),
                            ("My biggest match moment was…", profile.biggest_moment),
                            ("When I'm not playing tennis, I…", profile.outside_tennis),
                        ]
                        let filledAnswers = hingeAnswers.filter { $0.1 != nil && !$0.1!.isEmpty }

                        if !filledAnswers.isEmpty {
                            ProfileSectionHeader(title: "About")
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
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(Theme.gold.opacity(0.2), lineWidth: 1)
                                    )
                                }
                            }
                        }

                        Spacer(minLength: 32)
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
        .background(Theme.bg)
        .navigationTitle(profile?.display_name ?? "Profile")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isMe {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 14) {
                        // Edit profile — circular pencil icon
                        Button { showEditProfile = true } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.purple)
                        }
                        // Settings — gear icon
                        NavigationLink {
                            SettingsView(auth: auth)
                        } label: {
                            Image(systemName: "gearshape")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.purple)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showEditProfile) {
            if let profile {
                EditProfileView(auth: auth, currentProfile: profile) {
                    Task { await loadData() }
                }
            }
        }
        .task { await loadData() }
        .sheet(item: $challengeTarget) { player in
            if let uid = auth.userId {
                SendChallengeView(player: player, myUserId: uid) {
                    // challenge sent
                }
            }
        }
        // navigationDestination for UUID is registered on the parent NavigationStack
    }

    // MARK: - Action Buttons

    @ViewBuilder
    private var actionButtons: some View {
        VStack(spacing: 10) {
            // Challenge + Message row
            HStack(spacing: 10) {
                Button {
                    guard let profile else { return }
                    challengeTarget = NearbyPlayer(
                        id: profile.id,
                        display_name: profile.display_name,
                        sport: profile.sport,
                        rating: profile.rating,
                        avatar_url: profile.avatar_url,
                        distance_miles: 0,
                        tier: profile.tier,
                        gender: profile.gender
                    )
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 13))
                        Text("Challenge")
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .foregroundStyle(.white)
                    .background(Theme.purple)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.haptic(.medium))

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
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .foregroundStyle(Theme.purple)
                        .background(Theme.purple.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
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
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .foregroundStyle(.red)
                    .background(.red.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.haptic(.rigid))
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
                    // They sent the request — show accept
                    HStack(spacing: 10) {
                        Button {
                            Task { await acceptFriend(friendship) }
                        } label: {
                            Text("Accept Friend Request")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .foregroundStyle(.white)
                                .background(Theme.purple)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.haptic(.medium))

                        Button {
                            Task { await declineFriend(friendship) }
                        } label: {
                            Text("Decline")
                                .font(.system(size: 14, weight: .semibold))
                                .padding(.horizontal, 20)
                                .padding(.vertical, 12)
                                .foregroundStyle(Theme.text)
                                .background(Theme.bg)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(Theme.sub.opacity(0.3), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.haptic)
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
                .font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .foregroundStyle(Theme.text)
                .background(Theme.bg)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Theme.sub.opacity(0.3), lineWidth: 1)
                )
            }
            .buttonStyle(.haptic)
        }
    }

    /// Messaging allowed only for accepted friends or active match opponents
    private var canMessage: Bool {
        friendship?.status == "accepted" || hasActiveChallenge
    }

    // MARK: - Helpers

    private var wins: Int {
        matches.filter { $0.winner == playerId }.count
    }

    private var losses: Int {
        matches.filter { $0.winner != playerId }.count
    }

    private var winRate: String {
        let total = wins + losses
        guard total > 0 else { return "--" }
        return "\(Int(Double(wins) / Double(total) * 100))%"
    }

    private func opponentName(for match: Match) -> String {
        let oppId = match.p1 == playerId ? match.p2 : match.p1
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
                    is_ranked: nil
                ))
            }

            let oppIds = Set(allMatches.map { $0.p1 == playerId ? $0.p2 : $0.p1 })
            let profiles = try await profileRepo.fetchProfiles(ids: Array(oppIds))

            let ranked = try await profileRepo.fetchRankedProfiles(sport: p?.sport)
            let playerCity = LadderView.normalizeCity(p?.city ?? "").lowercased()
            let playerTier = p?.tier
            let playerGender = p?.gender
            // Tier + gender specific ladder: rank only against same tier AND same gender
            let tierRanked = ranked.filter {
                LadderView.normalizeCity($0.city ?? "").lowercased() == playerCity
                && (playerTier == nil || $0.tier == playerTier)
                && (playerGender == nil || ($0.gender ?? "") == (playerGender ?? ""))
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

        // Load friendship status & check for active challenges
        if !isMe, let uid = auth.userId {
            friendshipLoading = true
            friendship = try? await friendshipRepo.fetchFriendship(userId: uid, otherId: playerId)
            friendshipLoading = false

            // Check if there's a scheduled/accepted challenge between these two players
            let challengeRepo = ChallengeRepository()
            if let myChallenges = try? await challengeRepo.fetchMyChallenges(userId: uid) {
                hasActiveChallenge = myChallenges.contains { c in
                    let isMatch = (c.from_user == playerId || c.to_user == playerId)
                    let isActive = (c.status == "accepted" || c.status == "pending")
                    return isMatch && isActive
                }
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
        do {
            try await friendshipRepo.acceptFriendRequest(id: f.id)
            friendship = try? await friendshipRepo.fetchFriendship(userId: auth.userId!, otherId: playerId)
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
        friendshipLoading = false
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
                .foregroundStyle(isWin ? .green : .red)
                .frame(width: 28, height: 28)
                .background((isWin ? Color.green : Color.red).opacity(0.12))
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text("vs \(opponentName)")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.text)

                if let date = match.played_at {
                    Text(date, format: .dateTime.month(.abbreviated).day().year())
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
                        Image(systemName: "list.number")
                            .font(.system(size: 9, weight: .bold))
                        if changed {
                            Image(systemName: improved ? "arrow.up" : "arrow.down")
                                .font(.system(size: 9, weight: .bold))
                        }
                        Text(ordinal(rankChange.before) + " → " + ordinal(rankChange.after))
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(improved ? .green : changed ? .red : Theme.sub)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background((improved ? Color.green : changed ? Color.red : Theme.sub).opacity(0.12))
                    .clipShape(Capsule())
                }
            }
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.35), lineWidth: 1)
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
