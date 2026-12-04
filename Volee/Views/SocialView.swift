//
//  SocialView.swift
//  Volee
//
//  Created by Alex on 3/27/26.
//

import SwiftUI
internal import CoreLocation

struct SocialView: View {
    @ObservedObject var auth: AuthViewModel
    @Environment(LocationManager.self) private var locationManager
    @EnvironmentObject private var notificationManager: InAppNotificationManager
    @EnvironmentObject private var blockManager: BlockManager

    @State private var selectedTab = 0
    @State private var knownRequestIds: Set<UUID> = []
    /// Set to true after the FIRST successful pending-requests fetch
    /// so the in-app "X wants to be your friend!" banner doesn't fire
    /// for requests that already existed when the app launched. Tester
    /// reported getting a banner with no corresponding request visible
    /// - root cause was that the requester had cancelled (DELETE) the
    /// row, but the banner still fired on this scene's first load
    /// against `knownRequestIds = []`. Push notifications still cover
    /// the cold-launch case.
    @State private var hasSeededRequestIds: Bool = false
    @State private var friends: [Friendship] = []
    @State private var friendProfiles: [UUID: Profile] = [:]
    @State private var requests: [Friendship] = []
    @State private var requestProfiles: [UUID: Profile] = [:]
    /// Outgoing pending friend requests (people *I* asked, who haven't
    /// responded yet). Surfaced in the Requests tab so the user can see
    /// what they've sent and cancel anything they fired off by accident.
    @State private var sentRequests: [Friendship] = []
    @State private var sentRequestProfiles: [UUID: Profile] = [:]
    @State private var searchQuery = ""
    @State private var searchResults: [Profile] = []
    @State private var searchTask: Task<Void, Never>?
    @State private var isLoading = false
    @State private var unreadMessageCount = 0
    @State private var showMyProfile = false
    @State private var myProfile: Profile?

    // Nearby players state. `nearbyPlayers` is the within-25mi result
    // (rendered under "Recommended Friends"); `fallbackPlayers` is the
    // broader sweep we run only when the local list is empty - same
    // bracket-and-block filtering, just a wider radius - so "no one
    // nearby" doesn't leave the user staring at an empty screen.
    @State private var nearbyPlayers: [NearbyPlayer] = []
    @State private var fallbackPlayers: [NearbyPlayer] = []
    @State private var nearbyLoading = true
    @State private var hasLoadedNearby = false
    @State private var friendRequestsSent: Set<UUID> = []
    @State private var alreadyFriendIds: Set<UUID> = []
    /// Programmatic push trigger for ConversationListView. Bound to a
    /// .navigationDestination(isPresented:) so a deep-link can open
    /// the messages screen without the user tapping the bubble icon.
    /// Tara 2026-05-19: message notifs were dumping users on the
    /// Nearby sub-tab instead of the actual conversation.
    @State private var showConversations: Bool = false
    @State private var showInviteFriends = false
    @AppStorage("myAvatarUrl") private var cachedAvatarUrl: String = ""

    private let friendshipRepo = FriendshipRepository()
    private let profileRepo = ProfileRepository()
    private let messageRepo = MessageRepository()
    private let nearbyRepo = NearbyRepository()
    private let locationRepo = LocationRepository()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Custom header - messages + profile in top right (no Liquid Glass)
                VoleeHeader(title: "Friends", trailing: {
                    HStack(spacing: 14) {
                        // Invite people who aren't on Volee yet (2026-09-11).
                        Button { showInviteFriends = true } label: {
                            Image(systemName: "person.crop.circle.badge.plus")
                                .font(.system(size: 17))
                                .foregroundStyle(Theme.purple)
                        }
                        .accessibilityLabel("Invite friends")
                        .accessibilityIdentifier("friends_invite")
                        // Button + navigationDestination(isPresented:)
                        // instead of NavigationLink so a deep-link
                        // listener can programmatically open messages
                        // (showConversations = true).
                        Button { showConversations = true } label: {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: "bubble.left.and.bubble.right.fill")
                                    .font(.system(size: 16))
                                    .foregroundStyle(Theme.purple)
                                if unreadMessageCount > 0 {
                                    Text("\(min(unreadMessageCount, 99))")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(3)
                                        .background(Theme.terracotta)
                                        .clipShape(Circle())
                                        .offset(x: 8, y: -6)
                                }
                            }
                        }

                        Button { showMyProfile = true } label: {
                            AvatarView(url: myProfile?.avatar_url ?? (cachedAvatarUrl.isEmpty ? nil : cachedAvatarUrl), size: 36, name: myProfile?.display_name)
                                .overlay(Circle().stroke(Theme.purple.opacity(0.4), lineWidth: 1.5))
                        }
                        .buttonStyle(.haptic)
                    }
                })

                // Tab bar with badge on Requests
                HStack(spacing: 8) {
                    ForEach(Array([
                        ("Players", 0),
                        ("Friends", 0),
                        ("Requests", requests.count)
                    ].enumerated()), id: \.offset) { index, item in
                        let (label, count) = item
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) { selectedTab = index }
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                Text(label)
                                    .font(.system(size: 13, weight: selectedTab == index ? .semibold : .regular))
                                    .foregroundStyle(selectedTab == index ? Theme.purple : Theme.sub)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(
                                        selectedTab == index
                                            ? Theme.purple.opacity(0.10)
                                            : Theme.card
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                if count > 0 {
                                    Text("\(min(count, 99))")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 2)
                                        .background(Color.red)
                                        .clipShape(Capsule())
                                        .offset(x: 4, y: -4)
                                }
                            }
                        }
                        .buttonStyle(.haptic)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 4)

                ZStack {
                    Theme.bgGradient.ignoresSafeArea()

                    if isLoading && selectedTab != 0 {
                        ProgressView("Loading...")
                            .foregroundStyle(Theme.sub)
                    } else {
                        switch selectedTab {
                        case 0: nearbyTab
                        case 1: friendsTab
                        case 2: requestsTab
                        default: EmptyView()
                        }
                    }
                }
            }
            .background(Theme.bgGradient.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { playerId in
                PlayerProfileView(playerId: playerId, auth: auth)
            }
            // Programmatic push for message deep-links + the bubble
            // button in the header. Bound to showConversations.
            .sheet(isPresented: $showInviteFriends) { InviteFriendsView() }
            .navigationDestination(isPresented: $showConversations) {
                if let uid = auth.userId {
                    ConversationListView(auth: auth, myUserId: uid)
                }
            }
        }
        // Sub-route hint from MainView's deep-link handler. "messages"
        // pushes ConversationListView. "requests" jumps to the Requests
        // sub-tab so a friend-request notif lands somewhere meaningful
        // instead of the default Nearby sub-tab.
        .onReceive(NotificationCenter.default.publisher(for: .socialDeepLink)) { note in
            guard let target = note.userInfo?["target"] as? String else { return }
            switch target {
            case "messages":
                showConversations = true
            case "requests":
                withAnimation { selectedTab = 2 }
            default:
                break
            }
        }
        .task {
            await loadData()
            // Wait for location, then load nearby
            for _ in 0..<20 {
                if locationManager.location != nil { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
            if locationManager.location != nil && !hasLoadedNearby {
                hasLoadedNearby = true
                await loadNearby()
            }
            nearbyLoading = false
        }
        .onAppear {
            hasLoadedNearby = false
            locationManager.requestPermission()
            if locationManager.authorizationStatus == .authorizedWhenInUse ||
               locationManager.authorizationStatus == .authorizedAlways {
                locationManager.requestSingleLocation()
            }
        }
        .onChange(of: selectedTab) { _, _ in
            Task { await loadData() }
        }
        .onChange(of: searchQuery) { _, newValue in
            searchTask?.cancel()
            guard !newValue.trimmingCharacters(in: .whitespaces).isEmpty else {
                searchResults = []
                return
            }
            searchTask = Task {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                do {
                    let all = try await profileRepo.searchPlayers(query: newValue)
                    // Hard wall (Tara, see CLAUDE.md): no cross-bracket
                    // discovery, even by name match. searchPlayers
                    // already strips managing parents server-side; this
                    // is the bracket gate + block list + defense-in-depth
                    // managing-parent strip in case the server filter is
                    // ever bypassed.
                    let myAdult = myProfile?.isAdult ?? false
                    searchResults = all.filter { p in
                        p.isAdult == myAdult
                            && p.is_managing_parent != true
                            && !blockManager.isHidden(p.id)
                    }
                } catch {
                    if !Task.isCancelled {
                        #if DEBUG
                        print("Search error: \(error)")
                        #endif
                    }
                }
            }
        }
        .onChange(of: locationManager.location?.coordinate.latitude) { _, _ in
            guard !hasLoadedNearby else { return }
            hasLoadedNearby = true
            Task {
                await loadNearby()
                nearbyLoading = false
            }
        }
        .sheet(isPresented: $showMyProfile) {
            if let uid = auth.userId {
                NavigationStack {
                    PlayerProfileView(playerId: uid, auth: auth)
                }
            }
        }
    }

    // MARK: - Nearby Tab

    @ViewBuilder
    private var nearbyTab: some View {
        VStack(spacing: 0) {
            // Search bar integrated into nearby
            NearbySearchBar(query: $searchQuery, onClear: {
                searchQuery = ""
                searchResults = []
            })
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 4)

            if !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                // Show search results
                nearbySearchResults
            } else {
                // Show nearby players
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if nearbyLoading {
                            HStack {
                                Spacer()
                                ProgressView("Finding players nearby...")
                                    .foregroundStyle(Theme.sub)
                                Spacer()
                            }
                            .padding(.vertical, 24)
                        } else if locationManager.authorizationStatus == .denied ||
                                  locationManager.authorizationStatus == .restricted {
                            LocationPermissionDeniedView()
                        } else if locationManager.authorizationStatus == .notDetermined {
                            VStack(spacing: 12) {
                                EmptyStateView(
                                    icon: "location",
                                    message: "Grant location access to find players near you"
                                )
                                Button("Enable Location") {
                                    locationManager.requestPermission()
                                }
                                .buttonStyle(.voleeChip())
                            }
                        } else {
                            // Filter out players the viewer has already
                            // acted on so refresh surfaces NEW faces -
                            // without this the same cards just changed
                            // their button to "Request Sent" and stuck
                            // around, hiding everyone behind them.
                            let actedOn = alreadyFriendIds.union(friendRequestsSent)
                            let visibleNearby   = nearbyPlayers.filter   { !actedOn.contains($0.id) }
                            let visibleFallback = fallbackPlayers.filter { !actedOn.contains($0.id) }

                            if !visibleNearby.isEmpty {
                                // Headline section - players within ~25 mi.
                                // Renamed from "Players in Your Area" so it
                                // reads as a discovery surface, not a
                                // location dump.
                                SectionHeader(title: "Recommended Friends")

                                VStack(spacing: 10) {
                                    ForEach(visibleNearby) { player in
                                        NavigationLink(value: player.id) {
                                            NearbyPlayerCard(
                                                player: player,
                                                onAddFriend: { sendFriendRequest(to: player) },
                                                friendRequestSent: friendRequestsSent.contains(player.id),
                                                isAlreadyFriend: alreadyFriendIds.contains(player.id)
                                            )
                                        }
                                        .buttonStyle(.haptic)
                                    }
                                }
                            }

                            if !visibleFallback.isEmpty {
                                // Always shown alongside "Recommended
                                // Friends" when there are more people
                                // further out - used to be either-or,
                                // which capped discovery at the 25 mi
                                // radius even when the local list had
                                // only a handful of people.
                                SectionHeader(title: "Others")

                                VStack(spacing: 10) {
                                    ForEach(visibleFallback) { player in
                                        NavigationLink(value: player.id) {
                                            NearbyPlayerCard(
                                                player: player,
                                                onAddFriend: { sendFriendRequest(to: player) },
                                                friendRequestSent: friendRequestsSent.contains(player.id),
                                                isAlreadyFriend: alreadyFriendIds.contains(player.id)
                                            )
                                        }
                                        .buttonStyle(.haptic)
                                    }
                                }
                            }

                            if visibleNearby.isEmpty && visibleFallback.isEmpty,
                               locationManager.location != nil {
                                EmptyStateView(
                                    icon: "person.2.slash",
                                    message: "No players found yet. Be the first in your area!"
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 4)
                    .padding(.bottom, 100)  // clearance for custom tab bar
                }
                .refreshableNonCancelling {
                    hasLoadedNearby = false
                    if locationManager.location != nil {
                        hasLoadedNearby = true
                        await loadNearby()
                    }
                }
            }
        }
    }

    // MARK: - Nearby Search Results

    @ViewBuilder
    private var nearbySearchResults: some View {
        if searchResults.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "person.slash")
                    .font(.system(size: 32))
                    .foregroundStyle(Theme.sub)
                Text("No players found")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.sub)
                // Kat D10 (2026-09-15): offer your phone contacts here.
                Button {
                    showInviteFriends = true
                } label: {
                    Label("Invite from your contacts", systemImage: "person.crop.circle.badge.plus")
                }
                .buttonStyle(.voleeTinted(.doubles))
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(searchResults) { profile in
                        NavigationLink(value: profile.id) {
                            SearchResultRow(profile: profile, isMe: profile.id == auth.userId)
                        }
                        .buttonStyle(.haptic)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)
                .padding(.bottom, 100)  // clearance for custom tab bar
            }
        }
    }

    // MARK: - Friends Tab

    @ViewBuilder
    private var friendsTab: some View {
        if friends.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "person.2")
                    .font(.system(size: 32))
                    .foregroundStyle(Theme.sub)
                Text("No friends yet")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.sub)
                Text("Search for players and add them as friends")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.sub.opacity(0.6))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(friends) { f in
                        let friendId = f.user_id == auth.userId ? f.friend_id : f.user_id
                        if let profile = friendProfiles[friendId] {
                            NavigationLink(value: friendId) {
                                FriendRow(profile: profile)
                            }
                            .buttonStyle(.haptic)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 100)  // clearance for custom tab bar - last friend was hidden underneath without this
            }
            .refreshableNonCancelling { await loadData() }
        }
    }

    // MARK: - Requests Tab

    @ViewBuilder
    private var requestsTab: some View {
        // Two sections: incoming (people asking ME) and sent (people I'M
        // waiting on). Empty state only when BOTH lists are empty.
        if requests.isEmpty && sentRequests.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "person.badge.clock")
                    .font(.system(size: 32))
                    .foregroundStyle(Theme.sub)
                Text("No pending requests")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.sub)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {

                    // Incoming requests - action required
                    if !requests.isEmpty {
                        SectionHeader(title: "Incoming")
                        VStack(spacing: 8) {
                            ForEach(requests) { f in
                                if let profile = requestProfiles[f.user_id] {
                                    FriendRequestRow(
                                        profile: profile,
                                        onAccept: { Task { await acceptRequest(f) } },
                                        onDecline: { Task { await declineRequest(f) } }
                                    )
                                }
                            }
                        }
                    }

                    // Sent requests - waiting on the other person
                    if !sentRequests.isEmpty {
                        SectionHeader(title: "Sent")
                        VStack(spacing: 8) {
                            ForEach(sentRequests) { f in
                                if let profile = sentRequestProfiles[f.friend_id] {
                                    SentRequestRow(
                                        profile: profile,
                                        onCancel: { Task { await cancelSentRequest(f) } }
                                    )
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 100)  // clearance for custom tab bar - last sent row was hidden underneath without this
            }
            .refreshableNonCancelling { await loadData() }
        }
    }

    // MARK: - Data Loading

    private func loadData() async {
        guard let uid = auth.userId else { return }
        isLoading = true
        defer { isLoading = false }

        // Reported by Tara 2026-05-03: she had pending sent + incoming
        // friend requests in the DB but the Requests tab showed empty.
        // Root cause: the original loadData was a single sequential
        // do/catch chain - if ANY fetch (e.g. fetchAcceptedFriends, or
        // a stray fetchProfiles failure) threw, every fetch after it was
        // skipped and the @State arrays stayed at their initial empty
        // values. The fix: each fetch in its own try?/catch so an early
        // failure can't poison the rest of the load.

        if myProfile == nil {
            myProfile = try? await profileRepo.fetchMyProfile(userId: uid)
            if let url = myProfile?.avatar_url, !url.isEmpty {
                cachedAvatarUrl = url
            }
        }

        // Accepted friends + profile dict. Sorted alphabetically by the
        // friend's display name (case-insensitive) so the Friends tab
        // reads like a contacts list - the old order was
        // `created_at desc`, which buried long-time friends below the
        // newest add and meant the same person bounced around the list
        // when someone else got added. Friends without a matching
        // profile row (rare - profile fetch failure) fall to the end.
        do {
            let acceptedFriends = try await friendshipRepo.fetchAcceptedFriends(userId: uid)
            let friendIds = acceptedFriends.map { f in
                f.user_id == uid ? f.friend_id : f.user_id
            }
            let profiles = (try? await profileRepo.fetchProfiles(ids: friendIds)) ?? [:]
            let sortedFriends = acceptedFriends.sorted { lhs, rhs in
                let lhsOtherId = lhs.user_id == uid ? lhs.friend_id : lhs.user_id
                let rhsOtherId = rhs.user_id == uid ? rhs.friend_id : rhs.user_id
                let lhsName = profiles[lhsOtherId]?.display_name ?? "~"  // unknowns sink to end
                let rhsName = profiles[rhsOtherId]?.display_name ?? "~"
                return lhsName.localizedCaseInsensitiveCompare(rhsName) == .orderedAscending
            }
            friends = sortedFriends
            friendProfiles = profiles
            alreadyFriendIds = Set(friendIds)
        } catch {
            #if DEBUG
            print("SocialView accepted-friends fetch failed: \(error)")
            #endif
        }

        // Sent pending - drives the "Sent" section AND the
        // friendRequestsSent set used to disable duplicate-send buttons.
        do {
            let sentRequestRows = try await friendshipRepo.fetchSentPendingRequests(userId: uid)
            friendRequestsSent = Set(sentRequestRows.map { $0.friend_id }).union(alreadyFriendIds)
            sentRequests = sentRequestRows
            sentRequestProfiles = (try? await profileRepo.fetchProfiles(
                ids: sentRequestRows.map { $0.friend_id }
            )) ?? [:]
        } catch {
            #if DEBUG
            print("SocialView sent-requests fetch failed: \(error)")
            #endif
        }

        // Incoming pending - drives the "Incoming" section + the
        // "Friend Request" in-app notification.
        do {
            let pendingRequests = try await friendshipRepo.fetchPendingRequests(userId: uid)
            let requestorIds = pendingRequests.map { $0.user_id }
            let reqProfiles = (try? await profileRepo.fetchProfiles(ids: requestorIds)) ?? [:]
            requests = pendingRequests
            requestProfiles = reqProfiles

            let newRequestIds = Set(pendingRequests.map { $0.id }).subtracting(knownRequestIds)
            // Suppress the banner on the FIRST fetch of this scene -
            // anything we find here was pending before the app even
            // opened, not "new." Subsequent fetches (refresh,
            // background-poll-on-foreground) treat additions as real
            // new requests and fire normally.
            if !newRequestIds.isEmpty && hasSeededRequestIds {
                let requesterName = reqProfiles[pendingRequests.first(where: { newRequestIds.contains($0.id) })?.user_id ?? UUID()]?.display_name ?? "Someone"
                notificationManager.show(
                    icon: "person.badge.plus",
                    title: "Friend Request",
                    message: "\(requesterName) wants to be your friend!",
                    color: Theme.purple
                )
            }
            knownRequestIds = Set(pendingRequests.map { $0.id })
            hasSeededRequestIds = true
        } catch {
            #if DEBUG
            print("SocialView pending-requests fetch failed: \(error)")
            #endif
        }

        // Unread message count is independent - its own try?.
        unreadMessageCount = (try? await messageRepo.fetchUnreadCount(userId: uid)) ?? 0
    }

    /// Tier safety groups: T1-T2 (orange), T3-T4 (green), T5-T6 (yellow)
    // tierGroup(for:) was the old T1↔T2 / T3↔T4 / T5↔T6 grouping. Removed
    // when discovery filtering switched to bracket-only (Tara hard rule);
    // both call sites now filter by `isAdult` instead. Left here as a
    // breadcrumb for anyone searching for the old function.

    private func loadNearby() async {
        guard let loc = locationManager.location else { return }
        let lat = loc.coordinate.latitude
        let lng = loc.coordinate.longitude
        do {
            try await locationRepo.upsertLocation(lat: lat, lng: lng)
            // One wide-radius sweep, split client-side into local
            // (≤25 mi → "Recommended Friends") and farther (> 25 mi →
            // "Others"). Single RPC call avoids the previous bug where
            // the wide fallback only fired when the local list was
            // empty - with 4 nearby people the user never saw the
            // hundreds of others further out. Capped wide at 30 to
            // keep the list scannable.
            let allPlayers = try await nearbyRepo.fetchNearby(lat: lat, lng: lng, radiusMiles: 99_999)

            // Two-layer client filter (the RPC already strips managing
            // parents + pre-onboarding profiles server-side):
            //
            //   1. Bracket: adults see all adults, juniors see all
            //      juniors. Hard wall - no cross-bracket discovery, ever.
            //      Use `isAdult` (ntrp != nil) instead of the old
            //      `tier == nil` check so a pre-onboarding kid stuck at
            //      tier=null can't sneak through as an adult.
            //   2. Block list.
            //
            // 2026-05-12: the tier/NTRP-window narrowing (±2 tiers /
            // ±1.0 NTRP) was REVERTED on Tara's call - every U18 user
            // can see every other U18, every adult can see every adult.
            // Skill closeness drives sort order, not visibility.
            //
            // Sort:
            //   • Closest skill first (smallest |rating diff|) so the
            //     top of the list is people you could realistically
            //     play. Tiebreaker = distance ASC.
            let myAdult = myProfile?.isAdult ?? false
            let myRating = myProfile?.rating ?? 100

            var seen = Set<UUID>()
            let filtered = allPlayers
                .filter { player in
                    // 1. Bracket
                    guard player.isAdult == myAdult else { return false }
                    // 2. Blocks
                    return !blockManager.isHidden(player.id)
                }
                // Defensive dedupe - guards against the RPC's DISTINCT
                // ON ordering producing duplicates after the filter.
                .filter { seen.insert($0.id).inserted }
                .sorted { a, b in
                    let da = abs(a.rating - myRating)
                    let db = abs(b.rating - myRating)
                    if da != db { return da < db }
                    return a.distance_miles < b.distance_miles
                }

            // Tara 2026-05-14: "Again shouldn't have 50+ even if my
            // settings are 50+." Previously fallbackPlayers had no
            // upper bound, so the Players tab was surfacing people
            // hundreds of miles away. Cap at 50 mi to match the
            // distance-filter ceiling documented in CLAUDE.md
            // (Distance filter options: 5, 15, 50 miles).
            nearbyPlayers   = filtered.filter { $0.distance_miles <= 25 }
            fallbackPlayers = filtered.filter { $0.distance_miles >  25 && $0.distance_miles <= 50 }.prefix(30).map { $0 }
        } catch {
            #if DEBUG
            print("Nearby load error: \(error)")
            #endif
        }
    }

    private func acceptRequest(_ f: Friendship) async {
        do {
            try await friendshipRepo.acceptFriendRequest(id: f.id)
            let requesterName = requestProfiles[f.user_id]?.display_name ?? "Player"
            notificationManager.show(
                icon: "person.2.fill",
                title: "Friend Added!",
                message: "You and \(requesterName) are now friends.",
                color: Theme.purple
            )
            await loadData()
        } catch {
            #if DEBUG
            print("Accept request error: \(error)")
            #endif
        }
    }

    private func declineRequest(_ f: Friendship) async {
        do {
            try await friendshipRepo.declineFriendRequest(id: f.id)
            await loadData()
        } catch {
            #if DEBUG
            print("Decline request error: \(error)")
            #endif
        }
    }

    /// Cancel an outgoing friend request. Uses DELETE (via
    /// `removeFriend`) - the friendships UPDATE policy is
    /// `auth.uid() = friend_id`, so a sender-side UPDATE would silently
    /// no-op under RLS. The DELETE policy permits both sides. Symmetric
    /// with `declineFriendRequest` - both decline (recipient) and
    /// cancel (sender) drop the row entirely so the unique
    /// (user_id, friend_id) constraint never gets stuck.
    private func cancelSentRequest(_ f: Friendship) async {
        do {
            try await friendshipRepo.removeFriend(id: f.id)
            // Optimistic local drop so the row disappears immediately;
            // loadData() reconciles right after.
            sentRequests.removeAll { $0.id == f.id }
            friendRequestsSent.remove(f.friend_id)
            await loadData()
        } catch {
            #if DEBUG
            print("Cancel sent request error: \(error)")
            #endif
        }
    }

    private func sendFriendRequest(to player: NearbyPlayer) {
        guard let uid = auth.userId else { return }
        friendRequestsSent.insert(player.id)
        notificationManager.show(icon: "person.badge.plus.fill",
                                 title: "Friend Request Sent",
                                 message: "Sent a request to \(player.display_name).",
                                 color: Theme.purple)
        Task {
            do {
                try await friendshipRepo.sendFriendRequest(fromUser: uid, toUser: player.id)
            } catch {
                // Revert optimistic update on failure
                friendRequestsSent.remove(player.id)
                #if DEBUG
                print("Send friend request error: \(error)")
                #endif
            }
        }
    }
}

// MARK: - Nearby Player Card

private struct NearbyPlayerCard: View {
    let player: NearbyPlayer
    let onAddFriend: () -> Void
    var friendRequestSent: Bool = false
    var isAlreadyFriend: Bool = false

    var body: some View {
        HStack(spacing: 14) {
            AvatarView(url: player.avatar_url, size: 44, name: player.display_name)

            VStack(alignment: .leading, spacing: 3) {
                Text(player.display_name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)

                HStack(spacing: 4) {
                    Image(systemName: "mappin.circle.fill")
                        .font(.system(size: 10))
                    Text(vagueDistance(player.distance_miles))
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.sub)
            }

            Spacer()

            Button(action: isAlreadyFriend ? {} : onAddFriend) {
                HStack(spacing: 4) {
                    if isAlreadyFriend {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                    }
                    Text(isAlreadyFriend ? "Friends" : friendRequestSent ? "Requested" : "Add Friend")
                        .font(.system(size: 13, weight: .semibold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .foregroundStyle(isAlreadyFriend ? .green : friendRequestSent ? Theme.sub : .white)
                .background(isAlreadyFriend ? Color.green.opacity(0.12) : friendRequestSent ? Theme.card : Theme.purple)
                .clipShape(Capsule())
                .overlay(
                    Capsule().stroke(isAlreadyFriend ? Color.green.opacity(0.4) : friendRequestSent ? Theme.sub.opacity(0.3) : Color.clear, lineWidth: 1)
                )
            }
            .disabled(friendRequestSent || isAlreadyFriend)
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
        )
    }
}

// (NearestPlayerCard removed 2026-05-11 - the "Nearest Player" fallback
// path was replaced by the broader `fallbackPlayers` list shown under
// the "Others" section header. NearbyPlayerCard is reused for both
// the local "Recommended Friends" list and the wider-radius fallback.)

// MARK: - Friend Row

private struct FriendRow: View {
    let profile: Profile

    var body: some View {
        HStack(spacing: 14) {
            AvatarView(url: profile.avatar_url, size: 44, name: profile.display_name)

            VStack(alignment: .leading, spacing: 2) {
                Text(profile.display_name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)
                if let tier = profile.tier {
                    Text("Tier \(tier) \u{00B7} \(tierNameFor(tier))")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(tierColorFor(tier))
                } else if let city = profile.city, !city.isEmpty {
                    Text(city)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.sub)
                } else {
                    Text(profile.sport.capitalized)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.sub)
                }
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.sub)
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
        )
    }

    private func tierNameFor(_ tier: Int) -> String {
        switch tier {
        case 6: return "Legend"
        case 5: return "Champion"
        case 4: return "Elite"
        case 3: return "Competitor"
        case 2: return "Contender"
        default: return "Challenger"
        }
    }

    private func tierColorFor(_ tier: Int) -> Color {
        switch tier {
        case 6: return Color(red: 0.96, green: 0.77, blue: 0.19)
        case 5: return Color(red: 0.47, green: 0.24, blue: 0.80)
        case 4: return Color(red: 0.22, green: 0.56, blue: 0.95)
        case 3: return Color(red: 0.18, green: 0.72, blue: 0.56)
        case 2: return Color(red: 0.97, green: 0.55, blue: 0.20)
        default: return Color(red: 0.58, green: 0.58, blue: 0.62)
        }
    }
}

// MARK: - Friend Request Row

// MARK: - Sent Request Row
//
// Mirror of FriendRequestRow for the OUTGOING side. Lighter visual
// weight (no Accept/Decline pair) - name + "Request sent" pill + a
// destructive Cancel chip on the right. Tapping the row navigates to
// the player profile, same as incoming.

private struct SentRequestRow: View {
    let profile: Profile
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            NavigationLink(value: profile.id) {
                HStack(spacing: 14) {
                    AvatarView(url: profile.avatar_url, size: 44, name: profile.display_name)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(profile.display_name)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        HStack(spacing: 5) {
                            Image(systemName: "clock")
                                .font(.system(size: 10, weight: .semibold))
                            Text("Request sent")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(Theme.gold)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.gold.opacity(0.12))
                        .clipShape(Capsule())
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.haptic)

            Button("Cancel", action: onCancel)
                .buttonStyle(.voleeChip(.destructive))
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
        )
    }
}

// MARK: - Friend Request Row

private struct FriendRequestRow: View {
    let profile: Profile
    let onAccept: () -> Void
    let onDecline: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: profile.id) {
                HStack(spacing: 14) {
                    AvatarView(url: profile.avatar_url, size: 44, name: profile.display_name)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.display_name)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        Text("Wants to be your friend")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.sub)
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.haptic)

            HStack(spacing: 10) {
                Button("Accept", action: onAccept)
                    .buttonStyle(.voleePrimary)

                Button("Decline", action: onDecline)
                    .buttonStyle(.voleeTinted(.destructive))
            }
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
        )
    }
}

// MARK: - Nearby Search Bar

private struct NearbySearchBar: View {
    @Binding var query: String
    var onClear: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.sub)
            TextField("Search players...", text: $query)
                .font(.system(size: 16))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

            if !query.isEmpty {
                Button(action: onClear) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.sub)
                }
            }
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
        )
    }
}

// MARK: - Search Result Row

private struct SearchResultRow: View {
    let profile: Profile
    let isMe: Bool

    var body: some View {
        HStack(spacing: 14) {
            AvatarView(url: profile.avatar_url, size: 44, name: profile.display_name)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(profile.display_name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    if isMe {
                        Text("You")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.purple)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.purple.opacity(0.12))
                            .clipShape(Capsule())
                    }
                }
                if let city = profile.city, !city.isEmpty {
                    Text(city)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.sub)
                } else if let tier = profile.tier {
                    Text("Tier \(tier)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.sub)
                }
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.sub)
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
        )
    }
}
