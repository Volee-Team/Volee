//
//  DoublesChallengeCard.swift
//  Volee
//
//  One doubles challenge, with the actions its state allows — the row that
//  sits in the Challenges tab next to singles rows (REQ-X2, John 2026-08-26:
//  "same list, badged").
//
//  Lifted out of the standalone DoublesChallengesView so the merged list and
//  anything else that shows a doubles challenge render it identically. The
//  card is deliberately STATELESS about network: it reads from the ladder
//  view model and reports intent through callbacks, and the host owns the
//  sheets (score entry, lineup pick, rating) and the in-flight flag. That's
//  what lets the same card live inside ChallengesView, which already has a
//  dozen sheets of its own, without a second set of @State to keep in step.
//

import SwiftUI

/// "DOUBLES" chip for a row in a list that also holds singles rows. The
/// singles rows carry no chip — absence is the singles signal, the same way
/// the absence of an "Unranked" chip means ranked elsewhere in the app.
struct DoublesFormatBadge: View {
    var body: some View {
        Text("DOUBLES")
            .font(.system(size: 9, weight: .heavy))
            .tracking(0.5)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Theme.teal.opacity(0.18), in: Capsule())
            .foregroundStyle(Theme.teal)
            .accessibilityLabel("Doubles")
    }
}

struct DoublesChallengeCard: View {
    @ObservedObject var vm: DoublesLadderViewModel
    let challenge: DoublesChallenge
    let userId: UUID
    /// True when this card sits among singles rows and needs to say so.
    var showsFormatBadge: Bool = false
    /// The host is mid-request on this challenge; actions go inert.
    var busy: Bool = false
    /// Set rows for a score I'm being asked to confirm, so Confirm isn't a
    /// blind "yes". Empty when nothing has been reported yet.
    var reportedSets: [DoublesMatchSet] = []

    var onAccept: () -> Void
    var onDecline: () -> Void
    var onCancel: () -> Void
    var onReportScore: () -> Void
    var onConfirm: (DoublesMatch) -> Void
    var onDispute: (DoublesMatch) -> Void
    var onRate: (DoublesPendingRating) -> Void

    private var iAmChallenger: Bool { challenge.challenger_team_id == vm.myTeamId }
    private var state: DoublesChallengeState { challenge.stateEnum ?? .sent }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                statePill(state)
                if showsFormatBadge { DoublesFormatBadge() }
                Spacer()
                if challenge.kindEnum == .flex {
                    Text("FLEX")
                        .font(.system(size: 9, weight: .heavy))
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Theme.teal.opacity(0.18), in: Capsule())
                        .foregroundStyle(Theme.teal)
                }
            }

            Text(opponentNames)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.text)

            Text(iAmChallenger ? "You challenged them" : "They challenged you")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)

            if let when = challenge.scheduled_for {
                detailLine(icon: "calendar", text: when.formatted(date: .abbreviated, time: .shortened))
            }
            if let place = challenge.location_name, !place.isEmpty {
                detailLine(icon: "mappin.and.ellipse", text: place)
            }
            if let msg = challenge.message, !msg.isEmpty {
                Text("“\(msg)”")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }

            actions
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.gold.opacity(0.3), lineWidth: 1)
        )
    }

    // MARK: - Actions

    @ViewBuilder
    private var actions: some View {
        switch state {
        case .sent where !iAmChallenger:
            // Only the challenged team may answer (REQ-C4).
            HStack(spacing: 10) {
                Button("Decline", action: onDecline)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.terracotta)
                    .buttonStyle(.haptic)
                Spacer()
                Button("Accept", action: onAccept)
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
                Button("Cancel", action: onCancel)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.terracotta)
                    .buttonStyle(.haptic)
            }
            .disabled(busy)
            .opacity(busy ? 0.5 : 1)

        case .accepted, .scheduled, .played:
            if challenge.kindEnum == .flex {
                // REQ-FP1 — flex is never scored, so offering a score button
                // would be a dead end the server rejects.
                Text("Flex match — no score needed. Enjoy it.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
            } else {
                Button("Report score", action: onReportScore)
                    .buttonStyle(.voleePrimary)
            }

        case .reported:
            // REQ-C5: the OTHER team confirms. If the report came from my own
            // team there is nothing for me to do but wait — showing Confirm
            // here would be a button the server always refuses.
            if let match = vm.matchAwaitingMyConfirmation(challenge, userId: userId) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("They reported a result. Does it look right?")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text)

                    if !reportedSets.isEmpty {
                        Text(reportedSets.map(\.displayScore).joined(separator: ", "))
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Theme.text)
                    } else if match.wasDefaulted {
                        Text("Recorded as a \(match.default_reason == "no_show" ? "no-show" : "withdrawal").")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sub)
                    }

                    HStack(spacing: 10) {
                        Button("Dispute") { onDispute(match) }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.terracotta)
                            .buttonStyle(.haptic)
                        Spacer()
                        Button("Confirm") { onConfirm(match) }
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

                // REQ-F1. Only while it's actually unrated — the server is the
                // authority, this just avoids showing a button it would refuse.
                if let match = vm.matches[challenge.id], vm.unratedMatchIds.contains(match.id) {
                    Button("How was it?") {
                        onRate(DoublesPendingRating(
                            kind: "competitive",
                            match_id: match.id,
                            flex_request_id: nil,
                            played_at: nil,
                            title: opponentNames
                        ))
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

    // MARK: - Pieces

    private var opponentNames: String {
        guard let other = opponentTeamId else { return "Opponent" }
        return vm.rosterNames(for: other)
    }

    private var opponentTeamId: UUID? {
        guard let mine = vm.myTeamId else { return nil }
        return challenge.challenger_team_id == mine ? challenge.challenged_team_id : challenge.challenger_team_id
    }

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
}

// MARK: - Lineup sheet (REQ-C3)

/// Who's actually playing. Only reachable from a 3-4 player roster, so it
/// never asks a pair a question with one answer.
struct DoublesLineupSheet: View {
    @ObservedObject var vm: DoublesLadderViewModel
    let challenge: DoublesChallenge
    var onAccept: ([UUID]) -> Void
    var onCancel: () -> Void

    @State private var lineup: Set<UUID> = []

    var body: some View {
        let roster = vm.myTeamId.map { vm.acceptedRoster(for: $0) } ?? []
        NavigationStack {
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

                    Button("Accept challenge") { onAccept(Array(lineup)) }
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
                    Button("Cancel", action: onCancel)
                }
            }
        }
    }
}

// MARK: - Bucketing

extension DoublesChallenge {
    /// Where this challenge belongs in the Challenges tab, using the same
    /// five-minute grace singles uses before an accepted match slides from
    /// Upcoming to Past.
    var isUpcoming: Bool {
        switch stateEnum ?? .sent {
        case .sent: return true
        case .accepted, .scheduled:
            if let t = scheduled_for { return t.addingTimeInterval(5 * 60) > Date() }
            return true
        default: return false
        }
    }

    /// Sort key shared with singles rows: when it's happening, else when it
    /// was made.
    var sortDate: Date { scheduled_for ?? created_at }
}
