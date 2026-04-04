//
//  HomeView.swift
//  Volee
//
//  Created by John Dsouza on 2/25/26.
//

import SwiftUI
internal import CoreLocation

struct HomeView: View {
    @ObservedObject var auth: AuthViewModel
    @Environment(LocationManager.self) private var locationManager

    @State private var myProfile: Profile?
    @State private var nearbyPlayers: [NearbyPlayer] = []
    @State private var nearestPlayer: NearbyPlayer?
    @State private var ladderPosition: Int?
    @State private var totalPlayers: Int = 0
    @State private var myMatches: [Match] = []
    @State private var pendingChallengeCount: Int = 0
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var challengeTarget: NearbyPlayer?
    @State private var hasLoadedNearby = false

    private let profileRepo = ProfileRepository()
    private let nearbyRepo = NearbyRepository()
    private let locationRepo = LocationRepository()
    private let matchRepo = MatchRepository()
    private let challengeRepo = ChallengeRepository()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {

                    // MARK: Header — Rich mauve background
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Volee")
                                .font(.system(size: 30, weight: .bold))
                                .foregroundStyle(.white)
                            if let profile = myProfile {
                                Text(profile.display_name)
                                    .font(.system(size: 20, weight: .medium, design: .serif))
                                    .foregroundStyle(.white.opacity(0.75))
                            }
                        }
                        Spacer()
                        if let profile = myProfile {
                            AvatarView(url: profile.avatar_url, size: 44, name: profile.display_name)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 14)
                    .background(Theme.headerBg)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    // MARK: Error
                    if let err = loadError {
                        Text(err)
                            .font(.system(size: 12))
                            .foregroundStyle(.red)
                    }

                    // MARK: Rank + Record Card
                    if let profile = myProfile {
                        RankRecordCard(
                            ladderPosition: ladderPosition,
                            totalPlayers: totalPlayers,
                            wins: wins,
                            losses: losses,
                            streak: currentStreak
                        )
                    }

                    // MARK: Pending Challenges Banner
                    if pendingChallengeCount > 0 {
                        PendingChallengesBanner(count: pendingChallengeCount)
                    }

                    // Gold divider
                    Rectangle()
                        .fill(Theme.gold.opacity(0.45))
                        .frame(height: 1)
                        .padding(.vertical, 2)

                    // MARK: Players in Your Area
                    if isLoading {
                        HStack {
                            Spacer()
                            ProgressView("Finding players nearby...")
                                .foregroundStyle(Theme.sub)
                            Spacer()
                        }
                        .padding(.vertical, 24)
                    } else if locationManager.authorizationStatus == .denied ||
                              locationManager.authorizationStatus == .restricted {
                        EmptyStateView(
                            icon: "location.slash",
                            message: "Enable location access to find nearby players"
                        )
                    } else if locationManager.authorizationStatus == .notDetermined {
                        VStack(spacing: 12) {
                            EmptyStateView(
                                icon: "location",
                                message: "Grant location access to find players near you"
                            )
                            Button {
                                locationManager.requestPermission()
                            } label: {
                                Text("Enable Location")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 10)
                                    .background(Theme.purple)
                                    .clipShape(Capsule())
                            }
                        }
                    } else if !nearbyPlayers.isEmpty {
                        SectionHeader(title: "Players in Your Area")

                        VStack(spacing: 10) {
                            ForEach(nearbyPlayers) { player in
                                NavigationLink(value: player.id) {
                                    PlayerCard(
                                        player: player,
                                        ladderPosition: playerLadderPosition(for: player),
                                        onChallenge: { challengeTarget = player }
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else if let nearest = nearestPlayer {
                        SectionHeader(title: "Nearest Player")

                        NavigationLink(value: nearest.id) {
                            NearestPlayerCard(player: nearest) {
                                challengeTarget = nearest
                            }
                        }
                        .buttonStyle(.plain)

                        Text("No players found in your area yet")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sub.opacity(0.6))
                            .frame(maxWidth: .infinity)
                    } else if locationManager.location != nil {
                        EmptyStateView(
                            icon: "person.2.slash",
                            message: "No players found yet. Be the first in your area!"
                        )
                    }

                    Spacer(minLength: 18)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
            .background(Theme.bg)
            .navigationDestination(for: UUID.self) { playerId in
                PlayerProfileView(playerId: playerId, auth: auth)
            }
        }
        .task {
            await loadProfile()
            await loadChallenges()
            // Wait briefly for location to arrive, then load nearby
            for _ in 0..<20 {
                if locationManager.location != nil { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
            if locationManager.location != nil && !hasLoadedNearby {
                hasLoadedNearby = true
                await loadNearby()
            }
            isLoading = false
        }
        .onAppear {
            hasLoadedNearby = false
            locationManager.requestPermission()
            if locationManager.authorizationStatus == .authorizedWhenInUse ||
               locationManager.authorizationStatus == .authorizedAlways {
                locationManager.requestSingleLocation()
            }
        }
        .onChange(of: locationManager.location?.coordinate.latitude) { _, _ in
            guard !hasLoadedNearby else { return }
            hasLoadedNearby = true
            Task {
                await loadNearby()
                isLoading = false
            }
        }
        .sheet(item: $challengeTarget) { player in
            if let uid = auth.userId {
                SendChallengeView(player: player, myUserId: uid) {
                    // challenge sent
                }
            }
        }
    }

    // MARK: - Computed Properties

    private var wins: Int {
        guard let uid = auth.userId else { return 0 }
        return myMatches.filter { $0.winner == uid }.count
    }

    private var losses: Int {
        guard let uid = auth.userId else { return 0 }
        return myMatches.filter { $0.winner != uid }.count
    }

    private var currentStreak: (count: Int, isWin: Bool) {
        guard let uid = auth.userId, !myMatches.isEmpty else { return (0, true) }
        let sorted = myMatches.sorted { ($0.played_at ?? .distantPast) > ($1.played_at ?? .distantPast) }
        guard let first = sorted.first else { return (0, true) }
        let isWin = first.winner == uid
        var count = 0
        for match in sorted {
            if (match.winner == uid) == isWin {
                count += 1
            } else {
                break
            }
        }
        return (count, isWin)
    }

    private func playerLadderPosition(for player: NearbyPlayer) -> Int? {
        // Approximate: we don't have the full ladder loaded here,
        // but we can use rating to estimate if we have ranked profiles
        return nil // Will be populated from ranked data
    }

    // MARK: - Data Loading

    private func loadProfile() async {
        guard let uid = auth.userId else { return }
        do {
            myProfile = try await profileRepo.fetchMyProfile(userId: uid)
            myMatches = try await matchRepo.fetchMyMatches(userId: uid)

            // Get ladder position
            let ranked = try await profileRepo.fetchRankedProfiles(sport: myProfile?.sport)
            totalPlayers = ranked.count
            ladderPosition = ranked.firstIndex(where: { $0.id == uid }).map { $0 + 1 }
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func loadChallenges() async {
        guard let uid = auth.userId else { return }
        do {
            let challenges = try await challengeRepo.fetchMyChallenges(userId: uid)
            pendingChallengeCount = challenges.filter { $0.status == "pending" && $0.to_user == uid }.count
        } catch {
            // Non-critical, just don't show banner
        }
    }

    private func loadNearby() async {
        guard let loc = locationManager.location else { return }
        let lat = loc.coordinate.latitude
        let lng = loc.coordinate.longitude
        do {
            try await locationRepo.upsertLocation(lat: lat, lng: lng)
            let players = try await nearbyRepo.fetchNearby(lat: lat, lng: lng)
            nearbyPlayers = players
            if players.isEmpty {
                nearestPlayer = try await nearbyRepo.fetchNearest(lat: lat, lng: lng)
            } else {
                nearestPlayer = nil
            }
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }
}

// MARK: - Rank + Record Card

private struct RankRecordCard: View {
    let ladderPosition: Int?
    let totalPlayers: Int
    let wins: Int
    let losses: Int
    let streak: (count: Int, isWin: Bool)

    var body: some View {
        HStack(spacing: 0) {
            // Rank
            VStack(spacing: 4) {
                if let pos = ladderPosition {
                    Text(ordinal(pos))
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(.white)
                } else {
                    Text("--")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(.white.opacity(0.6))
                }
                Text("RANK")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .tracking(1.2)
                if totalPlayers > 0 {
                    Text("of \(totalPlayers)")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(maxWidth: .infinity)

            GoldDivider(color: .white)

            // Record
            VStack(spacing: 4) {
                Text("\(wins)-\(losses)")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(.white)
                Text("RECORD")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .tracking(1.2)
                if wins + losses > 0 {
                    Text("\(Int(Double(wins) / Double(wins + losses) * 100))% win")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(maxWidth: .infinity)

            GoldDivider(color: .white)

            // Streak
            VStack(spacing: 4) {
                if streak.count > 0 {
                    Text("\(streak.isWin ? "W" : "L")\(streak.count)")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(streak.isWin ? .green : .red)
                } else {
                    Text("--")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(.white.opacity(0.6))
                }
                Text("STREAK")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .tracking(1.2)
                Text(streak.count > 0 ? (streak.isWin ? "on fire" : "bounce back") : "play a match")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 18)
        .padding(.horizontal, 8)
        .background(Theme.purple)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func ordinal(_ n: Int) -> String {
        let ones = n % 10
        let tens = (n / 10) % 10
        let suffix: String
        if tens == 1 { suffix = "th" }
        else if ones == 1 { suffix = "st" }
        else if ones == 2 { suffix = "nd" }
        else if ones == 3 { suffix = "rd" }
        else { suffix = "th" }
        return "\(n)\(suffix)"
    }
}

// MARK: - Pending Challenges Banner

private struct PendingChallengesBanner: View {
    let count: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 14))
                .foregroundStyle(Theme.purple)

            Text("You have \(count) pending challenge\(count == 1 ? "" : "s")")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.text)

            Spacer()

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.sub)
        }
        .padding(14)
        .background(Theme.purple.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.purple.opacity(0.2), lineWidth: 1)
        )
    }
}

// MARK: - Player Card

private struct PlayerCard: View {
    let player: NearbyPlayer
    let ladderPosition: Int?
    let onChallenge: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            AvatarView(url: player.avatar_url, size: 44, name: player.display_name)

            VStack(alignment: .leading, spacing: 3) {
                Text(player.display_name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)

                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Image(systemName: "mappin.circle.fill")
                            .font(.system(size: 10))
                        Text("In your area")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.sub)
                }
            }

            Spacer()

            Button(action: onChallenge) {
                Text("Challenge")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .foregroundStyle(.white)
                    .background(Theme.purple)
                    .clipShape(Capsule())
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

// MARK: - Nearest Player Card (outside area fallback)

private struct NearestPlayerCard: View {
    let player: NearbyPlayer
    let onChallenge: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "location.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
                Text("Nearest player to you")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.sub)
            }

            HStack(spacing: 14) {
                AvatarView(url: player.avatar_url, size: 44, name: player.display_name)

                VStack(alignment: .leading, spacing: 3) {
                    Text(player.display_name)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.text)

                    Text(String(format: "%.0f mi away", player.distance_miles))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.sub)
                }

                Spacer()
            }

            Button(action: onChallenge) {
                Text("Challenge")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .foregroundStyle(.white)
                    .background(Theme.purple)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .padding(16)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Theme.sub.opacity(0.15), lineWidth: 1)
        )
    }
}

// MARK: - Shared Components

struct EmptyStateView: View {
    let icon: String
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 32))
                .foregroundStyle(Theme.sub)
            Text(message)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.sub)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }
}

struct SectionHeader: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.sub)
            .textCase(.uppercase)
            .tracking(1.2)
            .padding(.top, 6)
    }
}

private struct GoldDivider: View {
    var color: Color = Theme.gold
    var body: some View {
        Rectangle()
            .fill(color.opacity(0.45))
            .frame(width: 1, height: 44)
    }
}

#Preview {
    HomeView(auth: AuthViewModel())
        .environment(LocationManager())
}
