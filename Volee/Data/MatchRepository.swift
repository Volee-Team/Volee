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

        // Elo-style rating update (same formula as report_match_result RPC)
        struct RatingRow: Decodable, Sendable { let id: UUID; let rating: Int }
        struct RatingPatch: Encodable, Sendable { let rating: Int; let tier: Int }

        func tierFromRating(_ r: Int) -> Int {
            if r < 200 { return 1 }; if r < 300 { return 2 }; if r < 400 { return 3 }
            if r < 500 { return 4 }; if r < 600 { return 5 }; return 6
        }

        let ratingRows: [RatingRow] = (try? await supabase
            .from("profiles")
            .select("id,rating")
            .in("id", values: [winner.uuidString, loser.uuidString])
            .execute()
            .value) ?? []

        if let winRow = ratingRows.first(where: { $0.id == winner }),
           let loseRow = ratingRows.first(where: { $0.id == loser }) {
            let kFactor: Double = {
                switch info.match_format {
                case "best_of_3": return 32
                case "pro_set":   return 26
                case "fast4":     return 22
                default:          return 32  // default to full weight
                }
            }()
            let expected = 1.0 / (1.0 + pow(10.0, Double(loseRow.rating - winRow.rating) / 400.0))
            let skillGain = max(Int((kFactor * (1.0 - expected)).rounded()), 0)
            let newWR = min(700, winRow.rating + skillGain + 3)
            let newLR = min(700, loseRow.rating + 2)
            try? await supabase.from("profiles")
                .update(RatingPatch(rating: newWR, tier: tierFromRating(newWR)))
                .eq("id", value: winner.uuidString).execute()
            try? await supabase.from("profiles")
                .update(RatingPatch(rating: newLR, tier: tierFromRating(newLR)))
                .eq("id", value: loser.uuidString).execute()
        }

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
        }

        // ignore duplicate-insert errors (challenge may already have a match row)
        try? await supabase
            .from("matches")
            .insert(MatchFallbackInsert(
                challenge_id: challengeId.uuidString,
                p1:           info.from_user.uuidString,
                p2:           loser.uuidString,
                winner:       winner.uuidString,
                reported_by:  winner.uuidString,
                status:       "confirmed",
                score:        score,
                sport:        sport,
                played_at:    Date()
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
}
