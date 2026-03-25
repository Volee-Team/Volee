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
    @State private var isLoadingProfile = false
    @State private var isLoadingNearby = false
    @State private var loadError: String?
    @State private var challengeTarget: NearbyPlayer?
    @State private var hasLoadedNearby = false

    private let profileRepo = ProfileRepository()
    private let nearbyRepo = NearbyRepository()
    private let locationRepo = LocationRepository()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {

                    // MARK: Header
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Volee")
                            .font(.system(size: 28, weight: .semibold))
                        if let profile = myProfile {
                            Text(profile.sport.capitalized)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Theme.sub)
                        }
                    }
                    .padding(.top, 6)

                    // MARK: Profile / Rating block
                    if isLoadingProfile {
                        ProgressView()
                            .padding(.vertical, 8)
                    } else if let profile = myProfile {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(profile.display_name)
                                .font(.system(size: 28, weight: .semibold, design: .serif))
                                .foregroundStyle(Theme.text)

                            Text("Rating")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.sub)
                                .textCase(.uppercase)
                                .tracking(1.2)

                            Text("\(profile.rating)")
                                .font(.system(size: 36, weight: .semibold, design: .serif))
                                .foregroundStyle(Theme.text)
                        }
                    }

                    // MARK: Location status card
                    LocationStatusCard(locationManager: locationManager)

                    // Gold divider
                    Rectangle()
                        .fill(Theme.gold.opacity(0.55))
                        .frame(height: 1)
                        .padding(.vertical, 4)

                    // MARK: Errors (always visible)
                    if let err = loadError {
                        Text(err)
                            .font(.system(size: 12))
                            .foregroundStyle(.red)
                            .padding(.vertical, 4)
                    }

                    // MARK: Nearby players
                    if isLoadingNearby {
                        HStack {
                            Spacer()
                            ProgressView("Finding nearby players…")
                                .foregroundStyle(Theme.sub)
                            Spacer()
                        }
                        .padding(.vertical, 20)
                    } else if locationManager.authorizationStatus == .denied ||
                              locationManager.authorizationStatus == .restricted {
                        EmptyStateView(
                            icon: "location.slash",
                            message: "Enable location access to find nearby players"
                        )
                    } else if locationManager.authorizationStatus == .notDetermined {
                        EmptyStateView(
                            icon: "location",
                            message: "Grant location access to see players near you"
                        )
                    } else if nearbyPlayers.isEmpty && locationManager.location != nil {
                        if let nearest = nearestPlayer {
                            SectionHeader(title: "Nearest Player")
                            NearestPlayerBanner(player: nearest, myRating: myProfile?.rating ?? 1000) {
                                challengeTarget = nearest
                            }
                        } else if loadError == nil {
                            EmptyStateView(
                                icon: "person.2.slash",
                                message: "No other players found yet"
                            )
                        }
                    } else if !nearbyPlayers.isEmpty {
                        SectionHeader(title: "Featured Match")
                        FeaturedMatchCard(
                            player: nearbyPlayers[0],
                            myRating: myProfile?.rating ?? 1000
                        ) {
                            challengeTarget = nearbyPlayers[0]
                        }

                        if nearbyPlayers.count > 1 {
                            SectionHeader(title: "More Matches")
                            VStack(spacing: 10) {
                                ForEach(nearbyPlayers.dropFirst()) { p in
                                    CompactPlayerRow(
                                        player: p,
                                        myRating: myProfile?.rating ?? 1000
                                    ) {
                                        challengeTarget = p
                                    }
                                }
                            }
                        }
                    }

                    Spacer(minLength: 18)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
            .background(Theme.bg)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { } label: {
                        Image(systemName: "gearshape")
                            .foregroundStyle(Theme.purple)
                    }
                }
            }
        }
        .task {
            await loadProfile()
            // Wait briefly for location to arrive, then load nearby
            for _ in 0..<20 {
                if locationManager.location != nil { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
            if locationManager.location != nil && !hasLoadedNearby {
                hasLoadedNearby = true
                await loadNearby()
            }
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
            Task { await loadNearby() }
        }
        .sheet(item: $challengeTarget) { player in
            if let uid = auth.userId {
                SendChallengeView(player: player, myUserId: uid) {
                    // challenge sent successfully
                }
            }
        }
    }

    // MARK: - Data loading

    private func loadProfile() async {
        guard let uid = auth.userId else { return }
        isLoadingProfile = true
        defer { isLoadingProfile = false }
        myProfile = try? await profileRepo.fetchMyProfile(userId: uid)
    }

    private func loadNearby() async {
        guard let loc = locationManager.location else { return }
        let lat = loc.coordinate.latitude
        let lng = loc.coordinate.longitude
        isLoadingNearby = true
        defer { isLoadingNearby = false }
        do {
            try await locationRepo.upsertLocation(lat: lat, lng: lng)
            let players = try await nearbyRepo.fetchNearby(lat: lat, lng: lng)
            nearbyPlayers = players
            // If no one is within 25 miles, show the single nearest player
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

// MARK: - Empty State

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

// MARK: - Location Status Card

struct LocationStatusCard: View {
    var locationManager: LocationManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 8, height: 8)

                Text(statusTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text)

                Spacer()

                if locationManager.authorizationStatus == .notDetermined {
                    Button("Enable") {
                        locationManager.requestPermission()
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.purple)
                }
            }

            if let loc = locationManager.location {
                Text(String(
                    format: "%.4f°, %.4f°",
                    loc.coordinate.latitude,
                    loc.coordinate.longitude
                ))
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.sub)
            } else if locationManager.authorizationStatus == .authorizedWhenInUse ||
                      locationManager.authorizationStatus == .authorizedAlways {
                Text("Acquiring location…")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
            } else if locationManager.authorizationStatus == .denied {
                Text("Go to Settings → Privacy → Location Services to re-enable.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
            }
        }
        .padding(12)
        .background(dotColor.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(dotColor.opacity(0.2), lineWidth: 1)
        )
    }

    private var dotColor: Color {
        switch locationManager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            return locationManager.location != nil ? .green : Theme.gold
        case .denied, .restricted:
            return .red
        default:
            return Theme.gold
        }
    }

    private var statusTitle: String {
        switch locationManager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            return locationManager.location != nil ? "Location Active" : "Getting location…"
        case .denied:
            return "Location Disabled"
        case .restricted:
            return "Location Restricted"
        default:
            return "Location Permission Needed"
        }
    }
}

// MARK: - Sub-components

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

struct RatingDeltaChip: View {
    let delta: Int
    var body: some View {
        let up = delta >= 0
        HStack(spacing: 6) {
            Image(systemName: up ? "arrow.up" : "arrow.down")
            Text("\(up ? "+" : "")\(delta)")
        }
        .font(.system(size: 13, weight: .semibold))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.gold.opacity(0.14))
        .foregroundStyle(up ? Theme.purple : .red)
        .clipShape(Capsule())
    }
}

struct FeaturedMatchCard: View {
    let player: NearbyPlayer
    let myRating: Int
    let onChallenge: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(player.display_name)
                        .font(.system(size: 20, weight: .semibold))
                    Text("Rating \(player.rating)")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.sub)
                    Text(String(format: "%.1f mi away", player.distance_miles))
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.sub)
                }
                Spacer()
                WinChancePill(chance: player.winProbability(myRating: myRating))
            }

            Button(action: onChallenge) {
                Text("Challenge")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .foregroundStyle(Color.white)
                    .background(Theme.purple)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Theme.gold.opacity(0.25), lineWidth: 1)
                )
        )
        .shadow(color: .black.opacity(0.06), radius: 10, x: 0, y: 6)
    }
}

struct CompactPlayerRow: View {
    let player: NearbyPlayer
    let myRating: Int
    let onChallenge: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(player.display_name)
                    .font(.system(size: 16, weight: .semibold))
                Text(String(format: "Rating %d • %.1f mi", player.rating, player.distance_miles))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.sub)
            }
            Spacer()
            Button(action: onChallenge) {
                Text("Challenge")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .foregroundStyle(Theme.purple)
                    .background(Theme.purple.opacity(0.10))
                    .clipShape(Capsule())
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.gold.opacity(0.12), lineWidth: 1)
        )
    }
}

struct WinChancePill: View {
    let chance: Double
    var body: some View {
        Text("\(Int(chance * 100))%")
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Theme.gold.opacity(0.14))
            .foregroundStyle(Theme.text)
            .clipShape(Capsule())
    }
}

// MARK: - Nearest Player Banner (outside 25-mile fallback)

struct NearestPlayerBanner: View {
    let player: NearbyPlayer
    let myRating: Int
    let onChallenge: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "location.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
                Text(String(format: "%.0f mi away — outside your local area", player.distance_miles))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.sub)
            }

            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(player.display_name)
                        .font(.system(size: 20, weight: .semibold))
                    Text("Rating \(player.rating)")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.sub)
                }
                Spacer()
                WinChancePill(chance: player.winProbability(myRating: myRating))
            }

            Button(action: onChallenge) {
                Text("Challenge")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .foregroundStyle(Color.white)
                    .background(Theme.purple)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Theme.sub.opacity(0.15), lineWidth: 1)
                )
        )
    }
}

#Preview {
    HomeView(auth: AuthViewModel())
        .environment(LocationManager())
}
