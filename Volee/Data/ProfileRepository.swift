//
//  ProfileRepository.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import Foundation
import Supabase

struct ProfileUpsert: Encodable {
    let id: String
    let display_name: String
    let sport: String
    let rating: Int        // V-Rating (100–700)
    let tier: Int          // Volee Tier 1–6
    let bio: String?
    let avatar_url: String?
    let utr: Double?
    let age_range: String?
    let city: String?
    let parent_name: String?
    let favorite_shot: String?
    let known_for: String?
    let biggest_moment: String?
    let outside_tennis: String?
    let gender: String?    // "Boys" or "Girls" ladder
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

    func fetchRankedProfiles(sport: String? = nil) async throws -> [Profile] {
        var query = supabase
            .from("profiles")
            .select()

        if let sport {
            query = query.eq("sport", value: sport)
        }

        let profiles: [Profile] = try await query
            .order("rating", ascending: false)
            .execute()
            .value
        return profiles
    }

    func fetchProfiles(ids: [UUID]) async throws -> [UUID: Profile] {
        guard !ids.isEmpty else { return [:] }
        let profiles: [Profile] = try await supabase
            .from("profiles")
            .select()
            .in("id", values: ids.map { $0.uuidString })
            .execute()
            .value
        return Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0) })
    }

    func upsertMyProfile(
        userId: UUID,
        displayName: String,
        sport: String,
        bio: String?,
        avatarUrl: String? = nil,
        tier: Int = 1,
        vRating: Int = 100,
        utr: Double? = nil,
        ageRange: String? = nil,
        gender: String? = nil,
        city: String? = nil,
        parentName: String? = nil,
        favoriteShot: String? = nil,
        knownFor: String? = nil,
        biggestMoment: String? = nil,
        outsideTennis: String? = nil
    ) async throws {
        // Always compute tier from V-Rating so it stays consistent
        let computedTier = ProfileRepository.tierFromRating(vRating)
        let payload = ProfileUpsert(
            id: userId.uuidString,
            display_name: displayName,
            sport: sport.lowercased(),
            rating: vRating,
            tier: computedTier,
            bio: bio,
            avatar_url: avatarUrl,
            utr: utr,
            age_range: ageRange,
            city: city,
            parent_name: parentName,
            favorite_shot: favoriteShot,
            known_for: knownFor,
            biggest_moment: biggestMoment,
            outside_tennis: outsideTennis,
            gender: gender.flatMap { $0.isEmpty ? nil : $0 }
        )

        try await supabase
            .from("profiles")
            .upsert(payload)
            .execute()
    }

    func searchPlayers(query: String) async throws -> [Profile] {
        return try await supabase
            .from("profiles")
            .select()
            .ilike("display_name", pattern: "%\(query)%")
            .limit(20)
            .execute()
            .value
    }

    // MARK: - Tier

    /// Update only the tier field for a user (called after match confirmation).
    func updateTier(userId: UUID, tier: Int) async throws {
        try await supabase
            .from("profiles")
            .update(["tier": tier])
            .eq("id", value: userId.uuidString)
            .execute()
    }

    /// Compute tier (1–6) from a V-Rating.
    /// Thresholds: 1=100–199, 2=200–299, 3=300–399, 4=400–499, 5=500–599, 6=600+
    static func tierFromRating(_ rating: Int) -> Int {
        switch rating {
        case ..<200: return 1
        case 200..<300: return 2
        case 300..<400: return 3
        case 400..<500: return 4
        case 500..<600: return 5
        default: return 6
        }
    }

    /// Human-readable tier name matching LadderView's TierMeta.
    static func tierName(for tier: Int) -> String {
        switch tier {
        case 6: return "Yellow Competitive"
        case 5: return "Yellow Recreational"
        case 4: return "Green Competitive"
        case 3: return "Green Recreational"
        case 2: return "Orange Competitive"
        default: return "Orange Recreational"
        }
    }
}
