//
//  HomeView.swift
//  The League
//
//  Created by John Dsouza on 2/25/26.
//

import SwiftUI

struct HomeView: View {
    @ObservedObject var auth: AuthViewModel
    @EnvironmentObject var locationManager: LocationManager

    // TODO: pull from real profile
    let divisionName = "Atlanta Division"
    let rank = 18
    let myRating = 1003
    let delta = +12

    @State private var nearbyPlayers: [NearbyPlayer] = []
    @State private var isLoading = false
    @State private var loadError: String?

    private let nearbyRepo = NearbyRepository()
    private let locationRepo = LocationRepository()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {

                    // MARK: Header
                    VStack(alignment: .leading, spacing: 4) {
                        Text("The League")
                            .font(.system(size: 28, weight: .semibold))
                        Text(divisionName)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.sub)
                    }
                    .padding(.top, 6)

                    // MARK: Rank block
                    VStack(alignment: .leading, spacing: 6) {
                        Text("#\(rank)")
                            .font(.system(size: 44, weight: .semibold, design: .serif))
                            .foregroundStyle(Theme.text)

                        Text("Your Rank")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .textCase(.uppercase)
                            .tracking(1.2)

                        HStack(spacing: 10) {
                            Text("Rating \(myRating)")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.text)
                            RatingDeltaChip(delta: delta)
                        }
                    }

                    // MARK: Location status card
                    LocationStatusCard(locationManager: locationManager)

                    // Gold divider
                    Rectangle()
                        .fill(Theme.gold.opacity(0.55))
                        .frame(height: 1)
                        .padding(.vertical, 4)

                    // MARK: Nearby players
                    if isLoading {
                        HStack {
                            Spacer()
                            ProgressView("Finding nearby players…")
                                .foregroundStyle(Theme.sub)
                            Spacer()
                        }
                        .padding(.vertical, 20)
                    } else {
                        let players = nearbyPlayers.isEmpty ? NearbyPlayer.mocks : nearbyPlayers
                        let usingMock = nearbyPlayers.isEmpty

                        if usingMock {
                            HStack(spacing: 6) {
                                Image(systemName: "info.circle")
                                Text("Sample players — real data loads after location is granted")
                            }
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                        }

                        if let err = loadError {
                            Text(err)
                                .font(.system(size: 12))
                                .foregroundStyle(.red)
                        }

                        if let featured = players.first {
                            SectionHeader(title: "Featured Match")
                            FeaturedMatchCard(player: featured, myRating: myRating) {
                                // TODO: challenge
                            }
                        }

                        if players.count > 1 {
                            SectionHeader(title: "More Matches")
                            VStack(spacing: 10) {
                                ForEach(players.dropFirst()) { p in
                                    CompactPlayerRow(player: p, myRating: myRating) {
                                        // TODO: challenge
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
        .onAppear {
            locationManager.requestPermission()
            if locationManager.authorizationStatus == .authorizedWhenInUse ||
               locationManager.authorizationStatus == .authorizedAlways {
                locationManager.startUpdating()
            }
        }
        .onChange(of: locationManager.location?.coordinate.latitude) { _, _ in
            Task { await loadNearby() }
        }
    }

    private func loadNearby() async {
        guard let loc = locationManager.location else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            try await locationRepo.upsertLocation(
                lat: loc.coordinate.latitude,
                lng: loc.coordinate.longitude
            )
            nearbyPlayers = try await nearbyRepo.fetchNearby(
                lat: loc.coordinate.latitude,
                lng: loc.coordinate.longitude
            )
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }
}

// MARK: - Location Status Card

struct LocationStatusCard: View {
    @ObservedObject var locationManager: LocationManager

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

#Preview {
    HomeView(auth: AuthViewModel())
        .environmentObject(LocationManager())
}
