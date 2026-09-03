//
//  DoublesTeamCard.swift
//  Volee
//
//  The doubles card on Home (REQ-X2, John 2026-08-26). Sits under the
//  singles season card and is the one place a player who has never touched
//  doubles discovers it — so when there's no team yet it IS the register
//  entry point, and says "free" (Kat D4).
//
//  The whole card is a tap target; the host wraps it in a NavigationLink to
//  DoublesEnrollmentView, which is where every team-shaped action lives
//  (accept an invite, edit the roster, rate a match). This just summarises.
//
//  Hidden entirely for the states with nothing to say: still loading, not
//  eligible (a junior, an unrated adult), registration closed with no team,
//  or a load failure. Home is a feed, not a place to explain why a feature
//  doesn't apply to you.
//

import SwiftUI

struct DoublesTeamCard: View {
    let stage: DoublesEnrollmentViewModel.Stage
    let userId: UUID
    /// My team's standings row, when enrolled. nil before the first result
    /// or while it's still loading — the card copes either way.
    var standing: DoublesStanding? = nil
    /// The next match on the calendar, if one is agreed.
    var nextMatch: DoublesChallenge? = nil
    var nextOpponent: String? = nil
    /// Display name for a player id — the enrollment view model's cache.
    var name: (UUID) -> String = { _ in "Player" }

    /// Whether Home should render a card for this stage at all.
    static func showsCard(for stage: DoublesEnrollmentViewModel.Stage) -> Bool {
        switch stage {
        case .ready, .inviteReceived, .awaitingPartner, .enrolled: return true
        case .loading, .ineligible, .registrationClosed, .failed:  return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("DOUBLES")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.teal)
                    .tracking(1)
                pill
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.sub.opacity(0.6))
            }

            content
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.teal.opacity(0.45), lineWidth: 1.25)
        )
    }

    // MARK: - Per-stage

    @ViewBuilder
    private var pill: some View {
        switch stage {
        case .ready:
            chip("Registration open", Theme.sage)
            chip("Free", Theme.purple)
        case .inviteReceived:
            chip("Invitation", Theme.ochre)
        case .awaitingPartner:
            chip("Pending", Theme.ochre)
        case .enrolled:
            chip("Confirmed", Theme.sage)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch stage {
        case .ready(_, let ladder):
            Text("Team up for the doubles ladder")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.text)
            Text("Register with 1–3 friends for \(ladder.displayName). Free — no payment, no subscription.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
            Text("Register for doubles →")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.purple)
                .padding(.top, 2)

        case .inviteReceived(let team, _, let ladder):
            Text("\(name(team.created_by)) invited you to a team")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(team.name ?? "Doubles team") · \(ladder.displayName)")
                .font(.system(size: 13))
                .foregroundStyle(Theme.sub)
            Text("Respond →")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.purple)
                .padding(.top, 2)

        case .awaitingPartner(let team, let roster, _):
            let outstanding = roster.filter { $0.statusEnum == .invited }.count
            Text(team.name ?? "Your doubles team")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.text)
            Text(outstanding == 1
                 ? "Waiting on your partner to accept."
                 : "Waiting on \(outstanding) partners to accept.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.sub)

        case .enrolled(let team, _, let ladder):
            Text(team.name ?? "Your doubles team")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.text)

            HStack(spacing: 6) {
                if let standing {
                    Text("#\(standing.position)")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.purple)
                    Text("·").foregroundStyle(Theme.sub.opacity(0.5))
                    Text(standing.record)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text("·").foregroundStyle(Theme.sub.opacity(0.5))
                }
                Text(ladder.displayName)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.sub)
                    .lineLimit(1)
            }

            if let nextMatch {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                        .font(.system(size: 11))
                    Text("Next: vs \(nextOpponent ?? "opponent")")
                    if let when = nextMatch.scheduled_for {
                        Text("· \(VoleeDate.dayAndTime(when))")
                    }
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.sub)
                .lineLimit(1)
            } else {
                Text("No match scheduled — challenge a team from the ladder.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
            }

        default:
            EmptyView()
        }
    }

    private func chip(_ text: String, _ tint: Color) -> some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .heavy))
            .tracking(0.5)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(tint.opacity(0.18), in: Capsule())
            .foregroundStyle(tint)
    }
}
