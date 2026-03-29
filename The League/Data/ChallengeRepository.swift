//
//  ChallengesRepository.swift
//  The League
//
//  Created by Alexander Epstein on 3/11/26.
//

import Foundation
import Supabase

struct Challenge: Codable, Identifiable {
    let id: UUID
    let from_user: UUID
    let to_user: UUID
    let sport: String
    let message: String?
    let status: String
    let scheduled_for: Date?
    let created_at: Date
}

struct ChallengeInsert: Encodable {
    let from_user: UUID
    let to_user: UUID
    let sport: String
    let message: String?
    let status: String

    // Explicitly mapping Swift names to Database column names
    enum CodingKeys: String, CodingKey {
        case from_user = "from_user"
        case to_user = "to_user"
        case sport = "sport"
        case message = "message"
        case status = "status"
    }
}

struct ChallengeRepository {
    
    // Send a new challenge
    func sendChallenge(from: UUID, to: UUID, sport: String = "tennis", message: String? = nil) async throws {
        let newChallenge = ChallengeInsert(
            from_user: from,
            to_user: to,
            sport: sport,
            message: message,
            status: "pending"
        )
        
        try await supabase
            .from("challenges")
            .insert(newChallenge)
            .execute()
    }
    
    /// Fetch challenges I've received or sent
    func fetchMyChallenges(userId: UUID) async throws -> [Challenge] {
        let res: [Challenge] = try await supabase
            .from("challenges")
            .select()
            .or("from_user.eq.\(userId.uuidString),to_user.eq.\(userId.uuidString)")
            .order("created_at", ascending: false)
            .execute()
            .value
        return res
    }
    
    
    // Update status (Accept/Decline)
    func updateChallengeStatus(id: UUID, newStatus: String) async throws {
        try await supabase
            .from("challenges")
            .update(["status": newStatus])
            .eq("id", value: id)
            .execute()
    }

    // Cancel a challenge (Delete it)
    func cancelChallenge(id: UUID) async throws {
        try await supabase
            .from("challenges")
            .delete()
            .eq("id", value: id)
            .execute()
    }
    
}
