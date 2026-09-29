//
//  DoublesRepository.swift
//  Volee
//
//  Every write in the doubles feature goes through a SECURITY DEFINER RPC —
//  direct INSERT/UPDATE/DELETE is REVOKED on all doubles tables at the
//  database level. That is deliberate: registration windows, skill bands,
//  gender eligibility, roster locks and both-teams score confirmation cannot
//  be expressed as RLS predicates, so a client able to write rows directly
//  would bypass all of them. See supabase/migrations/2026_07_30_doubles_
//  write_rpcs.sql.
//
//  Practical consequence for this file: the write methods below are thin.
//  They exist to name parameters correctly and surface the server's message
//  — NOT to re-implement validation. Where a client-side check appears, it is
//  purely to fail faster with a clearer message; the server is always
//  authoritative and rejects the same case independently.
//
//  Reads go straight through PostgREST, gated by RLS. The 🚨 18+/U18 wall is
//  enforced server-side in those policies, so nothing here needs to filter by
//  bracket — and nothing here should, since a client-side filter would give a
//  false sense that the wall lives in the app.
//

import Foundation

// Every write below posts `.challengesChanged` on the way out, the same
// notification ChallengeRepository posts. Home, Challenges, the Ladder tab
// and MainView's badge all listen, so accepting an invite on the team screen
// updates the other surfaces at once instead of on their next poll.
import Supabase

/// Errors raised before a call reaches the server. The server's own errors
/// arrive as `PostgrestError` with a player-readable `message` — the RPCs are
/// written so that message can be shown verbatim.
enum DoublesError: LocalizedError {
    case notSignedIn
    case noPartnerSelected
    case tooManyPartners
    case noSetsEntered
    case tooManySets

    var errorDescription: String? {
        switch self {
        case .notSignedIn:       return "You need to be signed in to do that."
        case .noPartnerSelected: return "Pick at least one partner to register a team."
        case .tooManyPartners:   return "A team can have at most 4 players."
        case .noSetsEntered:     return "Enter the set scores."
        case .tooManySets:       return "A match is at most 3 sets."
        }
    }
}

/// One set of a reported match, challenger's games first. Encoded straight
/// into the `p_sets` JSON array that `doubles_report_score` expects.
struct DoublesSetEntry: Encodable, Sendable, Hashable {
    let challenger_games: Int
    let challenged_games: Int
    var challenger_tiebreak: Int? = nil
    var challenged_tiebreak: Int? = nil
    /// REQ-M1: set 3 is a 10-point match tiebreak. When true, the games
    /// fields carry tiebreak POINTS.
    var is_match_tiebreak: Bool = false
}

struct DoublesRepository {

    // MARK: - RPC parameter payloads
    //
    // Field names must match the SQL function signatures EXACTLY — PostgREST
    // maps named arguments, so a typo here is a runtime 404, not a compile
    // error.

    private struct RegisterTeamParams: Encodable, Sendable {
        let p_ladder_id: String
        let p_partner_ids: [String]
        let p_team_name: String?
    }

    private struct RespondToInviteParams: Encodable, Sendable {
        let p_team_id: String
        let p_accept: Bool
    }

    private struct SendChallengeParams: Encodable, Sendable {
        let p_challenged_team_id: String
        let p_match_kind: String
        let p_scheduled_for: Date?
        let p_location_name: String?
        let p_location_lat: Double?
        let p_location_lng: Double?
        let p_message: String?
        let p_players: [String]?
    }

    private struct RespondToChallengeParams: Encodable, Sendable {
        let p_challenge_id: String
        let p_action: String
        /// REQ-C3: the two players this side is fielding. Required by the
        /// server only when the roster is bigger than two.
        let p_players: [String]?
    }

    private struct ReportScoreParams: Encodable, Sendable {
        let p_challenge_id: String
        let p_sets: [DoublesSetEntry]?
        let p_default_reason: String?
        let p_defaulting_team_id: String?
    }

    private struct SettleScoreParams: Encodable, Sendable {
        let p_match_id: String
        let p_confirm: Bool
    }

    // MARK: - Reads

    /// Seasons visible to the signed-in user. RLS restricts this to the
    /// caller's own bracket, so an adult never sees a junior season.
    func fetchSeasons() async throws -> [DoublesSeason] {
        try await supabase
            .from("doubles_seasons")
            .select()
            .order("starts_on", ascending: false)
            .execute()
            .value
    }

    /// The season a player would register for right now, if any — the one
    /// still inside its registration or late-registration window (REQ-R1/R2).
    /// Returns nil once late registration closes, which is the cue for the
    /// "Remind me when the next season opens" capture (REQ-R4).
    func fetchOpenSeason() async throws -> DoublesSeason? {
        try await fetchSeasons().first { $0.acceptsRegistrations }
    }

    func fetchLadders(seasonId: UUID) async throws -> [DoublesLadder] {
        try await supabase
            .from("doubles_ladders")
            .select()
            .eq("season_id", value: seasonId.uuidString)
            .execute()
            .value
    }

    /// The ladder this player is eligible for in a given season. Gender is a
    /// direct token match because doubles_ladders.gender uses the same
    /// vocabulary as profiles.gender ('Mens'/'Womens'/'Boys'/'Girls').
    ///
    /// REQ-E5/X3: the app should AUTO-SELECT this rather than asking, since
    /// the server rejects any other choice anyway.
    func fetchEligibleLadder(seasonId: UUID, gender: String) async throws -> DoublesLadder? {
        try await fetchLadders(seasonId: seasonId).first { $0.gender == gender }
    }

    func fetchStandings(ladderId: UUID) async throws -> [DoublesStanding] {
        try await supabase
            .from("doubles_standings")
            .select()
            .eq("ladder_id", value: ladderId.uuidString)
            .order("position", ascending: true)
            .execute()
            .value
    }

    /// Every team membership for a player — pending invites included, which
    /// is what drives the "you've been invited to a team" prompt (REQ-E7).
    func fetchMyMemberships(userId: UUID) async throws -> [DoublesTeamMember] {
        try await supabase
            .from("doubles_team_members")
            .select()
            .eq("player_id", value: userId.uuidString)
            .execute()
            .value
    }

    func fetchPendingInvites(userId: UUID) async throws -> [DoublesTeamMember] {
        try await fetchMyMemberships(userId: userId).filter(\.isPending)
    }

    func fetchTeam(id: UUID) async throws -> DoublesTeam? {
        let rows: [DoublesTeam] = try await supabase
            .from("doubles_teams")
            .select()
            .eq("id", value: id.uuidString)
            .limit(1)
            .execute()
            .value
        return rows.first
    }

    /// Every roster on a ladder in one round trip. The standings screen needs
    /// member names for every team, and fetching per-team would be N+1 against
    /// a list that is already sorted and paged server-side.
    func fetchRostersForLadder(ladderId: UUID) async throws -> [DoublesTeamMember] {
        try await supabase
            .from("doubles_team_members")
            .select()
            .eq("ladder_id", value: ladderId.uuidString)
            .eq("status", value: "accepted")
            .execute()
            .value
    }

    func fetchRoster(teamId: UUID) async throws -> [DoublesTeamMember] {
        try await supabase
            .from("doubles_team_members")
            .select()
            .eq("team_id", value: teamId.uuidString)
            .execute()
            .value
    }

    /// Challenges involving either of the given team ids. PostgREST `or` takes
    /// a comma-separated filter list.
    func fetchChallenges(forTeamIds teamIds: [UUID]) async throws -> [DoublesChallenge] {
        guard !teamIds.isEmpty else { return [] }
        let ids = teamIds.map(\.uuidString).joined(separator: ",")
        return try await supabase
            .from("doubles_challenges")
            .select()
            .or("challenger_team_id.in.(\(ids)),challenged_team_id.in.(\(ids))")
            .order("created_at", ascending: false)
            .execute()
            .value
    }

    func fetchMatch(challengeId: UUID) async throws -> DoublesMatch? {
        let rows: [DoublesMatch] = try await supabase
            .from("doubles_matches")
            .select()
            .eq("challenge_id", value: challengeId.uuidString)
            .limit(1)
            .execute()
            .value
        return rows.first
    }

    func fetchSets(matchId: UUID) async throws -> [DoublesMatchSet] {
        try await supabase
            .from("doubles_match_sets")
            .select()
            .eq("match_id", value: matchId.uuidString)
            .order("set_number", ascending: true)
            .execute()
            .value
    }

    /// Partners the caller could legally team up with, best match first.
    ///
    /// The server applies every rule (bracket, gender, ±0.5 NTRP, already-on-a-
    /// team, and blocks in both directions), so results need no further
    /// filtering here — and shouldn't get any, or the rules would exist twice.
    /// An empty result can mean "nobody available" OR "you aren't eligible";
    /// the picker treats both the same, since registration surfaces the real
    /// reason with better wording.
    func fetchRecommendedPartners(ladderId: UUID, limit: Int = 20) async throws
        -> [DoublesRecommendedPartner]
    {
        struct Params: Encodable, Sendable { let p_ladder_id: String; let p_limit: Int }
        return try await supabase
            .rpc("doubles_recommended_partners",
                 params: Params(p_ladder_id: ladderId.uuidString, p_limit: limit))
            .execute()
            .value
    }

    /// Friends who could partner the caller on this ladder.
    ///
    /// Registration is friends-only: it shouldn't hand a new player a list of
    /// strangers' names. Returns everyone eligible by bracket and ladder
    /// WITHOUT the rating band, so the picker can explain why an ineligible
    /// friend can't be chosen rather than silently omitting them.
    func fetchFriendCandidates(ladderId: UUID) async throws -> [DoublesFriendCandidate] {
        struct Params: Encodable, Sendable { let p_ladder_id: String }
        return try await supabase
            .rpc("doubles_friend_candidates", params: Params(p_ladder_id: ladderId.uuidString))
            .execute()
            .value
    }

    /// Pre-flight partner check so the UI can disable Invite and explain why
    /// BEFORE an invite is spent (REQ-E9). Mirrors — never replaces — the
    /// identical check inside doubles_register_team.
    ///
    /// Pass the ladder whenever you have one. Without it the server can only
    /// answer the ladder-independent question ("could these two ever be
    /// partners?"); with it, it also enforces REQ-T4 availability and names
    /// whoever is already on a team.
    func checkPartnerEligibility(playerA: UUID, playerB: UUID, ladderId: UUID? = nil) async throws
        -> (eligible: Bool, reason: String?)
    {
        struct Row: Decodable { let eligible: Bool; let reason: String? }
        struct Params: Encodable, Sendable {
            let player_a: String
            let player_b: String
            let p_ladder_id: String?
        }

        let rows: [Row] = try await supabase
            .rpc("doubles_partner_eligible",
                 params: Params(player_a: playerA.uuidString,
                                player_b: playerB.uuidString,
                                p_ladder_id: ladderId?.uuidString))
            .execute()
            .value
        guard let row = rows.first else { return (false, "Couldn't check that partner.") }
        return (row.eligible, row.reason)
    }

    // MARK: - Editing a team during late registration (REQ-R2)

    /// Invite another player onto a confirmed team. Server re-checks REQ-T1's
    /// ceiling of four, REQ-K2's ±0.5 against every current member, and
    /// REQ-T4 — so a refusal here is the real rule, not a guess.
    func addTeamMember(teamId: UUID, playerId: UUID) async throws {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        struct Params: Encodable, Sendable { let p_team_id: String; let p_player_id: String }
        try await supabase
            .rpc("doubles_add_team_member",
                 params: Params(p_team_id: teamId.uuidString, p_player_id: playerId.uuidString))
            .execute()
    }

    /// Drop someone, or leave yourself. Refuses below REQ-T1's minimum of two.
    func removeTeamMember(teamId: UUID, playerId: UUID) async throws {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        struct Params: Encodable, Sendable { let p_team_id: String; let p_player_id: String }
        try await supabase
            .rpc("doubles_remove_team_member",
                 params: Params(p_team_id: teamId.uuidString, p_player_id: playerId.uuidString))
            .execute()
    }

    func renameTeam(teamId: UUID, name: String) async throws {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        struct Params: Encodable, Sendable { let p_team_id: String; let p_name: String }
        try await supabase
            .rpc("doubles_rename_team",
                 params: Params(p_team_id: teamId.uuidString, p_name: name))
            .execute()
    }

    // MARK: - Rate My Match (REQ-F1)

    /// Occasions the caller played and hasn't rated — competitive matches once
    /// both teams confirmed, and Flex requests once filled and started. One
    /// list, so the prompt doesn't have to reimplement eligibility per shape.
    func fetchPendingRatings() async throws -> [DoublesPendingRating] {
        struct Empty: Encodable, Sendable {}
        return try await supabase
            .rpc("doubles_pending_ratings", params: Empty())
            .execute()
            .value
    }

    /// The caller's own ratings. RLS returns nothing else — ratings are
    /// private to the rater and there is no player-visible aggregate in v1,
    /// deliberately: REQ-F2 is out of scope and a per-match average is one
    /// join from being a per-player one.
    func fetchMyRatings() async throws -> [DoublesMatchRating] {
        try await supabase
            .from("doubles_match_ratings")
            .select("id,match_id,flex_request_id,stars,tags,comment")
            .order("created_at", ascending: false)
            .execute()
            .value
    }

    // MARK: - Lineups (REQ-C3 subs)

    /// Change which two of my team play an unscored match.
    func setLineup(challengeId: UUID, players: [UUID]) async throws {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        struct Params: Encodable, Sendable { let p_challenge_id: String; let p_players: [String] }
        try await supabase
            .rpc("doubles_set_lineup",
                 params: Params(p_challenge_id: challengeId.uuidString,
                                p_players: players.map(\.uuidString)))
            .execute()
    }

    // MARK: - Sandbagger flags (REQ-SB1)

    struct SandbagCandidate: Decodable, Identifiable, Hashable, Sendable {
        let player_id: UUID
        let display_name: String
        var id: UUID { player_id }
    }

    /// The opposing players I'm allowed to flag on a confirmed match.
    func sandbagCandidates(matchId: UUID) async throws -> [SandbagCandidate] {
        struct Params: Encodable, Sendable { let p_match_id: String }
        return try await supabase
            .rpc("doubles_sandbag_candidates", params: Params(p_match_id: matchId.uuidString))
            .execute()
            .value
    }

    func flagSandbagger(matchId: UUID, playerId: UUID, reason: String?) async throws {
        struct Params: Encodable, Sendable {
            let p_match_id: String; let p_player_id: String; let p_reason: String?
        }
        try await supabase
            .rpc("doubles_flag_sandbagger",
                 params: Params(p_match_id: matchId.uuidString,
                                p_player_id: playerId.uuidString,
                                p_reason: reason?.nilIfEmpty))
            .execute()
    }

    // MARK: - Next season reminder (REQ-R4)

    func remindNextSeason() async throws {
        try await supabase.rpc("doubles_remind_next_season").execute()
    }

    func hasSeasonReminder() async throws -> Bool {
        try await supabase.rpc("doubles_has_season_reminder").execute().value
    }

    /// REQ-F1. Pass exactly one of `matchId` / `flexRequestId`. Upserts, so
    /// submitting again replaces rather than erroring — a second tap is far
    /// more likely a retry than an attack.
    @discardableResult
    func rateMatch(matchId: UUID? = nil,
                   flexRequestId: UUID? = nil,
                   stars: Int,
                   tags: [DoublesRatingTag] = [],
                   comment: String? = nil) async throws -> UUID {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        struct Params: Encodable, Sendable {
            let p_stars: Int
            let p_match_id: String?
            let p_flex_request_id: String?
            let p_tags: [String]
            let p_comment: String?
        }
        return try await supabase
            .rpc("doubles_rate_match",
                 params: Params(p_stars: stars,
                                p_match_id: matchId?.uuidString,
                                p_flex_request_id: flexRequestId?.uuidString,
                                p_tags: tags.map(\.rawValue),
                                p_comment: comment?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty))
            .execute()
            .value
    }

    // MARK: - Direct Flex challenges (REQ-FC1 / REQ-FC2)

    /// Live player-to-player Flex challenges involving this player.
    func fetchFlexChallenges() async throws -> [DoublesFlexChallenge] {
        struct Empty: Encodable, Sendable {}
        return try await supabase
            .rpc("doubles_flex_challenges_mine", params: Empty())
            .execute()
            .value
    }

    /// REQ-FC1/FC2: challenge a specific PLAYER to a Flex match.
    ///
    /// Takes a player id rather than a team, which is what lets the same call
    /// serve both entry points the spec asks for — the ladder and general
    /// player search. There is deliberately no rating check: Flex has no skill
    /// band (§6's worked example pairs a 4.5 with a 2.5).
    @discardableResult
    func challengePlayerToFlex(
        playerId: UUID,
        scheduledFor: Date? = nil,
        durationMinutes: Int = 90,
        locationName: String? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        message: String? = nil,
        myPartnerId: UUID? = nil
    ) async throws -> UUID {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        struct Params: Encodable, Sendable {
            let p_to_player: String
            let p_scheduled_for: Date?
            let p_duration_minutes: Int
            let p_location_name: String?
            let p_location_lat: Double?
            let p_location_lng: Double?
            let p_message: String?
            let p_my_partner: String?
        }
        return try await supabase
            .rpc("doubles_flex_challenge_player", params: Params(
                p_to_player: playerId.uuidString,
                p_scheduled_for: scheduledFor,
                p_duration_minutes: durationMinutes,
                p_location_name: locationName?.nilIfEmpty,
                p_location_lat: latitude,
                p_location_lng: longitude,
                p_message: message?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                p_my_partner: myPartnerId?.uuidString))
            .execute()
            .value
    }

    @discardableResult
    func respondToFlexChallenge(id: UUID, accept: Bool, myPartnerId: UUID? = nil) async throws -> String {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        struct Params: Encodable, Sendable {
            let p_challenge_id: String
            let p_accept: Bool
            let p_my_partner: String?
        }
        return try await supabase
            .rpc("doubles_flex_challenge_respond",
                 params: Params(p_challenge_id: id.uuidString, p_accept: accept,
                                p_my_partner: myPartnerId?.uuidString))
            .execute()
            .value
    }

    /// REQ-FC1 + REQ-FP2: pick or change your partner, any time before the
    /// match. Unlike a ladder roster (REQ-T2) this is never locked.
    @discardableResult
    func setFlexChallengePartner(id: UUID, partnerId: UUID) async throws -> String {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        struct Params: Encodable, Sendable { let p_challenge_id: String; let p_partner: String }
        return try await supabase
            .rpc("doubles_flex_challenge_set_partner",
                 params: Params(p_challenge_id: id.uuidString, p_partner: partnerId.uuidString))
            .execute()
            .value
    }

    @discardableResult
    func cancelFlexChallenge(id: UUID) async throws -> String {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        struct Params: Encodable, Sendable { let p_challenge_id: String }
        return try await supabase
            .rpc("doubles_flex_challenge_cancel", params: Params(p_challenge_id: id.uuidString))
            .execute()
            .value
    }

    // MARK: - Notifications

    /// This player's notifications, newest first. RLS scopes it to
    /// `recipient_id = auth.uid()`, so there's nothing to filter here.
    ///
    /// Reads the outbox directly rather than waiting on push: partner invites
    /// (REQ-E7), challenges, score confirmations and Flex broadcasts all
    /// surface in-app immediately, and APNs delivery is additive on top.
    func fetchNotifications(limit: Int = 50) async throws -> [DoublesNotification] {
        try await supabase
            .from("doubles_notifications")
            .select()
            .order("created_at", ascending: false)
            .limit(limit)
            .execute()
            .value
    }

    func unreadNotificationCount() async throws -> Int {
        try await fetchNotifications(limit: 100).filter(\.isUnread).count
    }

    @discardableResult
    func markNotificationsRead(ids: [UUID]) async throws -> Int {
        guard !ids.isEmpty else { return 0 }
        struct Params: Encodable, Sendable { let p_ids: [String] }
        return try await supabase
            .rpc("doubles_mark_notifications_read",
                 params: Params(p_ids: ids.map(\.uuidString)))
            .execute()
            .value
    }

    // MARK: - Flex Play (PRD §4)

    /// Open Flex requests this player is eligible for (REQ-OM2).
    ///
    /// No ladder membership is required anywhere in this path — REQ-FP4 makes
    /// Flex available to every player, including those on no ladder at all.
    /// The 🚨 bracket wall is applied server-side inside the function AND by
    /// RLS, so nothing here filters by age and nothing here should.
    func fetchFlexFeed(limit: Int = 50) async throws -> [DoublesFlexRequest] {
        struct Params: Encodable, Sendable { let p_limit: Int }
        return try await supabase
            .rpc("doubles_flex_feed", params: Params(p_limit: limit))
            .execute()
            .value
    }

    /// Every Flex match this player is involved in — as host, named partner,
    /// or accepted responder.
    ///
    /// Replaces a read that filtered on `created_by`, which meant joining
    /// someone else's match made it disappear entirely: gone from the feed
    /// (correctly — it's no longer open) and absent from your own list.
    func fetchMyFlexMatches() async throws -> [DoublesFlexMatch] {
        struct Empty: Encodable, Sendable {}
        return try await supabase
            .rpc("doubles_flex_my_matches", params: Empty())
            .execute()
            .value
    }

    func fetchFlexResponses(requestId: UUID) async throws -> [DoublesFlexResponse] {
        try await supabase
            .from("doubles_flex_responses")
            .select()
            .eq("request_id", value: requestId.uuidString)
            .order("created_at", ascending: true)
            .execute()
            .value
    }

    /// REQ-OM1: post an open request. Passing no levels means "any level"
    /// (REQ-NF2) — the server normalises that, so callers don't have to.
    @discardableResult
    func createFlexRequest(
        scheduledFor: Date,
        partnerId: UUID? = nil,
        durationMinutes: Int? = nil,
        locationName: String? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        anyLevel: Bool = false,
        levels: [Double] = [],
        gender: String = "Mixed",
        manualApproval: Bool = false
    ) async throws -> UUID {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        struct Params: Encodable, Sendable {
            let p_scheduled_for: Date
            let p_partner_id: String?
            let p_duration_minutes: Int?
            let p_location_name: String?
            let p_location_lat: Double?
            let p_location_lng: Double?
            let p_any_level: Bool
            let p_levels: [Double]
            let p_gender: String
            let p_approval_mode: String
        }
        return try await supabase
            .rpc("doubles_flex_create_request", params: Params(
                p_scheduled_for: scheduledFor,
                p_partner_id: partnerId?.uuidString,
                p_duration_minutes: durationMinutes,
                p_location_name: locationName?.nilIfEmpty,
                p_location_lat: latitude,
                p_location_lng: longitude,
                p_any_level: anyLevel,
                p_levels: levels,
                p_gender: gender,
                p_approval_mode: manualApproval ? "manual" : "first_to_fill"
            ))
            .execute()
            .value
    }

    /// REQ-OM3. Returns "filled" when this response closed the request
    /// (first-to-fill), or "interested" when it's awaiting approval.
    @discardableResult
    func respondToFlex(requestId: UUID, partnerId: UUID? = nil) async throws -> String {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        struct Params: Encodable, Sendable {
            let p_request_id: String
            let p_partner_id: String?
        }
        return try await supabase
            .rpc("doubles_flex_respond",
                 params: Params(p_request_id: requestId.uuidString,
                                p_partner_id: partnerId?.uuidString))
            .execute()
            .value
    }

    /// Manual-approval mode only — the poster picks who fills the match.
    @discardableResult
    func approveFlexResponse(responseId: UUID) async throws -> String {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        struct Params: Encodable, Sendable { let p_response_id: String }
        return try await supabase
            .rpc("doubles_flex_approve", params: Params(p_response_id: responseId.uuidString))
            .execute()
            .value
    }

    @discardableResult
    func cancelFlexRequest(requestId: UUID) async throws -> String {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        struct Params: Encodable, Sendable { let p_request_id: String }
        return try await supabase
            .rpc("doubles_flex_cancel", params: Params(p_request_id: requestId.uuidString))
            .execute()
            .value
    }

    // MARK: - Writes (all via RPC)

    /// Creates a PENDING team with the caller accepted and each partner
    /// invited. The team only becomes confirmed — locking the roster — once
    /// every invite is answered and at least two players accepted.
    ///
    /// Returns the new team id. Throws with the server's message on any
    /// eligibility failure (window closed, wrong ladder, skill spread,
    /// already on a team, cross-bracket).
    @discardableResult
    func registerTeam(ladderId: UUID, partnerIds: [UUID], teamName: String?) async throws -> UUID {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        guard !partnerIds.isEmpty else { throw DoublesError.noPartnerSelected }
        // REQ-T1: caller + at most 3 partners.
        guard partnerIds.count <= 3 else { throw DoublesError.tooManyPartners }

        let params = RegisterTeamParams(
            p_ladder_id: ladderId.uuidString,
            p_partner_ids: partnerIds.map(\.uuidString),
            p_team_name: teamName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        )
        return try await supabase
            .rpc("doubles_register_team", params: params)
            .execute()
            .value
    }

    /// Accept or decline a partner invite (REQ-E7). Returns the server's
    /// outcome string: "declined", "accepted", or "accepted_team_confirmed"
    /// — the last of which is the cue to tell the user their team is locked
    /// in for the season.
    @discardableResult
    func respondToInvite(teamId: UUID, accept: Bool) async throws -> String {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        return try await supabase
            .rpc("doubles_respond_to_invite",
                 params: RespondToInviteParams(p_team_id: teamId.uuidString, p_accept: accept))
            .execute()
            .value
    }

    /// REQ-C1: challenge any confirmed team on your ladder. There is no
    /// positional restriction by design, so the UI should not impose one.
    @discardableResult
    func sendChallenge(
        challengedTeamId: UUID,
        kind: DoublesMatchKind = .competitive,
        scheduledFor: Date? = nil,
        locationName: String? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        message: String? = nil,
        players: [UUID]? = nil
    ) async throws -> UUID {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        let params = SendChallengeParams(
            p_challenged_team_id: challengedTeamId.uuidString,
            p_match_kind: kind.rawValue,
            p_scheduled_for: scheduledFor,
            p_location_name: locationName?.nilIfEmpty,
            p_location_lat: latitude,
            p_location_lng: longitude,
            p_message: message?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            p_players: players?.map(\.uuidString)
        )
        return try await supabase
            .rpc("doubles_send_challenge", params: params)
            .execute()
            .value
    }

    /// REQ-C4 transitions. Any accepted member of the relevant team may act
    /// (REQ-T1) — the server decides which side is allowed which action.
    enum ChallengeAction: String {
        case accept, decline, schedule, cancel
    }

    /// REQ-C3: pass the two players being fielded when accepting. The server
    /// requires it only for a roster bigger than two — a pair has no choice to
    /// make and isn't asked.
    @discardableResult
    func respondToChallenge(challengeId: UUID,
                            action: ChallengeAction,
                            players: [UUID]? = nil) async throws -> String {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        return try await supabase
            .rpc("doubles_respond_to_challenge",
                 params: RespondToChallengeParams(p_challenge_id: challengeId.uuidString,
                                                  p_action: action.rawValue,
                                                  p_players: players?.map(\.uuidString)))
            .execute()
            .value
    }

    /// Report a played match. Sets are challenger-first regardless of which
    /// side is reporting — flip in the UI, not here, so the payload always
    /// matches the stored orientation.
    ///
    /// The winner is DERIVED server-side from these sets and is deliberately
    /// not a parameter: a client cannot declare who won.
    @discardableResult
    func reportScore(challengeId: UUID, sets: [DoublesSetEntry]) async throws -> UUID {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        guard !sets.isEmpty else { throw DoublesError.noSetsEntered }
        guard sets.count <= 3 else { throw DoublesError.tooManySets }

        let params = ReportScoreParams(
            p_challenge_id: challengeId.uuidString,
            p_sets: sets,
            p_default_reason: nil,
            p_defaulting_team_id: nil
        )
        return try await supabase
            .rpc("doubles_report_score", params: params)
            .execute()
            .value
    }

    /// REQ-M2: record a no-show or withdrawal. Writes a win/loss with no set
    /// rows, so a match nobody played can't move anyone's games tiebreakers.
    @discardableResult
    func reportDefault(challengeId: UUID,
                       defaultingTeamId: UUID,
                       reason: DefaultReason) async throws -> UUID {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        let params = ReportScoreParams(
            p_challenge_id: challengeId.uuidString,
            p_sets: nil,
            p_default_reason: reason.rawValue,
            p_defaulting_team_id: defaultingTeamId.uuidString
        )
        return try await supabase
            .rpc("doubles_report_score", params: params)
            .execute()
            .value
    }

    enum DefaultReason: String {
        case noShow     = "no_show"
        case withdrawal
    }

    /// REQ-C5: the team that did NOT report confirms or disputes. The server
    /// rejects a self-confirmation, so the UI can offer this freely and let
    /// the message explain when it isn't the viewer's turn.
    ///
    /// A dispute currently parks the match out of standings and stops — there
    /// is no adjudication path yet (PRD Q-F). Don't promise the user a
    /// resolution the product can't deliver.
    @discardableResult
    func settleScore(matchId: UUID, confirm: Bool) async throws -> String {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        return try await supabase
            .rpc("doubles_settle_score",
                 params: SettleScoreParams(p_match_id: matchId.uuidString, p_confirm: confirm))
            .execute()
            .value
    }
}

// MARK: - Helpers

private extension String {
    /// Treat an all-whitespace field as absent so optional text columns stay
    /// NULL rather than storing "".
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
