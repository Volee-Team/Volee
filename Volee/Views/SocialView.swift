//
//  SocialView.swift
//  Volee
//
//  Created by Claude on 3/27/26.
//

import SwiftUI

struct SocialView: View {
    @ObservedObject var auth: AuthViewModel

    @State private var selectedTab = 0
    @State private var friends: [Friendship] = []
    @State private var friendProfiles: [UUID: Profile] = [:]
    @State private var requests: [Friendship] = []
    @State private var requestProfiles: [UUID: Profile] = [:]
    @State private var searchQuery = ""
    @State private var searchResults: [Profile] = []
    @State private var searchTask: Task<Void, Never>?
    @State private var isLoading = false
    @State private var unreadMessageCount = 0

    private let friendshipRepo = FriendshipRepository()
    private let profileRepo = ProfileRepository()
    private let messageRepo = MessageRepository()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Segmented picker
                Picker("", selection: $selectedTab) {
                    Text("Friends").tag(0)
                    Text("Requests").tag(1)
                    Text("Search").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 4)

                ZStack {
                    Theme.bg.ignoresSafeArea()

                    if isLoading && selectedTab != 2 {
                        ProgressView("Loading...")
                            .foregroundStyle(Theme.sub)
                    } else {
                        switch selectedTab {
                        case 0: friendsTab
                        case 1: requestsTab
                        case 2: searchTab
                        default: EmptyView()
                        }
                    }
                }
            }
            .background(Theme.bg)
            .navigationTitle("Social")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        if let uid = auth.userId {
                            ConversationListView(auth: auth, myUserId: uid)
                        }
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "bubble.left.and.bubble.right.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(Theme.purple)

                            if unreadMessageCount > 0 {
                                Text("\(min(unreadMessageCount, 99))")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(3)
                                    .background(Color.red)
                                    .clipShape(Circle())
                                    .offset(x: 8, y: -6)
                            }
                        }
                    }
                }
            }
            .navigationDestination(for: UUID.self) { playerId in
                PlayerProfileView(playerId: playerId, auth: auth)
            }
        }
        .task { await loadData() }
        .onChange(of: selectedTab) { _, _ in
            Task { await loadData() }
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
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
            }
            .refreshable { await loadData() }
        }
    }

    // MARK: - Requests Tab

    @ViewBuilder
    private var requestsTab: some View {
        if requests.isEmpty {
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
                .padding(.horizontal, 18)
                .padding(.top, 8)
            }
            .refreshable { await loadData() }
        }
    }

    // MARK: - Search Tab

    @ViewBuilder
    private var searchTab: some View {
        VStack(spacing: 0) {
            // Search bar
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.sub)
                TextField("Search players by name...", text: $searchQuery)
                    .font(.system(size: 16))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)

                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                        searchResults = []
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.sub)
                    }
                }
            }
            .padding(12)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Theme.gold.opacity(0.12), lineWidth: 1)
            )
            .padding(.horizontal, 18)
            .padding(.top, 8)

            if searchQuery.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 32))
                        .foregroundStyle(Theme.sub)
                    Text("Search for players by name")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.sub)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if searchResults.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "person.slash")
                        .font(.system(size: 32))
                        .foregroundStyle(Theme.sub)
                    Text("No players found")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.sub)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(searchResults) { profile in
                            NavigationLink(value: profile.id) {
                                SearchResultRow(profile: profile, isMe: profile.id == auth.userId)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                }
            }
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
                    searchResults = try await profileRepo.searchPlayers(query: newValue)
                } catch {
                    if !Task.isCancelled {
                        print("Search error: \(error)")
                    }
                }
            }
        }
    }

    // MARK: - Data Loading

    private func loadData() async {
        guard let uid = auth.userId else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            // Load friends
            let acceptedFriends = try await friendshipRepo.fetchAcceptedFriends(userId: uid)
            let friendIds = acceptedFriends.map { f in
                f.user_id == uid ? f.friend_id : f.user_id
            }
            let profiles = try await profileRepo.fetchProfiles(ids: friendIds)
            friends = acceptedFriends
            friendProfiles = profiles

            // Load requests
            let pendingRequests = try await friendshipRepo.fetchPendingRequests(userId: uid)
            let requestorIds = pendingRequests.map { $0.user_id }
            let reqProfiles = try await profileRepo.fetchProfiles(ids: requestorIds)
            requests = pendingRequests
            requestProfiles = reqProfiles

            // Load unread count
            unreadMessageCount = try await messageRepo.fetchUnreadCount(userId: uid)
        } catch {
            print("SocialView load error: \(error)")
        }
    }

    private func acceptRequest(_ f: Friendship) async {
        do {
            try await friendshipRepo.acceptFriendRequest(id: f.id)
            await loadData()
        } catch {
            print("Accept request error: \(error)")
        }
    }

    private func declineRequest(_ f: Friendship) async {
        do {
            try await friendshipRepo.declineFriendRequest(id: f.id)
            await loadData()
        } catch {
            print("Decline request error: \(error)")
        }
    }
}

// MARK: - Friend Row

private struct FriendRow: View {
    let profile: Profile

    var body: some View {
        HStack(spacing: 14) {
            AvatarView(url: profile.avatar_url, size: 44)

            VStack(alignment: .leading, spacing: 2) {
                Text(profile.display_name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(profile.sport.capitalized)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.sub)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.sub)
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.gold.opacity(0.12), lineWidth: 1)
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
            HStack(spacing: 14) {
                AvatarView(url: profile.avatar_url, size: 44)

                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.display_name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text("Wants to be your friend")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.sub)
                }

                Spacer()
            }

            HStack(spacing: 10) {
                Button(action: onAccept) {
                    Text("Accept")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .foregroundStyle(.white)
                        .background(Theme.purple)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                Button(action: onDecline) {
                    Text("Decline")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .foregroundStyle(Theme.text)
                        .background(Theme.bg)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Theme.sub.opacity(0.3), lineWidth: 1)
                        )
                }
            }
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.gold.opacity(0.12), lineWidth: 1)
        )
    }
}

// MARK: - Search Result Row

private struct SearchResultRow: View {
    let profile: Profile
    let isMe: Bool

    var body: some View {
        HStack(spacing: 14) {
            AvatarView(url: profile.avatar_url, size: 44)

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
                Text("Rating: \(profile.rating)")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.sub)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.sub)
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.gold.opacity(0.12), lineWidth: 1)
        )
    }
}
