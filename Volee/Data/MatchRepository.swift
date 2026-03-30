//
//  MatchRepository.swift
//  Volee
//
//  Created by Claude on 3/25/26.
//

import Foundation
import Supabase

struct MatchRepository {

    private struct ReportParams: Encodable, Sendable {
        let p_challenge_id: String
        let p_winner: String
        let p_score: String
    }

    func reportResult(challengeId: UUID, winner: UUID, score: String) async throws {
        let params = ReportParams(
            p_challenge_id: challengeId.uuidString,
            p_winner: winner.uuidString,
            p_score: score
        )
        try await supabase
            .rpc("report_match_result", params: params)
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
