//
//  Match.swift
//  Volee
//
//  Created by Claude on 3/25/26.
//

import Foundation

struct Match: Codable, Identifiable {
    let id: UUID
    let sport: String
    let p1: UUID
    let p2: UUID
    let winner: UUID
    let reported_by: UUID
    let status: String
    let score: String?
    let played_at: Date?
    let challenge_id: UUID?
    let created_at: Date?
    let p1_rank_before: Int?
    let p1_rank_after: Int?
    let p2_rank_before: Int?
    let p2_rank_after: Int?
}
