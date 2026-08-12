//
//  DoublesLadderViewModel.swift
//  Volee
//
//  Backs the doubles ladder: standings, each team's roster, and the
//  challenges this player's team is involved in.
//
//  Assembles in bulk rather than per-row. Standings can hold every team on a
//  ladder, so fetching a roster or a display name per team would be an N+1
//  against a list the server already sorted for us.
//

import Foundation
import Supabase
import Combine

@MainActor
final class DoublesLadderViewModel: ObservableObject {

    @Published private(set) var standings: [DoublesStanding] = []
    /// Accepted members per team id, for the roster line under each row.
    @Published private(set) var rosters: [UUID: [DoublesTeamMember]] = [:]
    @Published private(set) var names: [UUID: String] = [:]
    @Published private(set) var challenges: [DoublesChallenge] = []
    /// Match row per challenge id, for challenges that have been scored.
    @Published private(set) var matches: [UUID: DoublesMatch] = [:]

    /// REQ-F1: match ids the player still owes feedback on, so a confirmed
    /// match can offer the prompt where it happened rather than only on the
    /// hub. Read-only convenience — the server decides eligibility.
    @Published private(set) var unratedMatchIds: Set<UUID> = []

    /// The signed-in player's team on this ladder, if any. Drives "you"
    /// highlighting and decides which teams are challengeable.
    @Published private(set) var myTeamId: UUID?

    /// Season this ladder belongs to. Ladders are named by gender + region, so
    /// two seasons produce two identically-labelled "Mens · Charlotte"
    /// ladders. Without the season on screen, a player looking at a ladder
    /// that's missing teams has no way to tell they're on the wrong one —
    /// which is exactly what happens with three seasons a year (REQ-S1).
    @Published private(set) var seasonName: String?
    @Published private(set) var seasonState: DoublesSeasonState?

    @Published private(set) var isLoading = true
    @Published var errorText: String?

    private let repo = DoublesRepository()
    private let profiles = ProfileRepository()

    func load(ladderId: UUID, userId: UUID, seasonId: UUID? = nil) async {
        isLoading = true
        defer { isLoading = false }
        do {
            if let seasonId,
               let season = try? await repo.fetchSeasons().first(where: { $0.id == seasonId }) {
                seasonName  = season.name
                seasonState = season.stateEnum
            }
            async let standingsTask = repo.fetchStandings(ladderId: ladderId)
            async let ratingsTask   = repo.fetchPendingRatings()
            async let membersTask   = repo.fetchRostersForLadder(ladderId: ladderId)

            let (rows, members) = try await (standingsTask, membersTask)
            // A failed ratings load just means no prompt here — it must never
            // take down the standings the player actually came for.
            unratedMatchIds = Set(((try? await ratingsTask) ?? []).compactMap(\.match_id))
            standings = rows

            var byTeam: [UUID: [DoublesTeamMember]] = [:]
            for m in members { byTeam[m.team_id, default: []].append(m) }
            rosters = byTeam

            myTeamId = members.first { $0.player_id == userId }?.team_id

            // One lookup for every player on the ladder.
            let ids = Array(Set(members.map(\.player_id)))
            if !ids.isEmpty {
                let fetched = try await profiles.fetchProfiles(ids: ids)
                names = fetched.mapValues { $0.display_name ?? "Player" }
            }

            if let mine = myTeamId {
                challenges = try await repo.fetchChallenges(forTeamIds: [mine])

                // Reported matches need their match row so the screen can tell
                // WHO reported — REQ-C5 says the other team confirms, and
                // offering Confirm to the reporter would be a button that
                // always fails.
                var found: [UUID: DoublesMatch] = [:]
                for c in challenges where c.stateEnum == .reported || c.stateEnum == .confirmed {
                    if let m = try? await repo.fetchMatch(challengeId: c.id) {
                        found[c.id] = m
                    }
                }
                matches = found
            } else {
                challenges = []
                matches = [:]
            }
        } catch {
            errorText = DoublesEnrollmentViewModel.message(from: error)
        }
    }

    // MARK: - Derived

    /// REQ-T1 rosters run 2-4 deep, so this is a list, not a pair. Ampersands
    /// all the way ("A & B & C & D") stops reading as a team, hence the
    /// comma-then-& form once there are more than two.
    func rosterNames(for teamId: UUID) -> String {
        let sorted = sortedRoster(teamId)
        let display = sorted.map { names[$0.player_id] ?? "Player" }
        guard display.count > 2 else { return display.joined(separator: " & ") }
        return display.dropLast().joined(separator: ", ") + " & " + (display.last ?? "")
    }

    /// The two primaries plus a count of everyone else. For places where the
    /// full roster doesn't fit — a segmented control, a column header — and
    /// where REQ-K4 already makes the primaries the identifying pair.
    func rosterShortNames(for teamId: UUID) -> String {
        let sorted = sortedRoster(teamId)
        let display = sorted.map { names[$0.player_id] ?? "Player" }
        guard display.count > 2 else { return display.joined(separator: " & ") }
        return display.prefix(2).joined(separator: " & ") + " +\(display.count - 2)"
    }

    private func sortedRoster(_ teamId: UUID) -> [DoublesTeamMember] {
        (rosters[teamId] ?? []).sorted {
            // Primaries first — REQ-K4 makes them the meaningful pair. Ties
            // break on invite order so a roster doesn't reshuffle between
            // loads on whatever order PostgREST happened to return.
            ($0.roleEnum == .primary ? 0 : 1) != ($1.roleEnum == .primary ? 0 : 1)
                ? ($0.roleEnum == .primary ? 0 : 1) < ($1.roleEnum == .primary ? 0 : 1)
                : $0.invited_at < $1.invited_at
        }
    }

    /// Accepted members only — REQ-C3 lineups can only field people who are
    /// actually on the team.
    func acceptedRoster(for teamId: UUID) -> [DoublesTeamMember] {
        sortedRoster(teamId).filter { $0.statusEnum == .accepted }
    }

    func rosterCount(for teamId: UUID) -> Int { acceptedRoster(for: teamId).count }

    func isMyTeam(_ standing: DoublesStanding) -> Bool {
        standing.team_id == myTeamId
    }

    /// REQ-C1: any team may challenge any other on the ladder — no positional
    /// restriction. The only teams excluded are your own and any you already
    /// have a live challenge with, since a second one would just be noise.
    func canChallenge(_ standing: DoublesStanding) -> Bool {
        guard let mine = myTeamId, standing.team_id != mine else { return false }
        return !hasOpenChallenge(with: standing.team_id)
    }

    func hasOpenChallenge(with teamId: UUID) -> Bool {
        challenges.contains { c in
            let involves = c.challenger_team_id == teamId || c.challenged_team_id == teamId
            let live = ![.declined, .expired, .cancelled, .confirmed].contains(c.stateEnum ?? .sent)
            return involves && live
        }
    }

    /// Challenges waiting on THIS player's team to respond (REQ-C4). Drives the
    /// badge on the challenges tab.
    var incomingPending: [DoublesChallenge] {
        guard let mine = myTeamId else { return [] }
        return challenges.filter { $0.challenged_team_id == mine && $0.stateEnum == .sent }
    }

    /// Matches this team has agreed to play but not yet scored.
    var awaitingScore: [DoublesChallenge] {
        challenges.filter { $0.needsScore }
    }

    /// REQ-C5: only the team that did NOT report may confirm. Returns nil when
    /// there's nothing to confirm, so the view can hide the action rather than
    /// offer one the server will refuse.
    func matchAwaitingMyConfirmation(_ challenge: DoublesChallenge, userId: UUID) -> DoublesMatch? {
        guard let match = matches[challenge.id],
              match.statusEnum == .pendingConfirm,
              let reporter = match.reported_by
        else { return nil }

        // Was the report filed by someone on my team?
        let myMembers = rosters[myTeamId ?? UUID()] ?? []
        let reportedByMyTeam = myMembers.contains { $0.player_id == reporter }
        return reportedByMyTeam ? nil : match
    }
}
