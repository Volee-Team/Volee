//
//  ProfileRepository.swift
//  The League
//
//  Created by John Dsouza on 2/18/26.
//
import Foundation
import Supabase

import Foundation

struct Profile: Codable, Identifiable {
    let id: UUID
    var display_name: String
    var sport: String?
    var bio: String?
    var rating_system: String?
    var imported_rating: Double?
    var age: Int?
    var player_track: String?
    var ball_type: String?
    var rally_length: String?
    var serve_quality: String?
    var topspin_skill: String?
    var match_experience: String?
    var division: String?
    var current_rating: Double?
    var created_at: Date?
    var updated_at: Date?
    
    // Optional: Add helper for display logic
    var formattedRating: String {
        guard let rating = current_rating else { return "TBD" }
        return String(format: "%.0f", rating)
    }
}

struct ProfileUpsert: Encodable {
    let id: String
    let display_name: String
    let sport: String
    let bio: String?
    let rating_system: String?
    let imported_rating: Double?
    let age: Int?
    let player_track: String?
    let ball_type: String?
    let rally_length: String?
    let serve_quality: String?
    let knows_kick_serve: Bool?
    let topspin_skill: String?
    let match_experience: String?
    let division: String?
    let current_rating: Double?
}

struct ProfileRepository {
    func fetchMyProfile(userId: UUID) async throws -> Profile? {
        let res: [Profile] = try await supabase
            .from("profiles")
            .select()
            .eq("id", value: userId.uuidString)
            .limit(1)
            .execute()
            .value
        return res.first
    }

    func upsertMyProfile(
        userId: UUID,
        displayName: String,
        sport: String,
        bio: String?,
        ratingSystem: String?,
        importedRating: Double?,
        age: Int?,
        playerTrack: String?,
        ballType: String?,
        rallyLength: String?,
        serveQuality: String?,
        knowsKickServe: Bool?,
        topspinSkill: String?,
        matchExperience: String?,
        division: String?,
        currentRating: Double?
    ) async throws {
        let payload = ProfileUpsert(
            id: userId.uuidString,
            display_name: displayName,
            sport: sport.lowercased(),
            bio: bio,
            rating_system: ratingSystem,
            imported_rating: importedRating,
            age: age,
            player_track: playerTrack,
            ball_type: ballType,
            rally_length: rallyLength,
            serve_quality: serveQuality,
            knows_kick_serve: knowsKickServe,
            topspin_skill: topspinSkill,
            match_experience: matchExperience,
            division: division,
            current_rating: currentRating
        )

        try await supabase
            .from("profiles")
            .upsert(payload)
            .execute()
    }
    
    func fetchOpponents(forDivision division: String, excludingId userId: UUID) async throws -> [Profile] {
            let opponents: [Profile] = try await supabase
                .from("profiles")
                .select()
                .eq("division", value: division)
                .neq("id", value: userId.uuidString)
                .order("current_rating", ascending: false) // Highest rated players at the top
                .execute()
                .value
            return opponents
        }
    
    
    func fetchProfileById(id: UUID) async throws -> Profile {
        let profile: Profile = try await supabase
            .from("profiles")
            .select()
            .eq("id", value: id)
            .single() // Gets just one user
            .execute()
            .value
        return profile
    }
    
}
