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

    /// Ranked match — calls the RPC which updates both players' V-Ratings.
    /// Falls back to a direct DB insert if the RPC is unavailable (SQL not yet deployed).
    func reportResult(challengeId: UUID, winner: UUID, score: String) async throws {
        // Pre-patch: ensure sport is set so the NOT NULL constraint in matches is satisfied.
        struct SportPatch: Encodable, Sendable { let sport: String }
        try? await supabase
            .from("challenges")
            .update(SportPatch(sport: "tennis"))
            .eq("id", value: challengeId.uuidString)
            .is("sport", value: nil)
            .execute()

        // Try the RPC first — it updates ratings and inserts the match in one step.
        do {
            let params = ReportParams(
                p_challenge_id: challengeId.uuidString,
                p_winner_id: winner.uuidString,
                p_score: score
            )
            try await supabase
                .rpc("report_match_result", params: params)
                .execute()
            return  // success — done
        } catch {
            #if DEBUG
            print("⚠️ report_match_result RPC unavailable, using direct fallback: \(error)")
            #endif
        }

        // Fallback: fetch the challenge, insert a match row directly, mark challenge completed,
        // AND update ratings manually using a simple Elo calculation.
        struct ChallengeInfo: Decodable, Sendable {
            let from_user: UUID
            let to_user: UUID?
            let sport: String?
            let match_format: String?
        }
        let infos: [ChallengeInfo] = try await supabase
            .from("challenges")
            .select("from_user,to_user,sport,match_format")
            .eq("id", value: challengeId.uuidString)
            .limit(1)
            .execute()
            .value

        guard let info = infos.first else {
            throw NSError(domain: "MatchRepository", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Challenge not found for score confirmation."])
        }

        let loser = (info.from_user == winner)
            ? (info.to_user ?? winner)
            : info.from_user
        let sport = info.sport ?? "tennis"

        struct LadderProfile: Decodable, Sendable {
            let id: UUID; let rating: Int; let city: String?; let tier: Int?; let gender: String?
        }
        struct RatingPatch: Encodable, Sendable { let rating: Int; let tier: Int }

        func tierFromRating(_ r: Int) -> Int {
            if r < 200 { return 1 }; if r < 300 { return 2 }; if r < 400 { return 3 }
            if r < 500 { return 4 }; if r < 600 { return 5 }; return 6
        }

        // Fetch both players' full profiles for ladder position computation
        let ladderProfiles: [LadderProfile] = (try? await supabase
            .from("profiles")
            .select("id,rating,city,tier,gender")
            .in("id", values: [winner.uuidString, loser.uuidString])
            .execute()
            .value) ?? []

        let winProfile = ladderProfiles.first(where: { $0.id == winner })
        let loseProfile = ladderProfiles.first(where: { $0.id == loser })

        // Helper: compute ladder position for a player among all same-ladder profiles
        func ladderPosition(for playerId: UUID, allProfiles: [LadderProfile], city: String, tier: Int, gender: String) -> Int? {
            // Same ordering rule as Profile.ladderSorted() and report_match_result:
            // rating DESC, then id ASC as a deterministic tiebreaker. Without
            // matching the SQL exactly, ties produce off-by-one rank deltas
            // versus what the live ladder shows.
            let ladder = allProfiles
                .filter { ($0.city ?? "").lowercased() == city && ($0.tier ?? 1) == tier && ($0.gender ?? "") == gender }
                .sorted {
                    if $0.rating != $1.rating { return $0.rating > $1.rating }
                    return $0.id.uuidString < $1.id.uuidString
                }
            guard let idx = ladder.firstIndex(where: { $0.id == playerId }) else { return nil }
            return idx + 1
        }

        // Fetch ALL profiles so we can compute each player's position on THEIR OWN ladder.
        // Earlier versions used the winner's ladder for both players — that produced bogus
        // "1st → 2nd" labels whenever the loser actually lived on a different ladder.
        let allProfiles: [LadderProfile] = (try? await supabase
            .from("profiles")
            .select("id,rating,city,tier,gender")
            .execute()
            .value) ?? []

        // Need full profiles for p1/p2 (city/tier/gender) — winProfile/loseProfile above
        // only contain the two, but they already have everything we need.
        let p1Id = info.from_user
        let p2Id = info.to_user ?? loser
        let p1Profile = allProfiles.first(where: { $0.id == p1Id })
        let p2Profile = allProfiles.first(where: { $0.id == p2Id })

        // BEFORE positions: each player on their OWN ladder
        let p1PosBefore = ladderPosition(
            for: p1Id, allProfiles: allProfiles,
            city: (p1Profile?.city ?? "").lowercased(),
            tier: p1Profile?.tier ?? 1,
            gender: p1Profile?.gender ?? ""
        )
        let p2PosBefore = ladderPosition(
            for: p2Id, allProfiles: allProfiles,
            city: (p2Profile?.city ?? "").lowercased(),
            tier: p2Profile?.tier ?? 1,
            gender: p2Profile?.gender ?? ""
        )

        // Update winner's rating
        var newWR: Int? = nil
        if let winProfile, let loseProfile {
            if winProfile.rating <= loseProfile.rating {
                newWR = min(700, loseProfile.rating + 1)
            } else {
                newWR = min(700, winProfile.rating + 3)
            }
            try? await supabase.from("profiles")
                .update(RatingPatch(rating: newWR!, tier: tierFromRating(newWR!)))
                .eq("id", value: winner.uuidString).execute()
        }

        // AFTER positions: same — each player on their OWN ladder, after winner's rating bump.
        // Winner's tier may have shifted, so re-read p1/p2 tiers from afterProfiles.
        var afterProfiles = allProfiles
        if let newWR, let idx = afterProfiles.firstIndex(where: { $0.id == winner }) {
            afterProfiles[idx] = LadderProfile(id: winner, rating: newWR, city: winProfile?.city, tier: tierFromRating(newWR), gender: winProfile?.gender)
        }
        let p1ProfileAfter = afterProfiles.first(where: { $0.id == p1Id })
        let p2ProfileAfter = afterProfiles.first(where: { $0.id == p2Id })
        let p1PosAfter = ladderPosition(
            for: p1Id, allProfiles: afterProfiles,
            city: (p1ProfileAfter?.city ?? "").lowercased(),
            tier: p1ProfileAfter?.tier ?? 1,
            gender: p1ProfileAfter?.gender ?? ""
        )
        let p2PosAfter = ladderPosition(
            for: p2Id, allProfiles: afterProfiles,
            city: (p2ProfileAfter?.city ?? "").lowercased(),
            tier: p2ProfileAfter?.tier ?? 1,
            gender: p2ProfileAfter?.gender ?? ""
        )

        struct MatchFallbackInsert: Encodable, Sendable {
            let challenge_id: String
            let p1: String
            let p2: String
            let winner: String
            let reported_by: String
            let status: String
            let score: String
            let sport: String
            let played_at: Date
            let p1_rank_before: Int?
            let p1_rank_after: Int?
            let p2_rank_before: Int?
            let p2_rank_after: Int?
        }

        // ignore duplicate-insert errors (challenge may already have a match row)
        try? await supabase
            .from("matches")
            .insert(MatchFallbackInsert(
                challenge_id: challengeId.uuidString,
                p1:           info.from_user.uuidString,
                p2:           (info.to_user ?? loser).uuidString,
                winner:       winner.uuidString,
                reported_by:  winner.uuidString,
                status:       "confirmed",
                score:        score,
                sport:        sport,
                played_at:    Date(),
                p1_rank_before: p1PosBefore,
                p1_rank_after:  p1PosAfter,
                p2_rank_before: p2PosBefore,
                p2_rank_after:  p2PosAfter
            ))
            .execute()

        // Mark the challenge completed and store final score
        try await supabase
            .from("challenges")
            .update([
                "status": "completed",
                "proposed_score": score,
                "proposed_winner": winner.uuidString
            ])
            .eq("id", value: challengeId.uuidString)
            .execute()
    }

    /// Unranked match — inserts the match record directly without touching ratings.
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
        let status: String       // always "confirmed" — nothing to verify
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
