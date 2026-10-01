//
//  Doubles.swift
//  Volee
//
//  Models for the doubles competitive ladder. Mirrors the schema created by
//  supabase/migrations/2026_07_30_doubles_foundation.sql and
//  2026_07_30_doubles_challenges_and_scoring.sql.
//
//  Two decoding rules are load-bearing here, both learned the hard way
//  elsewhere in this codebase:
//
//  1. DATE columns decode as String, never Date. PostgREST emits a plain
//     "yyyy-MM-dd" with no time component, which the default decoder rejects
//     — and one bad row takes down the WHOLE fetch, not just that field. See
//     the same note on Profile.date_of_birth. Parse at the call site if you
//     need date math. `timestamptz` columns are fine as Date.
//
//  2. Enum-ish columns are stored as String with a computed enum accessor,
//     following Challenge.matchFormatEnum. Decoding straight into an enum
//     means any value the server learns before the app does throws and kills
//     the fetch. String + computed accessor degrades to nil instead.
//

import Foundation

// MARK: - Vocabularies
//
// Raw values match the SQL CHECK constraints exactly. Nothing decodes
// directly into these — see rule 2 above.

enum DoublesSeasonState: String {
    /// The pre-season: exists, registration not yet open (2026-09-10).
    case upcoming
    case registrationOpen  = "registration_open"
    case lateRegistration  = "late_registration"
    case active
    case closed
    case archived

    /// True while a team can still be registered (REQ-R1, REQ-R2).
    var acceptsRegistrations: Bool {
        self == .registrationOpen || self == .lateRegistration
    }

    var displayName: String {
        switch self {
        case .upcoming:         return "Pre-season"
        case .registrationOpen: return "Registration open"
        case .lateRegistration: return "Late registration"
        case .active:           return "Season in progress"
        case .closed:           return "Season closed"
        case .archived:         return "Archived"
        }
    }
}

enum DoublesTeamState: String {
    case pending          // awaiting partner acceptance (REQ-E7)
    case confirmed        // roster locked, playing (REQ-T2)
    case withdrawn        // hardship withdrawal (PRD F1)
    case disqualified     // admin action (REQ-SB3)
    /// Never reached two accepted members — either everyone declined, or
    /// registration closed with invites still unanswered. The members' rows
    /// are expired with it, which is what frees their REQ-T4 slot, so a
    /// dissolved team never resolves as anyone's current enrollment.
    case dissolved
}

enum DoublesMemberStatus: String {
    case invited
    case accepted
    case declined
    case expired
}

/// REQ-K4 anchors the team's display rating on the two PRIMARY partners, so
/// the distinction matters beyond bookkeeping.
enum DoublesMemberRole: String {
    case primary
    case alternate
}

/// REQ-C2. `.flex` here is a friendly played between two ladder teams: no
/// score, no standings impact (REQ-FP1).
enum DoublesMatchKind: String {
    case competitive
    case flex

    var displayName: String {
        switch self {
        case .competitive: return "Competitive"
        case .flex:        return "Flex (unranked)"
        }
    }
}

/// REQ-C4 state machine.
enum DoublesChallengeState: String {
    case sent
    case accepted
    case declined
    case expired
    case scheduled
    case played
    case reported
    case confirmed
    case cancelled

    /// States in which a score can still be submitted.
    var acceptsScore: Bool {
        self == .accepted || self == .scheduled || self == .played
    }
}

enum DoublesMatchStatus: String {
    case pendingConfirm = "pending_confirm"
    case confirmed
    case disputed
    case void
}

// MARK: - Season

struct DoublesSeason: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    let bracket: String              // 'adult' | 'junior' — v1 only ever 'adult'

    // DATE columns — String by necessity, see rule 1 in the file header.
    let registration_opens_on: String
    let registration_closes_on: String
    let late_registration_ends_on: String
    let starts_on: String
    let ends_on: String

    let state: String

    var stateEnum: DoublesSeasonState? { DoublesSeasonState(rawValue: state) }

    /// REQ-R1/R2 — can a team still be registered or edited right now?
    ///
    /// Mirrors doubles_season_accepts_registrations, which is DATE-driven:
    /// REQ-R2's late window is the first seven days of the season, by which
    /// point the season is `active`. A state-only test here would tell the
    /// player registration had closed while the server was still accepting it.
    var acceptsRegistrations: Bool {
        guard let state = stateEnum, state != .closed, state != .archived else { return false }
        guard let deadline = Self.day(late_registration_ends_on) else { return false }
        return Calendar.current.startOfDay(for: Date()) <= deadline
    }

    /// DATE columns arrive as plain "yyyy-MM-dd" — see rule 1 in the header.
    static func day(_ s: String) -> Date? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: s)
    }
}

// MARK: - Ladder

struct DoublesLadder: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let season_id: UUID
    let bracket: String
    /// Same tokens as profiles.gender: 'Mens'/'Womens' (adults),
    /// 'Boys'/'Girls' (juniors), so eligibility is a direct comparison.
    let gender: String
    /// nil on adult ladders; '12U'…'18U' when junior ladders are added.
    let age_group: String?
    /// nil means one combined ladder for this gender — the v1 cold-start
    /// posture (PRD F4). Non-nil is an NTRP-banded ladder, e.g. 4.5.
    let skill_band: Double?
    let region: String
    let state: String

    /// "Mens · Charlotte" or "Boys 14U 4.0 · Charlotte" once bands are used.
    var displayName: String {
        var parts = [gender]
        if let age_group { parts.append(age_group) }
        if let skill_band { parts.append(String(format: "%.1f", skill_band)) }
        return parts.joined(separator: " ") + " · " + region
    }
}

// MARK: - Team

struct DoublesTeam: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let ladder_id: UUID
    let name: String?
    let created_by: UUID
    let state: String
    let confirmed_at: Date?
    /// REQ-ST3 level 6 (coin toss). Admin-set; nil sorts last.
    let manual_tiebreak_rank: Int?

    var stateEnum: DoublesTeamState? { DoublesTeamState(rawValue: state) }

    /// Confirmed means "in the ladder", which is what the pill on the
    /// enrollment card reports.
    ///
    /// It no longer means the roster is frozen: REQ-R2's late window keeps a
    /// confirmed team editable until late registration ends, so whether edits
    /// are allowed is a date on the SEASON (`acceptsRegistrations`), not this.
    var rosterIsLocked: Bool { stateEnum == .confirmed }
}

// MARK: - Team membership

struct DoublesTeamMember: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let team_id: UUID
    let ladder_id: UUID
    let player_id: UUID
    let role: String
    /// 'ntrp' (adults) | 'tier' (juniors, when added). Present so the value
    /// below is interpretable without knowing the player's bracket.
    let skill_system: String
    /// SNAPSHOT taken at registration, not a live read of profiles.ntrp —
    /// REQ-T2 locks the roster, so a later rating change must not
    /// retroactively invalidate a pairing that was legal at signup.
    let skill_value: Double
    let status: String
    let invited_at: Date
    let responded_at: Date?

    var roleEnum: DoublesMemberRole?   { DoublesMemberRole(rawValue: role) }
    var statusEnum: DoublesMemberStatus? { DoublesMemberStatus(rawValue: status) }

    var isPending: Bool { statusEnum == .invited }
}

// MARK: - Challenge

struct DoublesChallenge: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let ladder_id: UUID
    let challenger_team_id: UUID
    let challenged_team_id: UUID
    let match_kind: String
    let state: String
    let message: String?
    let scheduled_for: Date?
    let location_name: String?
    let location_lat: Double?
    let location_lng: Double?
    let created_by: UUID
    let responded_by: UUID?
    let expires_at: Date?
    let created_at: Date
    let responded_at: Date?
    /// REQ-C3: the pair each side is fielding. nil for a two-player roster
    /// (nothing to choose) and for flex.
    var challenger_players: [UUID]? = nil
    var challenged_players: [UUID]? = nil

    var kindEnum: DoublesMatchKind?       { DoublesMatchKind(rawValue: match_kind) }
    var stateEnum: DoublesChallengeState? { DoublesChallengeState(rawValue: state) }

    /// Only the challenged team may accept/decline, and only from `sent`.
    var awaitingResponse: Bool { stateEnum == .sent }

    /// REQ-FP1: flex matches are never scored.
    var needsScore: Bool {
        kindEnum == .competitive && (stateEnum?.acceptsScore ?? false)
    }

    func isChallenger(teamId: UUID) -> Bool { challenger_team_id == teamId }
}

// MARK: - Match

struct DoublesMatch: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let challenge_id: UUID
    let ladder_id: UUID
    let winner_team_id: UUID?
    let status: String
    /// REQ-M2: 'no_show' | 'withdrawal'. A defaulted match deliberately
    /// carries NO set rows, so it contributes a win/loss and nothing to the
    /// games tiebreakers (PRD Q6 unresolved).
    let default_reason: String?
    let defaulting_team_id: UUID?
    let played_at: Date
    let reported_by: UUID?
    let reported_at: Date?
    let confirmed_by: UUID?
    let confirmed_at: Date?
    let disputed_at: Date?

    var statusEnum: DoublesMatchStatus? { DoublesMatchStatus(rawValue: status) }
    var wasDefaulted: Bool { default_reason != nil }

    /// True when this user's team still owes a confirmation (REQ-C5). The
    /// caller supplies whether the viewer reported it, since that requires
    /// team membership the model doesn't carry.
    func awaitingMyConfirmation(iReportedIt: Bool) -> Bool {
        statusEnum == .pendingConfirm && !iReportedIt
    }
}

// MARK: - Set score

struct DoublesMatchSet: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let match_id: UUID
    let set_number: Int
    let challenger_games: Int
    let challenged_games: Int
    let challenger_tiebreak: Int?
    let challenged_tiebreak: Int?
    /// REQ-M1: the third set is a 10-point match tiebreak, and when true the
    /// "games" columns hold tiebreak POINTS rather than games.
    let is_match_tiebreak: Bool

    /// "6-4", or "10-8" for a match tiebreak. Always from the challenger's
    /// side — flip at the call site when rendering for the other team.
    /// "7-6(5)" for a tiebreak set: the loser's points, as scorecards do.
    var displayScore: String {
        if let ct = challenger_tiebreak, let dt = challenged_tiebreak, !is_match_tiebreak {
            return "\(challenger_games)-\(challenged_games)(\(min(ct, dt)))"
        }
        return "\(challenger_games)-\(challenged_games)"
    }
}

/// A friend who could be a doubles partner (rpc: doubles_friend_candidates).
///
/// Deliberately NOT rating-filtered — the picker shows all eligible friends
/// and lets the server explain why a particular one can't be chosen, which is
/// more useful than quietly omitting them.
struct DoublesFriendCandidate: Decodable, Identifiable, Hashable, Sendable {
    let player_id: UUID
    let display_name: String?
    let ntrp: Double?
    let city: String?
    /// REQ-T4: already on a team in this ladder this season, so they can't be
    /// picked. Flagged rather than filtered out — a friend who silently isn't
    /// in the search results reads as a broken search.
    let already_on_team: Bool
    var id: UUID { player_id }
}

// MARK: - Recommended partner (rpc: doubles_recommended_partners)

/// A player the caller could legally partner with right now. The server has
/// already applied every eligibility rule — bracket, gender, ±0.5 NTRP,
/// not-already-on-a-team, and blocks in both directions — so anything that
/// arrives here is safe to offer without further filtering.
struct DoublesRecommendedPartner: Decodable, Identifiable, Hashable, Sendable {
    let player_id: UUID
    let display_name: String?
    let ntrp: Double
    let city: String?
    let avatar_url: String?
    /// Absolute NTRP distance from the caller. 0.0 is an exact match.
    let rating_gap: Double

    var id: UUID { player_id }

    /// "Same rating" reads better than "0.0 apart" on an exact match.
    var gapLabel: String {
        rating_gap == 0 ? "Same rating" : String(format: "%.1f apart", rating_gap)
    }
}

// MARK: - Flex Play (PRD §4)

/// A row from `doubles_flex_feed` — an open request this player is eligible
/// for. The server has already applied the 🚨 bracket wall, the requester's
/// skill and gender filters, and blocks in both directions, so anything here
/// can be offered without further filtering.
struct DoublesFlexRequest: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let created_by: UUID
    let creator_name: String?
    let partner_id: UUID?
    let partner_name: String?
    let scheduled_for: Date
    let duration_minutes: Int?
    let location_name: String?
    let city: String?
    /// REQ-NF4 — system-derived from the posting pair's genders, never set by
    /// a user. False when either gender is unknown rather than guessed.
    let is_mixed: Bool
    let filter_any_level: Bool
    let filter_levels: [Double]
    let filter_gender: String
    let approval_mode: String
    let response_count: Int
    let i_responded: Bool

    var isFirstToFill: Bool { approval_mode == "first_to_fill" }

    /// "Marcus Reed & Danny Cole", or just the creator when posting solo.
    var hostNames: String {
        let a = creator_name ?? "Player"
        guard let b = partner_name else { return a }
        return "\(a) & \(b)"
    }

    /// "Any level" or "3.0, 3.5" — REQ-NF1/NF2.
    var levelLabel: String {
        if filter_any_level { return "Any level" }
        return filter_levels
            .sorted()
            .map { String(format: "%.1f", $0) }
            .joined(separator: ", ")
    }

    /// What the poster still needs. Flex is 4 players, so a solo poster needs
    /// three and a pair needs two.
    var slotsWanted: Int { partner_id == nil ? 3 : 2 }
}

/// A request this player posted, with the offers on it.
struct DoublesFlexResponse: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let request_id: UUID
    let responder_id: UUID
    let partner_id: UUID?
    let state: String
    let no_show: Bool
    let created_at: Date

    var isPending: Bool { state == "interested" }
    var isAccepted: Bool { state == "accepted" }
}

/// A Flex match the player is involved in, however they got there.
///
/// Exists because joining someone else's open match used to vanish: the feed
/// shows only `open` requests, and "your requests" matched only ones you
/// created — so a confirmed, scheduled game had nowhere to appear.
struct DoublesFlexMatch: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let created_by: UUID
    let state: String
    /// 'host' | 'partner' | 'joined' | 'pending'
    let my_role: String
    let scheduled_for: Date
    let duration_minutes: Int?
    let location_name: String?
    let city: String?
    let is_mixed: Bool
    let host_names: String?
    let joined_names: String?
    let response_count: Int

    var isMine: Bool { my_role == "host" || my_role == "partner" }
    var isFilled: Bool { state == "filled" }
    var awaitingApproval: Bool { my_role == "pending" }

    /// "You're playing Charlie & Gigi" reads better than a bare list.
    var opponentLine: String {
        if isMine { return joined_names ?? "Waiting for players" }
        return host_names ?? "Host"
    }

    var roleLabel: String {
        switch my_role {
        case "host":    return "You posted this"
        case "partner": return "You're the partner"
        case "joined":  return "You joined"
        default:        return "Waiting on the host"
        }
    }
}

/// A direct player-to-player Flex challenge (REQ-FC1).
///
/// Distinct from `DoublesChallenge`, which is team-vs-team on a ladder. This
/// one has no team, no season and — importantly — **no skill band**: §6 of the
/// PRD pairs a 4.5 with a 2.5 and calls it legal in Flex while illegal on the
/// ladder. Partners are chosen after acceptance and may change (REQ-FP2).
struct DoublesFlexChallenge: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let from_player: UUID
    let from_name: String?
    let to_player: UUID
    let to_name: String?
    let from_partner: UUID?
    let from_partner_name: String?
    let to_partner: UUID?
    let to_partner_name: String?
    let scheduled_for: Date?
    let location_name: String?
    let message: String?
    let state: String
    let is_mixed: Bool
    let i_am_challenger: Bool
    let created_at: Date

    var stateEnum: DoublesChallengeState? { DoublesChallengeState(rawValue: state) }
    var awaitingMyResponse: Bool { state == "sent" && !i_am_challenger }
    var awaitingTheirResponse: Bool { state == "sent" && i_am_challenger }
    var isAccepted: Bool { state == "accepted" }

    var opponentName: String {
        (i_am_challenger ? to_name : from_name) ?? "Player"
    }

    /// This player's own partner slot — whichever side they're on.
    var myPartnerName: String? {
        i_am_challenger ? from_partner_name : to_partner_name
    }
    var theirPartnerName: String? {
        i_am_challenger ? to_partner_name : from_partner_name
    }

    /// REQ-FC1: after acceptance both sides still need a partner.
    var needsMyPartner: Bool { isAccepted && myPartnerName == nil }
}

// MARK: - Notifications (table: public.doubles_notifications)

/// One entry from the notification outbox.
///
/// The outbox exists because `pg_net` isn't installed, so database triggers
/// can't call the send-push Edge Function directly. Notifications are enqueued
/// and drained by a sender — which means the app can read this table and show
/// in-app notifications TODAY, with the push half arriving when send-push is
/// deployed. See supabase/migrations/2026_07_30_doubles_notifications.sql.
struct DoublesNotification: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let recipient_id: UUID
    let kind: String
    let title: String
    let body: String
    let payload: [String: String]?
    let is_broadcast: Bool
    let read_at: Date?
    let created_at: Date

    var isUnread: Bool { read_at == nil }

    /// Deep-link target, e.g. "challenge" / "flex" / "partner_invite".
    var linkType: String? { payload?["type"] }

    /// SF Symbol for the row. Falls back to a bell for kinds this build
    /// doesn't know about — the server may learn new ones before the app does.
    var icon: String {
        switch kind {
        case "partner_invite", "partner_accepted", "partner_declined": return "person.2.fill"
        case "team_confirmed":                                         return "checkmark.seal.fill"
        case "team_dissolved", "invite_expired":                       return "person.2.slash.fill"
        case "team_inactive":                                          return "zzz"
        case "challenge_received", "challenge_accepted",
             "challenge_declined":                                     return "figure.tennis"
        case "score_reported", "score_confirmed", "score_disputed":    return "list.clipboard.fill"
        case "flex_request", "flex_response", "flex_filled":           return "bolt.horizontal.fill"
        default:
            // `default where …` isn't valid Swift, and the season kinds share
            // a prefix rather than being enumerable here.
            return kind.hasPrefix("season_reg") ? "calendar" : "bell.fill"
        }
    }
}

// MARK: - Rate My Match (REQ-F1)

/// The fixed tag vocabulary from `doubles_match_ratings_tags_known`.
///
/// Every one of these describes the OCCASION — level fit, closeness, how easy
/// it was to arrange, the court, punctuality. None describes a person, which
/// is the REQ-F1 / REQ-F2 line: the experience now, the opponent later. Adding
/// a tag that characterises another player would ship REQ-F2 by accident,
/// without the moderation and appeal thinking a player-visible signal needs.
enum DoublesRatingTag: String, CaseIterable, Identifiable, Sendable {
    case goodLevel        = "good_level"
    case closeMatch       = "close_match"
    case easyToArrange    = "easy_to_arrange"
    case greatCourt       = "great_court"
    case startedLate      = "started_late"
    case mismatchedLevel  = "mismatched_level"
    case courtProblem     = "court_problem"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .goodLevel:       "Well matched"
        case .closeMatch:      "Close match"
        case .easyToArrange:   "Easy to arrange"
        case .greatCourt:      "Great court"
        case .startedLate:     "Started late"
        case .mismatchedLevel: "Mismatched level"
        case .courtProblem:    "Court problem"
        }
    }

    /// Positive tags read as praise and negative ones as a complaint, so they
    /// shouldn't look identical.
    var isPositive: Bool {
        switch self {
        case .goodLevel, .closeMatch, .easyToArrange, .greatCourt: true
        case .startedLate, .mismatchedLevel, .courtProblem:        false
        }
    }
}

/// One occasion the player was part of and hasn't rated yet
/// (rpc: doubles_pending_ratings).
struct DoublesPendingRating: Decodable, Identifiable, Hashable, Sendable {
    let kind: String                 // "competitive" | "flex"
    let match_id: UUID?
    let flex_request_id: UUID?
    /// DATE/TIMESTAMP columns decode as String throughout this file — see the
    /// decode rules at the top.
    let played_at: String?
    /// Opponent names for a competitive match, or the venue for a Flex one.
    let title: String?

    /// Deterministic — `.sheet(item:)` and `ForEach` re-read this, so a
    /// freshly-generated fallback would make the row identity change on every
    /// evaluation. The server guarantees exactly one of the two ids is set.
    var id: String {
        "\(kind):\(match_id?.uuidString ?? flex_request_id?.uuidString ?? "none")"
    }
    var isFlex: Bool { kind == "flex" }
}

/// A rating the caller wrote. RLS only ever returns your own — ratings are
/// private to the rater, and no player-visible aggregate exists in v1.
struct DoublesMatchRating: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let match_id: UUID?
    let flex_request_id: UUID?
    let stars: Int
    let tags: [String]
    let comment: String?
}

// MARK: - Standings row (view: public.doubles_standings)

struct DoublesStanding: Decodable, Identifiable, Hashable, Sendable {
    let team_id: UUID
    let ladder_id: UUID
    let team_name: String?
    let team_state: String
    let wins: Int
    let losses: Int
    let sets_won: Int
    let sets_lost: Int
    let games_won: Int
    let games_lost: Int
    /// REQ-K4: highest primary partner's rating. nil until a primary accepts.
    let team_skill: Double?
    /// REQ-ST3 rank. Ties share a position — the view uses rank(), not
    /// row_number(), so an unbroken tie is visible rather than papered over.
    let position: Int
    /// Dodged a challenge and hasn't accepted or played a match in a week,
    /// so it's listed below the active teams (doubles_team_inactive).
    /// Optional so an older view without the column still decodes.
    let inactive: Bool?

    var id: UUID { team_id }
    var isInactive: Bool { inactive == true }

    var record: String { "\(wins)-\(losses)" }
    var setsRecord: String  { "\(sets_won)-\(sets_lost)" }
    var gamesRecord: String { "\(games_won)-\(games_lost)" }

    var displayName: String { team_name ?? "Unnamed team" }
}
