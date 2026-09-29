//
//  DoublesPastSeasonsView.swift
//  Volee
//
//  REQ-S3: prior seasons are archived and viewable read-only. Lists the
//  closed and archived seasons; each ladder opens its final standings with
//  no challenge buttons.
//

import SwiftUI

struct DoublesPastSeasonsView: View {
    let userId: UUID

    @Environment(\.dismiss) private var dismiss
    @State private var seasons: [DoublesSeason] = []
    @State private var ladders: [UUID: [DoublesLadder]] = [:]
    @State private var loading = true

    private let repo = DoublesRepository()

    var body: some View {
        VStack(spacing: 0) {
            VoleeHeader(title: "Past Seasons", eyebrow: VoleeFormatEyebrow.competitiveDoubles,
                        eyebrowTint: Theme.doubles,
                        leading: { VoleeBackButton { dismiss() } },
                        trailing: { EmptyView() })
            ZStack {
                Theme.bgGradient.ignoresSafeArea()
                if loading {
                    ProgressView()
                } else if seasons.isEmpty {
                    VStack(spacing: 6) {
                        Text("No finished seasons yet")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        Text("When a season ends, its final standings stay here.")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sub)
                    }
                    .padding(24)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(seasons) { season in
                                seasonCard(season)
                            }
                        }
                        .padding(16)
                        .padding(.bottom, 120)
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task { await load() }
    }

    private func seasonCard(_ season: DoublesSeason) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(season.name)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Theme.text)
            Text("\(season.starts_on) → \(season.ends_on)")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)
            ForEach(ladders[season.id] ?? []) { ladder in
                NavigationLink {
                    PastLadderScreen(season: season, ladder: ladder, userId: userId)
                } label: {
                    HStack {
                        Text(ladder.displayName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        Spacer()
                        Text("Final standings")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                    }
                    .padding(12)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.gold.opacity(0.5), lineWidth: 1))
                }
                .buttonStyle(.haptic)
            }
        }
        .padding(14)
        .voleeCard(cornerRadius: 14, opacity: 0.4)
    }

    private func load() async {
        defer { loading = false }
        let all = (try? await repo.fetchSeasons()) ?? []
        seasons = all.filter { $0.stateEnum == .closed || $0.stateEnum == .archived }
        for s in seasons {
            ladders[s.id] = (try? await repo.fetchLadders(seasonId: s.id)) ?? []
        }
    }
}

/// Its own view so Back pops this screen, not the season list.
private struct PastLadderScreen: View {
    let season: DoublesSeason
    let ladder: DoublesLadder
    let userId: UUID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            VoleeHeader(title: ladder.displayName, eyebrow: season.name.uppercased(),
                        eyebrowTint: Theme.doubles,
                        leading: { VoleeBackButton { dismiss() } },
                        trailing: { EmptyView() })
            DoublesLadderView(ladder: ladder, userId: userId, readOnly: true)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}
