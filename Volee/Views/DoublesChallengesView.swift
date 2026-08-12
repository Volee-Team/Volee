//
//  DoublesChallengesView.swift
//  Volee
//
//  Every challenge this player's team is involved in, and the actions
//  available at each point of the REQ-C4 state machine:
//
//      sent -> accepted | declined | expired -> scheduled -> played
//           -> reported -> confirmed
//
//  Which actions appear depends on which SIDE you're on — only the challenged
//  team can accept or decline, only the challenger can cancel — but the server
//  is the authority on that. This view hides actions it knows aren't yours so
//  the screen stays honest; the RPC still refuses if the state moved underneath
//  you between load and tap.
//
//  REQ-T1: any accepted member of a team may act for it, so nothing here
//  restricts actions to the person who created the team.
//

import SwiftUI

struct DoublesChallengesView: View {
    let ladder: DoublesLadder
    let userId: UUID

    @StateObject private var vm = DoublesLadderViewModel()
    @State private var working: UUID?
    @State private var errorText: String?
    @State private var scoreTarget: DoublesChallenge?
    /// REQ-F1: the occasion being rated, if the sheet is up.
    @State private var ratingTarget: DoublesPendingRating?
    /// REQ-C3: the challenge being accepted, when the roster is big enough
    /// that two of them have to be chosen.
    @State private var lineupTarget: DoublesChallenge?
    @State private var lineup: Set<UUID> = []
    /// Set rows per challenge id, so a confirming player can see the score
    /// they're being asked to agree to rather than confirming blind.
    @State private var reportedSets: [UUID: [DoublesMatchSet]] = [:]

    private let repo = DoublesRepository()

    var body: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()

            if vm.isLoading {
                ProgressView()
            } else if vm.myTeamId == nil {
                notEnrolled
            } else if vm.challenges.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(vm.challenges) { challenge in
                            challengeCard(challenge)
                        }
                        Spacer(minLength: 30)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                }
            }
        }
        .navigationTitle("Matches")
        .navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
        .refreshable { await reload() }
        .sheet(item: $scoreTarget) { challenge in
            DoublesReportScoreView(
                challenge: challenge,
                iAmChallenger: challenge.challenger_team_id == vm.myTeamId,
                opponentNames: opponentNames(for: challenge),
                myTeamNames: vm.myTeamId.map { vm.rosterNames(for: $0) } ?? "Your team",
                opponentShortNames: opponentShortNames(for: challenge),
                myTeamShortNames: vm.myTeamId.map { vm.rosterShortNames(for: $0) } ?? "Your team"
            ) {
                scoreTarget = nil
                Task { await reload() }
            }
        }
        .sheet(item: $lineupTarget) { challenge in
            lineupSheet(challenge)
        }
        .sheet(item: $ratingTarget) { pending in
            DoublesRateMatchView(pending: pending) {
                Task { await reload() }
            }
        }
        .alert("Couldn't do that",
               isPresented: Binding(get: { errorText != nil },
                                    set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) { errorText = nil }
        } message: {
            Text(errorText ?? "")
        }
    }

    private func reload() async {
        await vm.load(ladderId: ladder.id, userId: userId, seasonId: ladder.season_id)

        // Pull the set rows for anything I'm being asked to confirm, so the
        // Confirm button isn't a blind "yes".
        var loaded: [UUID: [DoublesMatchSet]] = [:]
        for c in vm.challenges {
            if let match = vm.matchAwaitingMyConfirmation(c, userId: userId),
               let sets = try? await repo.fetchSets(matchId: match.id) {
                loaded[c.id] = sets
            }
        }
        reportedSets = loaded
    }

    private func settle(_ match: DoublesMatch, _ c: DoublesChallenge, confirm: Bool) {
        working = c.id
        Task {
            defer { working = nil }
            do {
                try await repo.settleScore(matchId: match.id, confirm: confirm)
                await reload()
            } catch {
                errorText = DoublesEnrollmentViewModel.message(from: error)
            }
        }
    }

    private func opponentNames(for c: DoublesChallenge) -> String {
        guard let other = opponentTeamId(for: c) else { return "Opponent" }
        return vm.rosterNames(for: other)
    }

    private func opponentShortNames(for c: DoublesChallenge) -> String {
        guard let other = opponentTeamId(for: c) else { return "Opponent" }
        return vm.rosterShortNames(for: other)
    }

    private func opponentTeamId(for c: DoublesChallenge) -> UUID? {
        guard let mine = vm.myTeamId else { return nil }
        return c.challenger_team_id == mine ? c.challenged_team_id : c.challenger_team_id
    }

    // MARK: - Card

    private func challengeCard(_ c: DoublesChallenge) -> some View {
        let mine = vm.myTeamId
        let iAmChallenger = c.challenger_team_id == mine
        let state = c.stateEnum ?? .sent

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                statePill(state)
                Spacer()
                if c.kindEnum == .flex {
                    Text("FLEX")
                        .font(.system(size: 9, weight: .heavy))
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Theme.teal.opacity(0.18), in: Capsule())
                        .foregroundStyle(Theme.teal)
                }
            }

            Text(opponentNames(for: c))
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.text)

            Text(iAmChallenger ? "You challenged them" : "They challenged you")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)

            if let when = c.scheduled_for {
                detailLine(icon: "calendar", text: when.formatted(date: .abbreviated, time: .shortened))
            }
            if let place = c.location_name, !place.isEmpty {
                detailLine(icon: "mappin.and.ellipse", text: place)
            }
            if let msg = c.message, !msg.isEmpty {
                Text("“\(msg)”")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }

            actions(for: c, state: state, iAmChallenger: iAmChallenger)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.gold.opacity(0.3), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func actions(for c: DoublesChallenge,
                         state: DoublesChallengeState,
                         iAmChallenger: Bool) -> some View {
        let busy = working == c.id

        switch state {
        case .sent where !iAmChallenger:
            // Only the challenged team may answer (REQ-C4).
            HStack(spacing: 10) {
                Button("Decline") { act(c, .decline) }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.terracotta)
                    .buttonStyle(.haptic)
                Spacer()
                Button("Accept") {
                    // A pair has no lineup to pick. Anything bigger does.
                    if (vm.myTeamId.map { vm.rosterCount(for: $0) } ?? 2) > 2 {
                        lineup = []
                        lineupTarget = c
                    } else {
                        act(c, .accept)
                    }
                }
                    .buttonStyle(.voleePrimary)
                    .frame(maxWidth: 150)
            }
            .disabled(busy)
            .opacity(busy ? 0.5 : 1)

        case .sent:
            HStack {
                Text("Waiting for them to respond")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
                Spacer()
                Button("Cancel") { act(c, .cancel) }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.terracotta)
                    .buttonStyle(.haptic)
            }
            .disabled(busy)
            .opacity(busy ? 0.5 : 1)

        case .accepted, .scheduled, .played:
            if c.kindEnum == .flex {
                // REQ-FP1 — flex is never scored, so offering a score button
                // would be a dead end the server rejects.
                Text("Flex match — no score needed. Enjoy it.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
            } else {
                Button("Report score") { scoreTarget = c }
                    .buttonStyle(.voleePrimary)
            }

        case .reported:
            // REQ-C5: the OTHER team confirms. If the report came from my own
            // team there is nothing for me to do but wait — showing Confirm
            // here would be a button the server always refuses.
            if let match = vm.matchAwaitingMyConfirmation(c, userId: userId) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("They reported a result. Does it look right?")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text)

                    if let sets = reportedSets[c.id], !sets.isEmpty {
                        Text(sets.map(\.displayScore).joined(separator: ", "))
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Theme.text)
                    } else if match.wasDefaulted {
                        Text("Recorded as a \(match.default_reason == "no_show" ? "no-show" : "withdrawal").")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sub)
                    }

                    HStack(spacing: 10) {
                        Button("Dispute") { settle(match, c, confirm: false) }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.terracotta)
                            .buttonStyle(.haptic)
                        Spacer()
                        Button("Confirm") { settle(match, c, confirm: true) }
                            .buttonStyle(.voleePrimary)
                            .frame(maxWidth: 150)
                    }
                    .disabled(busy)
                    .opacity(busy ? 0.5 : 1)
                }
            } else {
                Text("Score reported — waiting on them to confirm.")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.ochre)
            }

        case .confirmed:
            VStack(alignment: .leading, spacing: 10) {
                Text("Result confirmed and counted.")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.sage)

                // REQ-F1. Offered where the match lives as well as on the hub,
                // and only while it's actually unrated — the server is the
                // authority, this just avoids showing a button it would
                // refuse.
                if let match = vm.matches[c.id], vm.unratedMatchIds.contains(match.id) {
                    Button("How was it?") {
                        ratingTarget = DoublesPendingRating(
                            kind: "competitive",
                            match_id: match.id,
                            flex_request_id: nil,
                            played_at: nil,
                            title: opponentNames(for: c)
                        )
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.purple)
                    .buttonStyle(.haptic)
                    .accessibilityIdentifier("doubles_rate_match")
                }
            }

        case .declined, .expired, .cancelled:
            EmptyView()
        }
    }

    /// REQ-C3 — who's actually playing. Only reachable from a 3-4 player
    /// roster, so it never asks a pair a question with one answer.
    private func lineupSheet(_ challenge: DoublesChallenge) -> some View {
        let roster = vm.myTeamId.map { vm.acceptedRoster(for: $0) } ?? []
        return NavigationStack {
            ZStack {
                Theme.bgGradient.ignoresSafeArea()
                VStack(alignment: .leading, spacing: 14) {
                    Text("Your team has \(roster.count) players. Pick the two playing this match.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)

                    ForEach(roster, id: \.player_id) { m in
                        let on = lineup.contains(m.player_id)
                        Button {
                            withAnimation(.spring(duration: 0.2)) {
                                if on { lineup.remove(m.player_id) }
                                // Two and only two — silently ignoring the
                                // third tap is confusing, so the rows go
                                // inert instead and the count says why.
                                else if lineup.count < 2 { lineup.insert(m.player_id) }
                            }
                        } label: {
                            HStack {
                                Text(vm.names[m.player_id] ?? "Player")
                                    .font(.system(size: 15, weight: on ? .semibold : .regular))
                                    .foregroundStyle(Theme.text)
                                Spacer()
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(on ? Theme.purple : Theme.sub)
                            }
                            .padding(14)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.haptic)
                        .opacity(!on && lineup.count >= 2 ? 0.45 : 1)
                    }

                    Text("\(lineup.count) of 2 chosen")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)

                    Button("Accept challenge") {
                        let picked = Array(lineup)
                        lineupTarget = nil
                        act(challenge, .accept, players: picked)
                    }
                    .buttonStyle(.voleePrimary)
                    .disabled(lineup.count != 2)
                    .opacity(lineup.count == 2 ? 1 : 0.5)

                    Spacer()
                }
                .padding(18)
            }
            .navigationTitle("Who's playing?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { lineupTarget = nil }
                }
            }
        }
    }

    private func act(_ c: DoublesChallenge,
                     _ action: DoublesRepository.ChallengeAction,
                     players: [UUID]? = nil) {
        working = c.id
        Task {
            defer { working = nil }
            do {
                try await repo.respondToChallenge(challengeId: c.id, action: action, players: players)
                await reload()
            } catch {
                errorText = DoublesEnrollmentViewModel.message(from: error)
            }
        }
    }

    // MARK: - Pieces

    private func statePill(_ state: DoublesChallengeState) -> some View {
        let (text, tint): (String, Color) = switch state {
        case .sent:      ("Pending", Theme.ochre)
        case .accepted:  ("Accepted", Theme.sage)
        case .scheduled: ("Scheduled", Theme.sage)
        case .played:    ("Played", Theme.teal)
        case .reported:  ("Awaiting confirm", Theme.ochre)
        case .confirmed: ("Final", Theme.sage)
        case .declined:  ("Declined", Theme.terracotta)
        case .expired:   ("Expired", Theme.sageMute)
        case .cancelled: ("Cancelled", Theme.sageMute)
        }
        return Text(text.uppercased())
            .font(.system(size: 9, weight: .heavy))
            .tracking(0.5)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(tint.opacity(0.18), in: Capsule())
            .foregroundStyle(tint)
    }

    private func detailLine(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(Theme.sub)
            Text(text).font(.system(size: 12)).foregroundStyle(Theme.sub)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Text("No matches yet")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.text)
            Text("Challenge a team from the ladder to get started.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.sub)
                .multilineTextAlignment(.center)
        }
        .padding(30)
    }

    private var notEnrolled: some View {
        VStack(spacing: 6) {
            Text("You're not on a team yet")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.text)
            Text("Register with a partner to start playing matches.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.sub)
                .multilineTextAlignment(.center)
        }
        .padding(30)
    }
}
