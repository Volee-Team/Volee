//
//  DoublesEnrollmentViewModel.swift
//  Volee
//
//  Drives the doubles enrollment flow: work out where this player stands in
//  the current season and what, if anything, they can do next.
//
//  Deliberately does NOT re-implement eligibility. The server rejects every
//  invalid case with a player-readable message (see
//  supabase/migrations/2026_07_30_doubles_write_rpcs.sql), and this class
//  surfaces those messages verbatim. The two checks it does make locally —
//  missing gender and missing NTRP — exist only so the UI can explain the
//  problem and point at a fix instead of offering a button that will fail.
//

import Foundation
import Supabase
import Combine

@MainActor
final class DoublesEnrollmentViewModel: ObservableObject {

    /// Where the player stands. Exactly one of these is true at a time, which
    /// keeps the view a switch rather than a pile of optional bindings.
    enum Stage {
        /// Still resolving season / ladder / membership.
        case loading
        /// No season is accepting registrations. REQ-R4: this is the moment to
        /// capture interest for the next cycle rather than show a dead end.
        case registrationClosed(seasonName: String?)
        /// The player can't register regardless of season — no gender on file,
        /// or unrated (REQ-E3). `fixHint` says what would unblock them.
        case ineligible(reason: String, fixHint: String?)
        /// Ready to register: season is open and a ladder matches them.
        case ready(season: DoublesSeason, ladder: DoublesLadder)
        /// Someone invited this player; they need to accept or decline (REQ-E7).
        case inviteReceived(team: DoublesTeam, roster: [DoublesTeamMember], ladder: DoublesLadder)
        /// This player registered and is waiting on a partner to accept.
        case awaitingPartner(team: DoublesTeam, roster: [DoublesTeamMember], ladder: DoublesLadder)
        /// Team confirmed, roster locked for the season (REQ-T2).
        case enrolled(team: DoublesTeam, roster: [DoublesTeamMember], ladder: DoublesLadder)
        case failed(String)
    }

    @Published private(set) var stage: Stage = .loading

    @Published var actionError: String?
    @Published private(set) var isWorking = false

    /// Display names for roster rows, keyed by player id. Loaded alongside the
    /// roster so the UI never has to fetch per-row.
    @Published private(set) var playerNames: [UUID: String] = [:]

    /// REQ-F1: matches this player was part of and hasn't rated. Deliberately
    /// NOT loaded inside `load()` — that path returns early in half a dozen
    /// places, and REQ-FP4 means someone with no ladder at all can still have
    /// Flex matches to rate. Loading it separately means the prompt appears
    /// regardless of enrollment stage, and a failure in one doesn't block the
    /// other.
    @Published private(set) var pendingRatings: [DoublesPendingRating] = []

    /// The season behind the resolved enrollment. Drives the REQ-R2 edit
    /// window — a confirmed team stays editable until late registration ends.
    @Published private(set) var currentSeason: DoublesSeason?

    /// REQ-E3: the player is unrated, so the screen offers self-rating
    /// instead of a dead end.
    @Published private(set) var needsSelfRating = false

    private let repo = DoublesRepository()
    private let profiles = ProfileRepository()

    // MARK: - Load

    func load(userId: UUID) async {
        // Deliberately NOT `stage = .loading` here. Home's card, its Action
        // Required rows and the Ladder strip all read `stage`; flipping it to
        // .loading on every refresh unmounted them for the length of three
        // round-trips, every poll. The initial value is already .loading.
        actionError = nil
        needsSelfRating = false
        do {
            let me = try await profiles.fetchMyProfile(userId: userId)

            // Local pre-checks. These mirror server rules purely to give a
            // useful screen instead of a button that throws.
            guard let gender = me?.gender, !gender.isEmpty else {
                stage = .ineligible(
                    reason: "Your profile doesn't have a ladder set yet.",
                    fixHint: "Doubles teams are split by ladder, so we need this before you can register."
                )
                return
            }

            // An existing enrollment ALWAYS wins over the registration window.
            //
            // Registration closes when the season starts, which is precisely
            // when people play. Resolving the open-registration season first
            // meant an enrolled player flipped to "registration closed" on
            // day one of their own season and lost access to their ladder and
            // matches. So: find where this player already belongs, whatever
            // state that season is in, and only fall back to the registration
            // window for someone not yet on a team.
            if let existing = try await activeEnrollment(userId: userId) {
                stage = existing
                return
            }

            guard let season = try await repo.fetchOpenSeason() else {
                currentSeason = nil
                // Distinguish "a season exists but its window closed" from
                // "no season at all" — the copy differs and REQ-R4 wants the
                // remind-me capture in the first case.
                let latest = try? await repo.fetchSeasons().first
                stage = .registrationClosed(seasonName: latest?.name)
                return
            }

            guard let ladder = try await repo.fetchEligibleLadder(seasonId: season.id, gender: gender) else {
                stage = .ineligible(
                    reason: "There's no \(gender) ladder in \(season.name) yet.",
                    fixHint: "Ladders open as enough players register. We'll let you know when yours does."
                )
                return
            }

            // REQ-E3: unrated players can't join the competitive ladder. Checked
            // after the ladder so an unrated player still learns their ladder
            // exists — the fix is actionable rather than a flat refusal.
            // "Not sure yet" players (ntrp_source 'pending') count as unrated.
            if ladder.bracket == "adult" && (me?.ntrp == nil || me?.ntrp_source == "pending") {
                needsSelfRating = true
                stage = .ineligible(
                    reason: "Rate yourself to join the competitive ladder.",
                    fixHint: "Pick the level that fits how you play today. You can use Flex in the meantime."
                )
                return
            }

            currentSeason = season

            // Already involved in a team on this ladder?
            let memberships = try await repo.fetchMyMemberships(userId: userId)
            if let mine = memberships.first(where: {
                $0.ladder_id == ladder.id && ($0.statusEnum == .invited || $0.statusEnum == .accepted)
            }) {
                guard let team = try await repo.fetchTeam(id: mine.team_id) else {
                    stage = .ready(season: season, ladder: ladder)
                    return
                }
                let roster = try await repo.fetchRoster(teamId: team.id)
                await loadNames(for: roster.map(\.player_id))

                if mine.statusEnum == .invited {
                    stage = .inviteReceived(team: team, roster: roster, ladder: ladder)
                } else if team.stateEnum == .confirmed {
                    stage = .enrolled(team: team, roster: roster, ladder: ladder)
                } else {
                    stage = .awaitingPartner(team: team, roster: roster, ladder: ladder)
                }
                return
            }

            stage = .ready(season: season, ladder: ladder)

        } catch {
            stage = .failed(Self.message(from: error))
        }
    }

    /// The player's live membership on ANY season, resolved to the stage that
    /// should be shown for it. nil when they aren't on a team anywhere, which
    /// is the cue to fall back to the registration window.
    ///
    /// Deliberately season-agnostic: a team on an active or even closed season
    /// still needs its ladder and match history reachable.
    private func activeEnrollment(userId: UUID) async throws -> Stage? {
        let memberships = try await repo.fetchMyMemberships(userId: userId)
        let live = memberships.filter { $0.statusEnum == .invited || $0.statusEnum == .accepted }
        guard !live.isEmpty else { return nil }

        // A player can legitimately hold teams in SEVERAL seasons at once —
        // REQ-T4 is one team per LADDER per season, and REQ-S1 runs three
        // seasons a year, so a current team plus last season's is normal.
        // Picking `live[0]` meant whichever row Postgres happened to return
        // first, which showed a player their OTHER season's ladder with no way
        // to reach the one they're actually playing.
        //
        // Rank instead:
        //   0  an outstanding invite      — the only one needing an action
        //   1  a team in the ACTIVE season — what you're playing now
        //   2  a team in a season still open for registration — upcoming
        //   3  anything else               — history
        // Ties break on the later season start.
        let seasons = try await repo.fetchSeasons()
        let ladders = try await allLadders(seasons: seasons)
        let seasonById = Dictionary(uniqueKeysWithValues: seasons.map { ($0.id, $0) })

        func rank(_ m: DoublesTeamMember) -> Int {
            if m.statusEnum == .invited { return 0 }
            guard let ladder = ladders[m.ladder_id],
                  let season = seasonById[ladder.season_id] else { return 3 }
            switch season.stateEnum {
            case .active:                              return 1
            case .registrationOpen, .lateRegistration: return 2
            default:                                   return 3
            }
        }

        func startsOn(_ m: DoublesTeamMember) -> String {
            guard let ladder = ladders[m.ladder_id],
                  let season = seasonById[ladder.season_id] else { return "" }
            return season.starts_on
        }

        guard let chosen = live.sorted(by: {
            rank($0) != rank($1) ? rank($0) < rank($1) : startsOn($0) > startsOn($1)
        }).first else { return nil }

        guard let team = try await repo.fetchTeam(id: chosen.team_id) else { return nil }
        guard let ladder = ladders[chosen.ladder_id] else { return nil }

        // The screen needs the season, not just the ladder: whether the roster
        // can still be edited is a date on the SEASON (REQ-R2).
        currentSeason = seasonById[ladder.season_id]

        let roster = try await repo.fetchRoster(teamId: team.id)
        await loadNames(for: roster.map(\.player_id))

        if chosen.statusEnum == .invited {
            return .inviteReceived(team: team, roster: roster, ladder: ladder)
        }
        if team.stateEnum == .confirmed {
            return .enrolled(team: team, roster: roster, ladder: ladder)
        }
        return .awaitingPartner(team: team, roster: roster, ladder: ladder)
    }

    /// Every ladder the caller can see, keyed by id.
    ///
    /// Fetched once per load rather than per membership — ranking enrollments
    /// needs each one's season, and a lookup per row would be N+1 against a
    /// list that's already small. RLS still applies, so a ladder from the
    /// other bracket simply isn't in the map.
    private func allLadders(seasons: [DoublesSeason]) async throws -> [UUID: DoublesLadder] {
        var out: [UUID: DoublesLadder] = [:]
        for season in seasons {
            for ladder in (try? await repo.fetchLadders(seasonId: season.id)) ?? [] {
                out[ladder.id] = ladder
            }
        }
        return out
    }

    // MARK: - Actions

    /// REQ-E7. On the accept that completes the roster the server returns
    /// "accepted_team_confirmed", which is the cue to tell the player their
    /// team is locked in rather than just "accepted".
    func respondToInvite(teamId: UUID, accept: Bool, userId: UUID) async -> String? {
        isWorking = true
        defer { isWorking = false }
        do {
            let outcome = try await repo.respondToInvite(teamId: teamId, accept: accept)
            await load(userId: userId)
            switch outcome {
            case "accepted_team_confirmed":
                return "You're in — your team is locked in for the season."
            case "accepted":
                return "Accepted. Waiting on the rest of your team."
            case "declined_team_dissolved":
                // Declining can be the answer that leaves the team below
                // REQ-T1's minimum of two, in which case the server dissolves
                // it and frees everyone's slot. Say so, because the organiser
                // is the one who needs to know they can start over.
                return "Declined. That team didn't have enough players, so it wasn't entered."
            case "declined":
                return "Declined."
            default:
                return nil
            }
        } catch {
            actionError = Self.message(from: error)
            return nil
        }
    }

    func reload(userId: UUID) async { await load(userId: userId) }

    /// REQ-F1. A failed load just means no prompt — never an error banner, as
    /// nothing the player was trying to do has failed.
    func loadPendingRatings() async {
        pendingRatings = (try? await repo.fetchPendingRatings()) ?? []
    }

    // MARK: - Helpers

    /// One batched read, not one per roster member — this runs on every
    /// refresh now that Home and the tabs load doubles.
    private func loadNames(for ids: [UUID]) async {
        let missing = Array(Set(ids.filter { playerNames[$0] == nil }))
        guard !missing.isEmpty, let fetched = try? await profiles.fetchProfiles(ids: missing) else { return }
        for (id, p) in fetched { playerNames[id] = p.display_name }
    }

    func name(for id: UUID) -> String { playerNames[id] ?? "Player" }

    /// The doubles RPCs raise messages written to be shown to a player, so the
    /// server's text is preferred over anything generic we'd invent here.
    nonisolated static func message(from error: Error) -> String {
        if let postgrest = error as? PostgrestError, !postgrest.message.isEmpty {
            return postgrest.message
        }
        if let local = error as? LocalizedError, let d = local.errorDescription, !d.isEmpty {
            return d
        }
        // Never a blank alert: a PostgrestError with an empty message used to
        // come through here as "" (pinned by ServerErrorMessageTests).
        let d = error.localizedDescription
        return d.isEmpty ? "Something went wrong. Try again." : d
    }
}

// MARK: - Reading a Stage

extension DoublesEnrollmentViewModel.Stage {

    /// The ladder this player is attached to, in whatever state. nil for the
    /// dead ends (ineligible, closed, failed) and while loading.
    var ladder: DoublesLadder? {
        switch self {
        case .ready(_, let l),
             .inviteReceived(_, _, let l),
             .awaitingPartner(_, _, let l),
             .enrolled(_, _, let l):
            return l
        default:
            return nil
        }
    }

    /// The team, once one exists in any form — invited to, waiting on, or in.
    var team: DoublesTeam? {
        switch self {
        case .inviteReceived(let t, _, _),
             .awaitingPartner(let t, _, _),
             .enrolled(let t, _, _):
            return t
        default:
            return nil
        }
    }

    var roster: [DoublesTeamMember] {
        switch self {
        case .inviteReceived(_, let r, _),
             .awaitingPartner(_, let r, _),
             .enrolled(_, let r, _):
            return r
        default:
            return []
        }
    }

}
