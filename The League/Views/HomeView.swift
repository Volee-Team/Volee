//
//  HomeView.swift
//  The League
//
//  Created by John Dsouza on 2/25/26.
//

import SwiftUI

struct HomeView: View {
    // Temporary mock data (replace with Supabase later)
    let divisionName = "Atlanta Division"
    let rank = 18
    let rating = 1003
    let delta = +12

    let featured = PlayerCardModel(
        name: "Michael P.",
        sport: "pickleball",
        rating: 1011,
        distanceMiles: 2.4,
        winChance: 0.53
    )

    let more: [PlayerCardModel] = [
        .init(name: "Alex R.", sport: "pickleball", rating: 998, distanceMiles: 3.1, winChance: 0.56),
        .init(name: "Sam K.", sport: "pickleball", rating: 1020, distanceMiles: 4.8, winChance: 0.49),
        .init(name: "Jordan L.", sport: "pickleball", rating: 990, distanceMiles: 1.9, winChance: 0.58),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {

                    // Header
                    VStack(alignment: .leading, spacing: 4) {
                        Text("The League")
                            .font(.system(size: 28, weight: .semibold, design: .default))

                        Text(divisionName)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.sub)
                    }
                    .padding(.top, 6)

                    // Rank block (no card, premium whitespace)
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
                            Text("Rating \(rating)")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.text)

                            RatingDeltaChip(delta: delta)
                        }
                    }

                    // Thin gold divider
                    Rectangle()
                        .fill(Theme.gold.opacity(0.55))
                        .frame(height: 1)
                        .padding(.vertical, 6)

                    // Featured Match
                    SectionHeader(title: "Featured Match")
                    FeaturedMatchCard(model: featured) {
                        // TODO: hook to create challenge
                    }

                    // More matches
                    SectionHeader(title: "More Matches")
                    VStack(spacing: 10) {
                        ForEach(more) { p in
                            CompactPlayerRow(model: p) {
                                // TODO: hook to create challenge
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
                    Button {
                        // TODO: settings
                    } label: {
                        Image(systemName: "gearshape")
                            .foregroundStyle(Theme.purple)
                    }
                }
            }
        }
    }
}

// MARK: - Components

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
    let model: PlayerCardModel
    let onChallenge: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.name)
                        .font(.system(size: 20, weight: .semibold))

                    Text("Rating \(model.rating)")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.sub)

                    Text("\(model.distanceMiles, specifier: "%.1f") mi away")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.sub)
                }

                Spacer()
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
    let model: PlayerCardModel
    let onChallenge: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.name)
                    .font(.system(size: 16, weight: .semibold))
                Text("Rating \(model.rating) • \(model.distanceMiles, specifier: "%.1f") mi")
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

// MARK: - Model

struct PlayerCardModel: Identifiable {
    let id = UUID()
    let name: String
    let sport: String
    let rating: Int
    let distanceMiles: Double
    let winChance: Double
}

#Preview {
    HomeView()
}
