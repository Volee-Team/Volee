//
//  DoublesLadderView.swift
//  Volee
//
//  Doubles standings (REQ-ST1..ST6) plus the entry point for challenging
//  another team (REQ-C1).
//
//  A few things the PRD is explicit about that shape this screen:
//
//    * Everyone starts equal (REQ-ST1) and there is no minimum match
//      requirement (REQ-ST5), so a 0-0 team is a normal, valid state — not an
//      empty state to apologise for.
//    * A team that stops playing isn't penalised (REQ-ST6); its record just
//      freezes. So nothing here marks a team inactive.
//    * Any team may challenge any other, with no positional restriction
//      (REQ-C1). The challenge button is therefore on every row except your
//      own — deliberately not limited to nearby positions.
//

import SwiftUI

struct DoublesLadderView: View {
    let ladder: DoublesLadder
    let userId: UUID

    @StateObject private var vm = DoublesLadderViewModel()
    @State private var challengeTarget: DoublesStanding?

    var body: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()

            if vm.isLoading {
                ProgressView()
            } else {
                ScrollView {
                    VStack(spacing: 14) {
                        headerCard

                        if vm.standings.isEmpty {
                            emptyLadder
                        } else {
                            columnHeader
                            ForEach(vm.standings) { standing in
                                standingRow(standing)
                            }
                        }

                        Spacer(minLength: 30)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                }
            }
        }
        .navigationTitle("Ladder")
        .navigationBarTitleDisplayMode(.inline)
        .task { await vm.load(ladderId: ladder.id, userId: userId, seasonId: ladder.season_id) }
        .refreshable { await vm.load(ladderId: ladder.id, userId: userId, seasonId: ladder.season_id) }
        .sheet(item: $challengeTarget) { target in
            DoublesSendChallengeView(
                opponent: target,
                opponentNames: vm.rosterNames(for: target.team_id)
            ) {
                challengeTarget = nil
                Task { await vm.load(ladderId: ladder.id, userId: userId, seasonId: ladder.season_id) }
            }
        }
        .alert("Something went wrong",
               isPresented: Binding(get: { vm.errorText != nil },
                                    set: { if !$0 { vm.errorText = nil } })) {
            Button("OK", role: .cancel) { vm.errorText = nil }
        } message: {
            Text(vm.errorText ?? "")
        }
    }

    // MARK: - Header

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Season first. Ladders are labelled by gender + region only, so
            // two seasons give you two identical "Mens · Charlotte" headers —
            // and a ladder that looks like it's missing teams is usually just
            // a different season's ladder.
            if let seasonName = vm.seasonName {
                HStack(spacing: 6) {
                    Text(seasonName.uppercased())
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(0.6)
                        .foregroundStyle(Theme.purple)
                    if let state = vm.seasonState, state != .active {
                        Text(state.displayName)
                            .font(.system(size: 9, weight: .heavy))
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Theme.ochre.opacity(0.18), in: Capsule())
                            .foregroundStyle(Theme.ochre)
                    }
                }
            }

            Text(ladder.displayName)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Theme.text)
            Text("\(vm.standings.count) team\(vm.standings.count == 1 ? "" : "s") · ranked by record, then sets, then games")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)

            if !vm.incomingPending.isEmpty {
                Label("\(vm.incomingPending.count) challenge\(vm.incomingPending.count == 1 ? "" : "s") waiting on you",
                      systemImage: "bell.badge.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.ochre)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.gold.opacity(0.35), lineWidth: 1)
        )
    }

    private var columnHeader: some View {
        HStack {
            Text("#").frame(width: 24, alignment: .leading)
            Text("TEAM").frame(maxWidth: .infinity, alignment: .leading)
            Text("W-L").frame(width: 44, alignment: .trailing)
            Text("SETS").frame(width: 44, alignment: .trailing)
        }
        .font(.system(size: 10, weight: .heavy))
        .tracking(0.5)
        .foregroundStyle(Theme.sub)
        .padding(.horizontal, 12)
    }

    private var emptyLadder: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No teams yet")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.text)
            Text("Teams appear here as soon as they finish registering.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.sub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Row

    /// True when another team shares this position. Drives the "T1" prefix.
    private func isTied(_ s: DoublesStanding) -> Bool {
        vm.standings.filter { $0.position == s.position }.count > 1
    }

    private func standingRow(_ s: DoublesStanding) -> some View {
        let mine = vm.isMyTeam(s)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                // Ties share a rank (the view uses rank(), not row_number()),
                // so two teams genuinely both sit at "1". Without the T- prefix
                // that reads as a rendering bug rather than a real tie.
                Text(isTied(s) ? "T\(s.position)" : "\(s.position)")
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(mine ? .white : Theme.purple)
                    .frame(width: 30, alignment: .leading)

                // The TEAM is the competitor, so it leads. A four-player
                // roster as the headline pushed the record off the row and
                // made two teams hard to tell apart at a glance; the names
                // are the detail, and tapping the row opens them in full.
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .top, spacing: 6) {
                        Text(s.team_name?.isEmpty == false
                             ? (s.team_name ?? "")
                             : vm.rosterNames(for: s.team_id))
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(mine ? .white : Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        if mine {
                            Text("YOU")
                                .font(.system(size: 9, weight: .heavy))
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(.white.opacity(0.25), in: Capsule())
                                .foregroundStyle(.white)
                        }
                    }
                    // Only when the team is actually named — otherwise the
                    // headline already IS the roster and this repeats it.
                    if s.team_name?.isEmpty == false {
                        Text(vm.rosterShortNames(for: s.team_id))
                            .font(.system(size: 11))
                            .foregroundStyle(mine ? .white.opacity(0.85) : Theme.sub)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer()

                Text(s.record)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(mine ? .white : Theme.text)
                    .frame(width: 44, alignment: .trailing)
                Text(s.setsRecord)
                    .font(.system(size: 13))
                    .foregroundStyle(mine ? .white.opacity(0.85) : Theme.sub)
                    .frame(width: 44, alignment: .trailing)
            }

            if vm.canChallenge(s) {
                Button {
                    challengeTarget = s
                } label: {
                    Text("Challenge")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(Theme.purple.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .foregroundStyle(Theme.purple)
                }
                .buttonStyle(.haptic)
            } else if vm.myTeamId != nil, !vm.isMyTeam(s), vm.hasOpenChallenge(with: s.team_id) {
                Text("Challenge in progress")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.ochre)
            }
        }
        .padding(12)
        .background(mine ? Theme.purple : Theme.card,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(mine ? Color.clear : Theme.gold.opacity(0.3), lineWidth: 1)
        )
    }
}
