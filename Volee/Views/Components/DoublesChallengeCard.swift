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
        VoleeMarkerPill(text: "Doubles", tint: Theme.doubles)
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

    /// REQ-C3 subs: swap who's playing while the match is unscored.
    @State private var changingLineup = false
    @State private var lineupError: String?

    private var myLineup: [UUID]? {
        iAmChallenger ? challenge.challenger_players : challenge.challenged_players
    }
    private var theirLineup: [UUID]? {
        iAmChallenger ? challenge.challenged_players : challenge.challenger_players
    }
    /// Only a 3-4 player roster has a lineup to change, and only before a
    /// score exists. The challenged team can't choose until it has accepted.
    private var canChangeLineup: Bool {
        guard challenge.kindEnum != .flex,
              let team = vm.myTeamId, vm.rosterCount(for: team) > 2,
              vm.matches[challenge.id] == nil else { return false }
        switch state {
        case .sent: return iAmChallenger
        case .accepted, .scheduled, .played: return true
        default: return false
        }
    }
    private func lineupNames(_ ids: [UUID]?) -> String? {
        guard let ids, !ids.isEmpty else { return nil }
        return ids.map { vm.names[$0] ?? "Player" }.joined(separator: " & ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Same first line as ChallengeRow: "vs. <opponent>" left, status
            // pill right. The Received / Sent section already says who
            // challenged whom, so no direction line — singles has none.
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("vs. \(opponentNames)")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        if showsFormatBadge { DoublesFormatBadge() }
                        if challenge.kindEnum == .flex {
                            VoleeMarkerPill(text: "Flex", tint: Theme.doubles)
                        }
                    }
                }
                Spacer()
                statePill(state)
            }

            if let when = challenge.scheduled_for {
                detailLine(icon: "calendar", text: VoleeDate.dayAndTime(when))
            }
            if let place = challenge.location_name, !place.isEmpty {
                detailLine(icon: "mappin.and.ellipse", text: place)
            }
            // REQ-C3: who's actually on court, once either side has said.
            if challenge.kindEnum != .flex, (myLineup != nil || theirLineup != nil),
               state != .declined, state != .cancelled, state != .expired {
                HStack(spacing: 8) {
                    if let mine = lineupNames(myLineup) {
                        detailLine(icon: "person.2", text: "Playing: \(mine)")
                    }
                    if canChangeLineup {
                        Button("Change") { changingLineup = true }
                            .buttonStyle(.voleeChip(.doubles))
                            .disabled(busy)
                    }
                }
                if let theirs = lineupNames(theirLineup) {
                    detailLine(icon: "person.2", text: "Them: \(theirs)")
                }
            } else if canChangeLineup, myLineup == nil {
                Button("Pick who's playing") { changingLineup = true }
                    .buttonStyle(.voleeChip(.doubles))
                    .disabled(busy)
            }
            // Past rows carry no message (John 2026-09-08), same as singles.
            if challenge.isUpcoming, let msg = challenge.message, !msg.isEmpty {
                Text("“\(msg)”")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }

            actions
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .voleeCard()
        .sheet(isPresented: $changingLineup) {
            DoublesLineupSheet(vm: vm, challenge: challenge,
                               confirmTitle: "Save lineup",
                               initial: myLineup ?? []) { picked in
                changingLineup = false
                Task {
                    do { try await DoublesRepository().setLineup(challengeId: challenge.id, players: picked) }
                    catch { lineupError = DoublesEnrollmentViewModel.message(from: error) }
                }
            } onCancel: { changingLineup = false }
        }
        .alert("Couldn't change the lineup",
               isPresented: Binding(get: { lineupError != nil },
                                    set: { if !$0 { lineupError = nil } })) {
            Button("OK", role: .cancel) { lineupError = nil }
        } message: { Text(lineupError ?? "") }
    }

    // MARK: - Actions

    @ViewBuilder
    private var actions: some View {
        switch state {
        case .sent where !iAmChallenger:
            // Only the challenged team may answer (REQ-C4). Stacked full
            // width, primary then tinted-destructive — the way ChallengeRow
            // lays out its counter-offer choices.
            VStack(spacing: 8) {
                Button("Accept", action: onAccept)
                    .buttonStyle(.voleePrimary(.doubles))
                Button("Decline", action: onDecline)
                    .buttonStyle(.voleeTinted(.destructive))
            }
            .disabled(busy)
            .opacity(busy ? 0.5 : 1)

        case .sent:
            HStack {
                Text("Waiting for them to respond")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.sub)
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(.voleeChip(.destructive))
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
                // Singles' wording for the same button.
                Button("Enter Score", action: onReportScore)
                    .buttonStyle(.voleePrimary(.doubles))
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
                    Text(Self.autoConfirmLine(reportedAt: match.reported_at, mine: false))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)

                    if !reportedSets.isEmpty {
                        Text(reportedSets.map(\.displayScore).joined(separator: ", "))
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Theme.text)
                    } else if match.wasDefaulted {
                        Text("Recorded as a \(match.default_reason == "no_show" ? "no-show" : "withdrawal").")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sub)
                    }

                    VStack(spacing: 8) {
                        Button("Confirm") { onConfirm(match) }
                            .buttonStyle(.voleePrimary(.positive))
                        Button("Dispute") { onDispute(match) }
                            .buttonStyle(.voleeTinted(.destructive))
                    }
                    .disabled(busy)
                    .opacity(busy ? 0.5 : 1)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Score reported — waiting on them to confirm.")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.ochre)
                    Text(Self.autoConfirmLine(reportedAt: vm.matches[challenge.id]?.reported_at, mine: true))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                }
            }

        case .confirmed:
            VStack(alignment: .leading, spacing: 10) {
                Text("Result confirmed and counted.")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.sage)

                // REQ-F1. Only while it's actually unrated — the server is the
                // authority, this just avoids showing a button it would refuse.
                if let match = vm.matches[challenge.id], vm.unratedMatchIds.contains(match.id) {
                    Button("Rate match") {
                        onRate(DoublesPendingRating(
                            kind: "competitive",
                            match_id: match.id,
                            flex_request_id: nil,
                            played_at: nil,
                            title: opponentNames
                        ))
                    }
                    .buttonStyle(.voleeChip(.doubles))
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

    /// Labels follow singles' StatusBadge: "Score Pending" for a result
    /// awaiting the other side, "Action Needed" when it's on me.
    private func statePill(_ state: DoublesChallengeState) -> some View {
        let awaitingMe = state == .reported
            && vm.matchAwaitingMyConfirmation(challenge, userId: userId) != nil
        let (text, tint): (String, Color) = switch state {
        case .sent:      ("Pending", Theme.ochre)
        case .accepted:  ("Accepted", Theme.sage)
        case .scheduled: ("Scheduled", Theme.sage)
        case .played:    (challenge.kindEnum == .flex ? "Played" : "Action Needed",
                          challenge.kindEnum == .flex ? Theme.sage : Theme.ochre)
        case .reported:  (awaitingMe ? "Action Needed" : "Score Pending", Theme.ochre)
        case .confirmed: ("Completed", Theme.sage)
        case .declined:  ("Declined", Theme.terracotta)
        case .expired:   ("Expired", Theme.sub)
        case .cancelled: ("Cancelled", Theme.terracotta)
        }
        return VoleeStatusPill(text: text, tint: tint)
    }

    /// ChallengeRow's detail line: 11-pt icon, 12-pt medium text.
    private func detailLine(icon: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 11))
            Text(text)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(Theme.sub)
    }
}

// MARK: - Lineup sheet (REQ-C3)

/// Who's actually playing. Only reachable from a 3-4 player roster, so it
/// never asks a pair a question with one answer.
struct DoublesLineupSheet: View {
    @ObservedObject var vm: DoublesLadderViewModel
    let challenge: DoublesChallenge
    /// "Accept challenge" on the accept path; "Save lineup" when swapping a
    /// sub into an already-agreed match (REQ-C3, John 2026-09-09).
    var confirmTitle: String = "Accept challenge"
    var initial: [UUID] = []
    var onAccept: ([UUID]) -> Void
    var onCancel: () -> Void

    @State private var lineup: Set<UUID> = []

    var body: some View {
        let roster = vm.myTeamId.map { vm.acceptedRoster(for: $0) } ?? []
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(title: "Who's Playing?", eyebrow: VoleeFormatEyebrow.competitiveDoubles, eyebrowTint: Theme.doubles, leading: { VoleeBackButton { onCancel() } })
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
                                        .foregroundStyle(on ? Theme.doubles : Theme.sub)
                                }
                                .padding(14)
                                .voleeCard(border: on ? Theme.doubles : Theme.gold,
                                           opacity: on ? 0.75 : 0.5,
                                           lineWidth: on ? 1.75 : 1)
                            }
                            .buttonStyle(.haptic)
                            .opacity(!on && lineup.count >= 2 ? 0.45 : 1)
                        }

                        Text("\(lineup.count) of 2 chosen")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)

                        Button(confirmTitle) { onAccept(Array(lineup)) }
                            .buttonStyle(.voleePrimary(.doubles))
                            .disabled(lineup.count != 2)
                            .opacity(lineup.count == 2 ? 1 : 0.5)

                        Spacer()
                    }
                    .padding(18)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onAppear { if lineup.isEmpty { lineup = Set(initial) } }
        }
    }
}

// MARK: - Bucketing

extension DoublesChallengeCard {
    /// PRD F7 (John 2026-09-09): a reported score is confirmed automatically
    /// 24 hours after it was filed, by the doubles_auto_confirm_stale_scores
    /// cron. Both sides get told so nobody is surprised by the deadline.
    static func autoConfirmLine(reportedAt: Date?, mine: Bool, now: Date = Date()) -> String {
        guard let reportedAt else {
            return mine ? "Confirms automatically after 24 hours."
                        : "Confirms automatically after 24 hours if you don't respond."
        }
        let deadline = reportedAt.addingTimeInterval(24 * 60 * 60)
        let remaining = deadline.timeIntervalSince(now)
        let when: String
        if remaining <= 0 {
            when = "any minute now"
        } else if remaining < 60 * 60 {
            when = "in under an hour"
        } else {
            let hours = Int((remaining / 3600).rounded(.up))
            when = "in \(hours) hour\(hours == 1 ? "" : "s")"
        }
        return mine ? "Confirms automatically \(when)."
                    : "Confirms automatically \(when) if you don't respond."
    }
}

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
