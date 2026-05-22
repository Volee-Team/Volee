//
//  MatchRepository.swift
//
//  Created by Claude on 3/25/26.
//

import Foundation
import Supabase

struct MatchRepository {

    private struct ReportParams: Encodable, Sendable {
        let p_challenge_id: String
        let p_winner_id: String   // must match SQL function parameter name exactly
        let p_score: String
    }

    /// Ranked match - calls the RPC which runs Glicko-2 on both players,
    /// inserts the match row, and marks the challenge completed.
    ///
    /// Tara 2026-05-22 launch fix: the previous direct-fallback path used the
    /// deprecated +1/+3 ratchet that Glicko-2 replaced 2026-05-13. If the RPC
    /// ever errored we silently wrote legacy math. Now we throw - the UI
    /// surfaces the failure and the user retries, which is the right
    /// behavior at launch.
    func reportResult(challengeId: UUID, winner: UUID, score: String) async throws {
        // Pre-patch: ensure sport is set so the NOT NULL constraint in matches is satisfied.
        struct SportPatch: Encodable, Sendable { let sport: String }
        try? await supabase
            .from("challenges")
            .update(SportPatch(sport: "tennis"))
            .eq("id", value: challengeId.uuidString)
            .is("sport", value: nil)
            .execute()

        let params = ReportParams(
            p_challenge_id: challengeId.uuidString,
            p_winner_id: winner.uuidString,
            p_score: score
        )
        try await supabase
            .rpc("report_match_result", params: params)
            .execute()
    }

    /// Unranked match - inserts the match record directly without touching ratings.
    /// Used when players are from different cities/ladders.
    func reportUnrankedResult(
        challengeId: UUID,
        p1: UUID,
        p2: UUID,
        winner: UUID,
        reportedBy: UUID,
        score: String,
        sport: String
    ) async throws {
        struct UnrankedMatchInsert: Encodable, Sendable {
            let sport: String
            let p1: String
            let p2: String
            let winner: String
            let reported_by: String
            let status: String
            let score: String
            let challenge_id: String
            let is_ranked: Bool
        }
        let payload = UnrankedMatchInsert(
            sport: sport.lowercased(),
            p1: p1.uuidString,
            p2: p2.uuidString,
            winner: winner.uuidString,
            reported_by: reportedBy.uuidString,
            status: "confirmed",
            score: score,
            challenge_id: challengeId.uuidString,
            is_ranked: false
        )
        try await supabase
            .from("matches")
            .insert(payload)
            .execute()
        // Mark challenge as completed
        try await supabase
            .from("challenges")
            .update(["status": "completed"])
            .eq("id", value: challengeId.uuidString)
            .execute()
    }

    func fetchMatchByChallengeId(_ challengeId: UUID) async throws -> Match? {
        let results: [Match] = try await supabase
            .from("matches")
            .select()
            .eq("challenge_id", value: challengeId.uuidString)
            .limit(1)
            .execute()
            .value
        return results.first
    }

    func fetchMyMatches(userId: UUID) async throws -> [Match] {
        return try await supabase
            .from("matches")
            .select()
            .or("p1.eq.\(userId.uuidString),p2.eq.\(userId.uuidString)")
            .order("played_at", ascending: false)
            .execute()
            .value
    }

    // MARK: - Self-logged casual matches
    //
    // Off-record matches the user manually logged (e.g., "I played my dad").
    // Always inserted with is_ranked=false and is_self_logged=true so the
    // existing season W/L math naturally excludes them. Opponent is a
    // free-text label (no Volee account on the other side). winner is set
    // to p1 for wins; left NULL for losses.
    //
    // Schema: see migration 2026_05_04_self_logged_matches.sql

    struct SelfLoggedMatchInsert: Encodable, Sendable {
        let sport: String
        let p1: String
        let winner: String?      // p1 if won, nil if lost
        let reported_by: String
        let status: String       // always "confirmed" - nothing to verify
        let score: String?
        let played_at: Date?
        let is_ranked: Bool      // always false
        let is_self_logged: Bool // always true
        let opponent_name: String?
        let notes: String?
    }

    /// Insert a new self-logged casual match. Returns the inserted row's
    /// id so the caller can navigate to it or stash it for an
    /// optimistic update. Throws on RLS / network failure.
    @discardableResult
    func insertSelfLoggedMatch(
        userId: UUID,
        sport: String,
        wonByMe: Bool,
        opponentName: String,
        playedAt: Date,
        score: String?,
        notes: String?
    ) async throws -> UUID {
        let trimmedName  = opponentName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedScore = score?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNotes = notes?.trimmingCharacters(in: .whitespacesAndNewlines)

        let payload = SelfLoggedMatchInsert(
            sport: sport.lowercased(),
            p1: userId.uuidString,
            winner: wonByMe ? userId.uuidString : nil,
            reported_by: userId.uuidString,
            status: "confirmed",
            score: (trimmedScore?.isEmpty == false) ? trimmedScore : nil,
            played_at: playedAt,
            is_ranked: false,
            is_self_logged: true,
            opponent_name: trimmedName.isEmpty ? nil : trimmedName,
            notes: (trimmedNotes?.isEmpty == false) ? trimmedNotes : nil
        )

        struct InsertedId: Decodable { let id: UUID }
        let rows: [InsertedId] = try await supabase
            .from("matches")
            .insert(payload)
            .select("id")
            .execute()
            .value
        guard let row = rows.first else {
            throw NSError(domain: "MatchRepository", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "Insert returned no row"])
        }
        return row.id
    }

    struct SelfLoggedMatchUpdate: Encodable, Sendable {
        let winner: String?
        let score: String?
        let played_at: Date?
        let opponent_name: String?
        let notes: String?
    }

    /// Edit an existing self-logged match. RLS guarantees only the original
    /// reporter can update (matches_update_participants policy + p1 == self).
    func updateSelfLoggedMatch(
        matchId: UUID,
        userId: UUID,
        wonByMe: Bool,
        opponentName: String,
        playedAt: Date,
        score: String?,
        notes: String?
    ) async throws {
        let trimmedName  = opponentName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedScore = score?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNotes = notes?.trimmingCharacters(in: .whitespacesAndNewlines)

        let payload = SelfLoggedMatchUpdate(
            winner: wonByMe ? userId.uuidString : nil,
            score: (trimmedScore?.isEmpty == false) ? trimmedScore : nil,
            played_at: playedAt,
            opponent_name: trimmedName.isEmpty ? nil : trimmedName,
            notes: (trimmedNotes?.isEmpty == false) ? trimmedNotes : nil
        )

        try await supabase
            .from("matches")
            .update(payload)
            .eq("id", value: matchId.uuidString)
            .eq("is_self_logged", value: true)   // belt + suspenders: never edit a real match this way
            .execute()
    }

    /// Delete a self-logged match. RLS (matches_delete_self_logged) gates
    /// the operation server-side, so a stale call with the wrong id is a
    /// no-op rather than a leak.
    func deleteSelfLoggedMatch(matchId: UUID) async throws {
        try await supabase
            .from("matches")
            .delete()
            .eq("id", value: matchId.uuidString)
            .eq("is_self_logged", value: true)
            .execute()
    }
}
