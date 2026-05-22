//
//  ChallengeRepository.swift
//  Volee
//
//  Created by Claude on 3/22/26.
//

import Foundation
import Supabase

struct ChallengeRepository {

    // MARK: - Insert Payloads

    private struct ChallengeInsert: Encodable, Sendable {
        let from_user: String
        let to_user: String?
        let sport: String
        let message: String?
        let status: String
        let scheduled_for: Date?
        /// Open-challenge time-range upper bound (nil for direct challenges
        /// and legacy single-point open challenges).
        let scheduled_for_end: Date?
        let location_name: String?
        let location_lat: Double?
        let location_lng: Double?
        let match_format: String?
        let challenge_type: String
        let range_miles: Double?
        let city: String?
        let is_ranked: Bool?
        let guest_fee: String?
        let balls_provided: String?
        let court_info: String?
        let advice: String?
        let rating_window: Int?  // open-challenge skill restriction (V-rating points; nil = unrestricted)
    }

    private struct CounterOfferUpdate: Encodable, Sendable {
        let status: String
        let counter_offer_date: Date
        let counter_offer_message: String?
        let counter_offer_location: String?
    }

    private struct AcceptCounterUpdate: Encodable, Sendable {
        let status: String
        let scheduled_for: Date
    }

    private struct ProposeScoreUpdate: Encodable, Sendable {
        let status: String
        let proposed_score: String
        let proposed_winner: String
        let proposed_by: String
        // Explicitly null so a new proposal clears the prior dispute marker
        // and the "Score Disputed" pill goes away on both players' cards.
        let score_disputed_at: Date?
        // Drives the 24h auto-accept cron (auto_accept_stale_scores).
        let score_proposed_at: Date
    }

    private struct DisputeScoreUpdate: Encodable, Sendable {
        let status: String
        let proposed_score: String?
        let proposed_winner: String?
        let proposed_by: String?
        // Stamp the dispute moment so MainView can detect the transition
        // (proposer -> opponent disputed) and render the persistent pill.
        let score_disputed_at: Date
    }

    // MARK: - Direct Challenge

    /// Returns the inserted challenge's UUID. SendChallengeView needs this
    /// so it can hand the ID to `ReminderPrefs.schedule(challengeId:)` for
    /// sender-side reminders that participate in `ReminderSync` reconciliation.
    @discardableResult
    func sendChallenge(
        fromUser: UUID,
        toUser: UUID,
        sport: String,
        message: String?,
        scheduledFor: Date?,
        locationName: String?,
        locationLat: Double?,
        locationLng: Double?,
        matchFormat: MatchFormat? = nil,
        guestFee: String? = nil,
        ballsProvided: String? = nil,
        courtInfo: String? = nil,
        advice: String? = nil
    ) async throws -> UUID {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        let payload = ChallengeInsert(
            from_user: fromUser.uuidString,
            to_user: toUser.uuidString,
            sport: sport.lowercased(),
            message: message,
            status: "pending",
            scheduled_for: scheduledFor,
            scheduled_for_end: nil,  // direct challenges always use a single time
            location_name: locationName,
            location_lat: locationLat,
            location_lng: locationLng,
            match_format: matchFormat?.rawValue,
            challenge_type: "direct",
            range_miles: nil,
            city: nil,
            is_ranked: true,
            guest_fee: guestFee,
            balls_provided: ballsProvided,
            court_info: courtInfo,
            advice: advice,
            rating_window: nil  // direct challenges don't have a visibility window
        )
        // Select-back the inserted row so we can hand the caller the UUID
        // without a separate round-trip. .single() decodes one row;
        // PostgREST returns the inserted row when `Prefer: return=representation`
        // is set (the SDK does this for .select() chained off .insert()).
        struct InsertedId: Decodable, Sendable { let id: UUID }
        let inserted: InsertedId = try await supabase
            .from("challenges")
            .insert(payload)
            .select("id")
            .single()
            .execute()
            .value
        return inserted.id
    }

    // MARK: - Open Challenge

    /// Returns the inserted challenge's UUID. PostOpenChallengeView needs
    /// this so it can save the poster's reminder prefs to `ReminderStore`
    /// keyed by challenge id - those prefs are picked up by `ReminderSync`
    /// the next time the poster refreshes their challenges list AFTER
    /// someone accepts (status flips to 'accepted' + scheduled_for becomes
    /// the accepter's chosen time), at which point the notifications get
    /// scheduled relative to the actual match time.
    @discardableResult
    func sendOpenChallenge(
        fromUser: UUID,
        sport: String,
        message: String?,
        scheduledFor: Date?,
        scheduledForEnd: Date? = nil,
        locationName: String?,
        locationLat: Double?,
        locationLng: Double?,
        city: String?,
        rangeMiles: Double,
        isRanked: Bool,
        matchFormat: MatchFormat? = nil,
        guestFee: String? = nil,
        ballsProvided: String? = nil,
        courtInfo: String? = nil,
        advice: String? = nil,
        ratingWindow: Int? = nil
    ) async throws -> UUID {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        let payload = ChallengeInsert(
            from_user: fromUser.uuidString,
            to_user: nil,
            sport: sport.lowercased(),
            message: message,
            status: "pending",
            scheduled_for: scheduledFor,
            scheduled_for_end: scheduledForEnd,
            location_name: locationName,
            location_lat: locationLat,
            location_lng: locationLng,
            match_format: matchFormat?.rawValue,
            challenge_type: "open",
            range_miles: rangeMiles,
            city: city,
            is_ranked: isRanked,
            guest_fee: guestFee,
            balls_provided: ballsProvided,
            court_info: courtInfo,
            advice: advice,
            rating_window: ratingWindow
        )
        struct InsertedId: Decodable, Sendable { let id: UUID }
        let inserted: InsertedId = try await supabase
            .from("challenges")
            .insert(payload)
            .select("id")
            .single()
            .execute()
            .value
        return inserted.id
    }

    /// Accept an open challenge via SECURITY DEFINER RPC (bypasses RLS).
    ///
    /// `chosenTime` lets the accepter pick a specific moment inside the
    /// poster's available window (range challenges). When supplied, the
    /// RPC locks `scheduled_for` to that time and clears
    /// `scheduled_for_end` - the match becomes a normal single-time
    /// scheduled match from here on. When nil, the existing
    /// scheduled_for/scheduled_for_end on the row are preserved.
    ///
    /// Encoding note (this is what kept breaking Bug 1):
    /// We DO NOT trust the Supabase Swift SDK's default Date encoding for
    /// this RPC. Depending on the SDK's encoder configuration it can emit
    /// `Date` as either an unambiguous ISO8601 with offset, or as a
    /// timezone-stripped string that PostgreSQL re-interprets as UTC -
    /// which silently shifts the user's local 10 AM into UTC 10 AM
    /// (= 6 AM EDT), throwing the time hours outside the poster's window.
    /// To remove the ambiguity entirely, we hand-format the chosen time
    /// as an explicit-UTC ISO8601 string ("2026-04-29T14:00:00Z") and
    /// declare the param as String. PostgreSQL's timestamptz column
    /// parses that one canonical form correctly every time.
    func acceptOpenChallenge(
        id: UUID,
        acceptingUser: UUID,
        chosenTime: Date? = nil,
        chosenEndTime: Date? = nil
    ) async throws {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }

        // Hand-format both timestamps as explicit-UTC ISO8601 strings. The
        // SDK's default Date encoder strips the timezone, which the
        // server then re-interprets as UTC and silently shifts the user's
        // intent. See `utcISO8601String` and the unit tests in
        // VoleeTests/SmokeTests.swift > UTCISO8601Tests.
        let formattedStart: String? = chosenTime.map { Self.utcISO8601String(from: $0) }
        let formattedEnd:   String? = chosenEndTime.map { Self.utcISO8601String(from: $0) }

        struct AcceptOpenParams: Encodable, Sendable {
            let p_challenge_id: String
            let p_user_id: String
            let p_chosen_time: String?
            let p_chosen_end_time: String?
        }
        let params = AcceptOpenParams(
            p_challenge_id: id.uuidString,
            p_user_id: acceptingUser.uuidString,
            p_chosen_time: formattedStart,
            p_chosen_end_time: formattedEnd
        )
        try await supabase
            .rpc("accept_open_challenge", params: params)
            .execute()
    }

    /// Format `date` as an unambiguous UTC ISO8601 string PostgreSQL will
    /// always parse the same way regardless of how the SDK might otherwise
    /// encode `Date`. e.g. local 10:00 AM EDT → "2026-04-29T14:00:00Z".
    /// Uses POSIX DateFormatter (not ISO8601DateFormatter) - deterministic
    /// and unit-testable across iOS versions.
    static func utcISO8601String(from date: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        return f.string(from: date)
    }

    // MARK: - Fetch

    func fetchMyChallenges(userId: UUID) async throws -> [Challenge] {
        return try await supabase
            .from("challenges")
            .select()
            .or("from_user.eq.\(userId.uuidString),to_user.eq.\(userId.uuidString)")
            .order("created_at", ascending: false)
            .execute()
            .value
    }

    /// Fetch open challenges (for the open challenge board)
    func fetchOpenChallenges() async throws -> [Challenge] {
        // Sweep expired open challenges before reading. The RPC marks any
        // pending open post whose available window has ended as cancelled,
        // so the SELECT below never returns a dead post. `try?` because
        // the cleanup is best-effort - if RLS or a transient error blocks
        // it, we still want to return the live posts. Idempotent + cheap
        // (single UPDATE … WHERE), safe to call on every fetch.
        struct Empty: Encodable, Sendable {}
        try? await supabase.rpc("expire_old_open_challenges", params: Empty()).execute()

        return try await supabase
            .from("challenges")
            .select()
            .eq("challenge_type", value: "open")
            .eq("status", value: "pending")
            .order("created_at", ascending: false)
            .execute()
            .value
    }

    /// In-memory filter for already-fetched open challenges. Use when the
    /// caller already has a `[UUID: Int]` map of poster ratings (e.g. from
    /// a prior `fetchRankedProfiles` call) - avoids a redundant DB round
    /// trip just to evaluate visibility.
    static func visibleOpenChallenges(
        _ challenges: [Challenge],
        viewerId: UUID,
        viewerRating: Int,
        posterRatings: [UUID: Int],
        viewerIsAdult: Bool? = nil,
        posterIsAdult: [UUID: Bool] = [:]
    ) -> [Challenge] {
        challenges.filter { c in
            if c.from_user == viewerId { return true }
            // Bracket gate (Tara hard rule, see CLAUDE.md). Only enforced
            // when the caller passes viewerIsAdult - keeps legacy callers
            // working until they migrate. Fails closed for missing posters.
            if let viewerIsAdult {
                guard let posterAdult = posterIsAdult[c.from_user] else { return false }
                if posterAdult != viewerIsAdult { return false }
            }
            guard let window = c.rating_window else { return true }
            guard let posterRating = posterRatings[c.from_user] else { return true }
            return abs(posterRating - viewerRating) <= window
        }
    }

    /// True when these two users have any non-terminated match together -
    /// pending, accepted, counter-offered, score-pending, OR completed.
    /// Used as one of the two gates that unlock DMs (the other being an
    /// accepted friendship) per CLAUDE.md's "messaging is gated" rule.
    ///
    /// `completed` is included so the gate doesn't slam shut the second
    /// a match ends - testers reported tapping Message on a finished
    /// match and getting the "add as friend" banner. Excludes only the
    /// hard-no-interaction states (`declined`, `cancelled`, `no_show`)
    /// where the players never actually played together.
    ///
    /// Cross-bracket DMs are still blocked by the bracket check upstream
    /// in ConversationView.checkMessagingEligibility - broadening the
    /// status list here doesn't loosen the safety rule.
    func hasActiveChallengeBetween(userA: UUID, userB: UUID) async throws -> Bool {
        let a = userA.uuidString
        let b = userB.uuidString
        let rows: [Challenge] = try await supabase
            .from("challenges")
            .select()
            .or("and(from_user.eq.\(a),to_user.eq.\(b)),and(from_user.eq.\(b),to_user.eq.\(a))")
            .in("status", values: ["pending", "accepted", "counter_offered", "score_pending", "completed"])
            .limit(1)
            .execute()
            .value
        return !rows.isEmpty
    }

    /// Open challenges filtered for a specific viewer. Two gates:
    ///   1. **Bracket** (Tara hard rule, see CLAUDE.md): the viewer must
    ///      share the poster's bracket (adult ↔ adult or junior ↔ junior).
    ///      Cross-bracket posts are dropped, no exceptions.
    ///   2. **Rating window**: posts with `rating_window` set are hidden
    ///      from viewers whose rating differs from the poster's by more
    ///      than that many points. Posts without a window pass.
    /// The viewer always sees their own posts (regardless of either gate).
    ///
    /// We do all of this client-side so the raw rating number never leaks
    /// through a server-side query the way it would via RLS.
    ///
    /// Defaults `viewerIsAdult` to nil to keep older callers compiling
    /// while they migrate; callers that pass nil get the rating-window
    /// gate only and the bracket gate is skipped (legacy behavior). New
    /// call sites should always pass `viewerIsAdult` explicitly.
    func fetchOpenChallengesVisibleTo(
        viewerId: UUID,
        viewerRating: Int,
        viewerIsAdult: Bool? = nil
    ) async throws -> [Challenge] {
        let challenges = try await fetchOpenChallenges()

        // Collect every poster id we need profile data for: bracket gate
        // needs ALL posters (except the viewer themselves); rating-window
        // only needs windowed posters. We always do the bigger fetch when
        // bracket gating is on, since both filters reuse the same map.
        let needBracketGate = viewerIsAdult != nil
        let needPosterIds: Set<UUID>
        if needBracketGate {
            needPosterIds = Set(
                challenges.compactMap { c -> UUID? in
                    c.from_user == viewerId ? nil : c.from_user
                }
            )
        } else {
            needPosterIds = Set(
                challenges.compactMap { c -> UUID? in
                    guard c.rating_window != nil, c.from_user != viewerId else { return nil }
                    return c.from_user
                }
            )
        }

        guard !needPosterIds.isEmpty else { return challenges }
        let posterProfiles = try await ProfileRepository()
            .fetchProfiles(ids: Array(needPosterIds))

        return challenges.filter { c in
            // Always show your own posts.
            if c.from_user == viewerId { return true }
            // Bracket gate first - fails closed when poster is missing.
            if let viewerIsAdult {
                guard let p = posterProfiles[c.from_user] else { return false }
                if p.isAdult != viewerIsAdult { return false }
            }
            // Rating-window gate.
            guard let window = c.rating_window else { return true }
            guard let posterRating = posterProfiles[c.from_user]?.rating else { return true }
            return abs(posterRating - viewerRating) <= window
        }
    }

    // MARK: - Actions

    /// Directly updates `scheduled_for` (and optionally location) without changing the
    /// challenge status. Used when the original sender wants to adjust their own pending
    /// challenge before the recipient has accepted.
    func rescheduleChallenge(
        id: UUID,
        newDate: Date,
        locationName: String? = nil,
        locationLat: Double? = nil,
        locationLng: Double? = nil
    ) async throws {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        struct RescheduleUpdate: Encodable, Sendable {
            let scheduled_for: Date
            let location_name: String?
            let location_lat: Double?
            let location_lng: Double?
        }
        // Only overwrite location columns when caller actually provided a new location.
        // (A nil locationName means "leave existing location alone.")
        if locationName != nil {
            try await supabase
                .from("challenges")
                .update(RescheduleUpdate(
                    scheduled_for: newDate,
                    location_name: locationName,
                    location_lat: locationLat,
                    location_lng: locationLng
                ))
                .eq("id", value: id.uuidString)
                .execute()
        } else {
            struct TimeOnlyUpdate: Encodable, Sendable { let scheduled_for: Date }
            try await supabase
                .from("challenges")
                .update(TimeOnlyUpdate(scheduled_for: newDate))
                .eq("id", value: id.uuidString)
                .execute()
        }
    }

    func acceptChallenge(id: UUID) async throws {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        try await supabase
            .from("challenges")
            .update(["status": "accepted"])
            .eq("id", value: id.uuidString)
            .execute()
    }

    func declineChallenge(id: UUID) async throws {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        try await supabase
            .from("challenges")
            .update(["status": "declined"])
            .eq("id", value: id.uuidString)
            .execute()
        // Receiver clears any local reminders they may have set for this
        // challenge. Idempotent - cancel() no-ops on unknown IDs and
        // ReminderStore.clear() no-ops when nothing's saved. The SENDER's
        // reminders for this challenge get cleaned up on their next
        // ChallengesView refresh via ReminderSync.
        await MainActor.run { ReminderPrefs.cancel(challengeId: id) }
    }

    /// Hard-deletes a challenge row (used to dismiss a cancellation notice after reading it)
    func deleteChallenge(id: UUID) async throws {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        try await supabase
            .from("challenges")
            .delete()
            .eq("id", value: id.uuidString)
            .execute()
    }

    func cancelChallenge(id: UUID, cancelledBy: UUID) async throws {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        struct CancelUpdate: Encodable, Sendable {
            let status: String
            let cancelled_by: String
        }
        try await supabase
            .from("challenges")
            .update(CancelUpdate(status: "cancelled", cancelled_by: cancelledBy.uuidString))
            .eq("id", value: id.uuidString)
            .execute()
        // Either party can cancel after accept. Whoever this device is,
        // clear local reminders they may have set. Idempotent - safe
        // when nothing's stored. The OTHER party's reminders (if any)
        // get cleaned up on their next ChallengesView refresh via
        // ReminderSync.
        await MainActor.run { ReminderPrefs.cancel(challengeId: id) }
    }

    /// Sends a counter offer via SECURITY DEFINER RPC (works for both first counter and counter-counter)
    /// SQL: see SQL_MIGRATIONS_REQUIRED.md - counter_challenge function
    func counterOfferChallenge(
        id: UUID,
        newDate: Date,
        message: String?,
        location: String? = nil,
        locationLat: Double? = nil,
        locationLng: Double? = nil
    ) async throws {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        struct CounterParams: Encodable, Sendable {
            let p_challenge_id: String
            let p_new_date: Date
            let p_message: String?
            let p_location: String?
            let p_location_lat: Double?
            let p_location_lng: Double?
        }
        let params = CounterParams(
            p_challenge_id: id.uuidString,
            p_new_date: newDate,
            p_message: message,
            p_location: location,
            p_location_lat: locationLat,
            p_location_lng: locationLng
        )
        try await supabase
            .rpc("counter_challenge", params: params)
            .execute()
    }

    /// Decline a counter offer outright - the whole challenge becomes
    /// `declined` and the counter fields are cleared. Previously this
    /// silently reverted to `accepted` with the original time, which read
    /// to testers as "I declined but it accepted me anyway." If the
    /// recipient wants to keep negotiating instead of dropping the match,
    /// they should counter again (status stays `counter_offered` with new
    /// values), not decline.
    func declineCounterOffer(id: UUID) async throws {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        struct DeclineCounterUpdate: Encodable, Sendable {
            let status: String
            let counter_offer_date: String?
            let counter_offer_message: String?
            let counter_offer_location: String?
            let counter_offer_location_lat: Double?
            let counter_offer_location_lng: Double?
            let counter_offer_by: String?
        }
        try await supabase
            .from("challenges")
            .update(DeclineCounterUpdate(
                status: "declined",
                counter_offer_date: nil,
                counter_offer_message: nil,
                counter_offer_location: nil,
                counter_offer_location_lat: nil,
                counter_offer_location_lng: nil,
                counter_offer_by: nil
            ))
            .eq("id", value: id.uuidString)
            .execute()
    }

    /// Accept a counter offer via SECURITY DEFINER RPC (bypasses RLS so either participant can accept).
    /// Falls back to direct update if the RPC hasn't been deployed yet.
    func acceptCounterOffer(id: UUID, counterDate: Date) async throws {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        struct AcceptCounterParams: Encodable, Sendable {
            let p_challenge_id: String
        }
        do {
            let params = AcceptCounterParams(p_challenge_id: id.uuidString)
            try await supabase
                .rpc("accept_counter_challenge", params: params)
                .execute()
        } catch {
            // Fallback: direct update - moves counter_offer_date into scheduled_for
            #if DEBUG
            print("accept_counter_challenge RPC unavailable, using direct fallback: \(error)")
            #endif
            // Fallback: fetch the counter_offer location fields first, then write
            // them into the main location fields + clear the counter fields in
            // one UPDATE. Two round-trips, but correct. The RPC above does this
            // atomically with COALESCE - that's preferred.
            struct CounterLocationRow: Decodable, Sendable {
                let counter_offer_location: String?
                let counter_offer_location_lat: Double?
                let counter_offer_location_lng: Double?
                let location_name: String?
                let location_lat: Double?
                let location_lng: Double?
            }
            let rows: [CounterLocationRow] = (try? await supabase
                .from("challenges")
                .select("counter_offer_location,counter_offer_location_lat,counter_offer_location_lng,location_name,location_lat,location_lng")
                .eq("id", value: id.uuidString)
                .limit(1)
                .execute()
                .value) ?? []
            let row = rows.first
            // Prefer the countered location; fall back to the existing location
            // so a time-only counter doesn't wipe an existing location.
            let newLocationName = row?.counter_offer_location ?? row?.location_name
            let newLocationLat  = row?.counter_offer_location_lat ?? row?.location_lat
            let newLocationLng  = row?.counter_offer_location_lng ?? row?.location_lng

            struct AcceptCounterUpdate: Encodable, Sendable {
                let status: String
                let scheduled_for: Date
                let location_name: String?
                let location_lat: Double?
                let location_lng: Double?
                let counter_offer_date: String?
                let counter_offer_message: String?
                let counter_offer_location: String?
                let counter_offer_location_lat: Double?
                let counter_offer_location_lng: Double?
            }
            try await supabase
                .from("challenges")
                .update(AcceptCounterUpdate(
                    status: "accepted",
                    scheduled_for: counterDate,
                    location_name: newLocationName,
                    location_lat: newLocationLat,
                    location_lng: newLocationLng,
                    counter_offer_date: nil,
                    counter_offer_message: nil,
                    counter_offer_location: nil,
                    counter_offer_location_lat: nil,
                    counter_offer_location_lng: nil
                ))
                .eq("id", value: id.uuidString)
                .execute()
        }
    }

    // MARK: - Score Confirmation

    /// Player proposes a score - sets challenge to "score_pending" with proposed fields.
    /// Ratings are NOT updated yet.
    func proposeScore(challengeId: UUID, winner: UUID, score: String, proposedBy: UUID) async throws {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        let payload = ProposeScoreUpdate(
            status: "score_pending",
            proposed_score: score,
            proposed_winner: winner.uuidString,
            proposed_by: proposedBy.uuidString,
            score_disputed_at: nil,  // clears any prior dispute marker
            score_proposed_at: Date()  // 24h auto-accept clock starts now
        )
        try await supabase
            .from("challenges")
            .update(payload)
            .eq("id", value: challengeId.uuidString)
            .execute()
    }

    /// The non-proposing player disputes the score - resets challenge to "accepted"
    /// so both players can try again.
    func disputeScore(challengeId: UUID) async throws {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        let payload = DisputeScoreUpdate(
            status: "accepted",
            proposed_score: nil,
            proposed_winner: nil,
            proposed_by: nil,
            score_disputed_at: Date()
        )
        try await supabase
            .from("challenges")
            .update(payload)
            .eq("id", value: challengeId.uuidString)
            .execute()
    }

    // MARK: - No-Show Reporting

    /// Records a no-show: marks the challenge as cancelled and increments
    /// the opponent's no_show_count. Players with 3+ no-shows are flagged.
    /// SQL: ALTER TABLE profiles ADD COLUMN IF NOT EXISTS no_show_count integer NOT NULL DEFAULT 0;
    func reportNoShow(challengeId: UUID) async throws {
        defer { NotificationCenter.default.post(name: .challengesChanged, object: nil) }
        struct NoShowUpdate: Encodable, Sendable { let status: String }
        // Mark challenge as cancelled (no-show)
        try await supabase
            .from("challenges")
            .update(NoShowUpdate(status: "no_show"))
            .eq("id", value: challengeId.uuidString)
            .execute()

        // Increment no_show_count on the opponent's profile via RPC if available,
        // or directly if the column exists.
        // SQL: CREATE OR REPLACE FUNCTION increment_no_show(p_challenge_id uuid)
        //      RETURNS void LANGUAGE plpgsql SECURITY DEFINER AS $$
        //      DECLARE opp_id uuid;
        //      BEGIN
        //        SELECT CASE WHEN from_user = auth.uid() THEN to_user ELSE from_user END
        //          INTO opp_id FROM challenges WHERE id = p_challenge_id;
        //        UPDATE profiles SET no_show_count = COALESCE(no_show_count,0)+1 WHERE id = opp_id;
        //      END; $$;
        struct RPCParams: Encodable, Sendable { let p_challenge_id: String }
        try? await supabase
            .rpc("increment_no_show", params: RPCParams(p_challenge_id: challengeId.uuidString))
            .execute()
    }
}
